import AVFoundation
import Foundation

/// Speech-to-text on this Mac (English): runs `eko-local-stt` on each part. No audio leaves the Mac.
public struct LocalSpeech: SpeechEngine {
    public var info: EngineInfo {
        EngineInfo(name: LocalEngine.name, model: LocalEngine.model, location: "on this Mac; audio not sent")
    }
    let helper: URL
    let files: LocalEngine.Files
    let language: String
    var log: (String) -> Void = { RecordingSession.dlog("notes: local: \($0)") }

    public enum LocalError: LocalizedError {
        case notInstalled, helperMissing, failed(String), badOutput, audio(String)
        public var errorDescription: String? {
            switch self {
            case .notInstalled:
                return "The on-device speech engine is not installed. Install it in Settings → Transcripts and summaries, then click Retry."
            case .helperMissing: return "eko-local-stt is missing from Eko. Reinstall Eko."
            case let .failed(detail): return "On-device transcription failed: \(detail)"
            case .badOutput: return "On-device transcription stopped before it finished."
            case let .audio(detail): return "The audio could not be prepared for on-device transcription: \(detail)"
            }
        }
    }

    /// Throws when the engine cannot run on this Mac yet (Intel, not installed, helper missing).
    public init(files: LocalEngine.Files = LocalEngine.files, helper: URL? = LocalEngine.helper, language: String = LocalEngine.language) throws {
        guard LocalEngine.isSupportedMac else { throw LocalEngine.InstallError.unsupportedMac }
        guard files.isInstalled else { throw LocalError.notInstalled }
        guard let helper else { throw LocalError.helperMissing }
        self.files = files
        self.helper = helper
        self.language = language
    }

    /// `names` is not used: the model takes no vocabulary or prompt.
    public func transcribe(_ part: AudioPart, names: NamesList) async throws -> SpeechResult {
        let pcm = part.file.deletingPathExtension().appendingPathExtension("f32")
        try LocalSpeech.writePCM(from: part.file, to: pcm)
        defer { try? FileManager.default.removeItem(at: pcm) }
        let started = Date()
        let output = try await run([files.libraryFile.path, files.modelFile.path, pcm.path, language], workDir: part.file.deletingLastPathComponent())
        let parsed = try LocalTranscript.parse(output)
        if parsed.status != "ok" { log("\(part.file.lastPathComponent): incomplete (\(parsed.status)): part of the audio has no text") }
        let segments = LocalTranscript.lines(parsed.words, speaker: part.speaker)
        log(String(format: "%@: %d words, %d lines, %.0f s of audio in %.1f s", part.file.lastPathComponent, parsed.words.count,
                   segments.count, part.duration, Date().timeIntervalSince(started)))
        return SpeechResult(segments: segments, usage: Usage(),
                            nonLatin: TranscriptText.nonLatinFraction(segments.map(\.text).joined(separator: " ")))
    }

    /// Runs the helper; stdout and stderr go to files (an hour of words is more than a pipe holds).
    private func run(_ arguments: [String], workDir: URL) async throws -> String {
        let out = workDir.appendingPathComponent("local-stt-\(UUID().uuidString).out")
        let err = workDir.appendingPathComponent("local-stt-\(UUID().uuidString).err")
        FileManager.default.createFile(atPath: out.path, contents: nil)
        FileManager.default.createFile(atPath: err.path, contents: nil)
        defer {
            try? FileManager.default.removeItem(at: out)
            try? FileManager.default.removeItem(at: err)
        }
        let process = Process()
        process.executableURL = helper
        process.arguments = arguments
        process.standardOutput = try FileHandle(forWritingTo: out)
        process.standardError = try FileHandle(forWritingTo: err)
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do { try process.run() } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: LocalError.failed(error.localizedDescription))
                }
            }
        } onCancel: {
            process.terminate()
        }
        try Task.checkCancellation()
        guard status == 0 else {
            let text = (try? String(contentsOf: err, encoding: .utf8)) ?? ""
            log("helper exited with \(status): \(text.suffix(2000))")
            let reason = text.split(separator: "\n").last { $0.hasPrefix("error: ") }.map { String($0.dropFirst(7)) }
            throw LocalError.failed(reason ?? (process.terminationReason == .uncaughtSignal ? "the helper crashed" : "exit status \(status)"))
        }
        return try String(contentsOf: out, encoding: .utf8)
    }

    /// A part (16 kHz mono AAC from AudioPrep) as raw 32-bit float samples, the helper's input.
    static func writePCM(from source: URL, to destination: URL) throws {
        do {
            let file = try AVAudioFile(forReading: source)
            let format = file.processingFormat
            guard format.sampleRate == AudioPrep.sampleRate, format.channelCount == 1, format.commonFormat == .pcmFormatFloat32 else {
                throw LocalError.audio("expected 16 kHz mono, got \(format)")
            }
            FileManager.default.createFile(atPath: destination.path, contents: nil, attributes: [.posixPermissions: 0o600])
            let handle = try FileHandle(forWritingTo: destination)
            defer { try? handle.close() }
            let block: AVAudioFrameCount = 1 << 20
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: block) else { throw LocalError.audio("buffer") }
            while file.framePosition < file.length {
                try file.read(into: buffer, frameCount: block)
                guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { break }
                try handle.write(contentsOf: Data(bytes: samples, count: Int(buffer.frameLength) * MemoryLayout<Float>.size))
            }
        } catch let error as LocalError {
            throw error
        } catch {
            throw LocalError.audio(error.localizedDescription)
        }
    }
}

/// The helper's output, and words → transcript lines.
public enum LocalTranscript {
    public struct Word: Equatable {
        public var start: TimeInterval
        public var end: TimeInterval
        public var text: String
        public init(start: TimeInterval, end: TimeInterval, text: String) {
            self.start = start
            self.end = end
            self.text = text
        }
    }

    /// Words plus the helper's status ("ok", "truncated", "repetition"). Throws if the END line is missing.
    public static func parse(_ output: String) throws -> (words: [Word], status: String) {
        var words: [Word] = []
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            if fields.first == "END" { return (words, fields.count > 2 ? String(fields[2]) : "ok") }
            guard fields.count == 3, let t0 = Double(fields[0]), let t1 = Double(fields[1]) else { continue }
            let text = fields[2].trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { words.append(Word(start: t0 / 1000, end: t1 / 1000, text: text)) }
        }
        throw LocalSpeech.LocalError.badOutput
    }

    /// One line per sentence, like Gemini's transcripts: a new line after `.`, `?` or `!`, after a pause of
    /// `pause` seconds, or once a line passes `maxChars`. A line of one or two words stays open across a pause
    /// shorter than `longPause` ("Do … you have a favourite book?"), so hesitations don't leave one-word lines.
    public static func lines(_ words: [Word], speaker: Speaker, pause: TimeInterval = 1.0, longPause: TimeInterval = 3.0,
                             maxChars: Int = 300) -> [Segment] {
        var segments: [Segment] = []
        var current: [Word] = []
        func flush() {
            guard let first = current.first else { return }
            segments.append(Segment(start: first.start, speaker: speaker, text: current.map(\.text).joined(separator: " ")))
            current = []
        }
        for word in words {
            if let last = current.last {
                let chars = current.reduce(0) { $0 + $1.text.count + 1 }
                let gap = word.start - last.end
                if gap >= longPause || (gap >= pause && current.count >= 3) || chars >= maxChars
                    || last.text.hasSuffix(".") || last.text.hasSuffix("?") || last.text.hasSuffix("!") {
                    flush()
                }
            }
            current.append(word)
        }
        flush()
        return segments
    }
}
