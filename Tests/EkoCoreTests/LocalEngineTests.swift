import Foundation
import Testing
@testable import EkoCore

struct LocalTranscriptTests {
    @Test func parsesWordsAndStatus() throws {
        let out = "370\t740\tYeah,\n800\t860\tI\nnot a word line\n870\t1090\tused\tto\nEND\t3\tok\n"
        let parsed = try LocalTranscript.parse(out)
        #expect(parsed.status == "ok")
        #expect(parsed.words == [.init(start: 0.37, end: 0.74, text: "Yeah,"), .init(start: 0.8, end: 0.86, text: "I"),
                                 .init(start: 0.87, end: 1.09, text: "used\tto")])
        #expect(try LocalTranscript.parse("END\t0\ttruncated\n").status == "truncated")
    }

    @Test func missingEndLineMeansTheHelperDied() {
        #expect(throws: LocalSpeech.LocalError.self) { try LocalTranscript.parse("370\t740\tYeah\n") }
    }

    @Test func linesBreakAtSentencesPausesAndLength() {
        func w(_ t: Double, _ s: String) -> LocalTranscript.Word { .init(start: t, end: t + 0.3, text: s) }
        let words = [w(0.5, "Hi"), w(0.9, "there."), w(1.3, "How"), w(1.7, "are"), w(2.1, "you"),
                     w(4.0, "Fine"), w(4.4, "thanks")]
        let lines = LocalTranscript.lines(words, speaker: .others)
        #expect(lines == [Segment(start: 0.5, speaker: .others, text: "Hi there."),
                          Segment(start: 1.3, speaker: .others, text: "How are you"),   // 1.6 s pause next
                          Segment(start: 4.0, speaker: .others, text: "Fine thanks")])
        // A one- or two-word start waits through a short pause, not a long one.
        #expect(LocalTranscript.lines([w(0, "Do"), w(2.0, "you"), w(2.4, "agree?")], speaker: .you)
                == [Segment(start: 0, speaker: .you, text: "Do you agree?")])
        #expect(LocalTranscript.lines([w(0, "So,"), w(4.0, "anyway")], speaker: .you).count == 2)
        let long = (0..<100).map { w(Double($0) * 0.3, "word") }
        #expect(LocalTranscript.lines(long, speaker: .you, maxChars: 50).allSatisfy { $0.text.count <= 55 })
        #expect(LocalTranscript.lines([], speaker: .you).isEmpty)
    }
}

struct LocalEngineInstallTests {
    /// A fake release: the library tarball (one dummy dylib) and a model file, served from file:// URLs.
    func fakeAssets(in dir: URL) throws -> (library: LocalEngine.Asset, weights: LocalEngine.Asset) {
        let fm = FileManager.default
        let folder = dir.appendingPathComponent("src/\(LocalEngine.tarballFolder)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not really a dylib".utf8).write(to: folder.appendingPathComponent("libtranscribe.dylib"))
        let tarball = dir.appendingPathComponent("lib.tar.gz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-czf", tarball.path, "-C", dir.appendingPathComponent("src").path, LocalEngine.tarballFolder]
        try tar.run()
        tar.waitUntilExit()
        let model = dir.appendingPathComponent("model.gguf")
        try Data(repeating: 7, count: 100_000).write(to: model)
        func asset(_ url: URL) throws -> LocalEngine.Asset {
            LocalEngine.Asset(url: url, sha256: try LocalEngine.sha256(of: url),
                              size: (try fm.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0)
        }
        return (try asset(tarball), try asset(model))
    }

    @Test func installsVerifiedFilesAndReplacesAnOlderInstall() async throws {
        let tmp = TempDir()
        let (library, weights) = try fakeAssets(in: tmp.url)
        let files = LocalEngine.Files(directory: tmp.url.appendingPathComponent("engines/nano", isDirectory: true))
        #expect(!files.isInstalled)
        var last = 0.0
        try await LocalEngine.install(library: library, weights: weights, into: files) { last = $0 }
        #expect(files.isInstalled)
        #expect(last == 1)
        #expect(try Data(contentsOf: files.modelFile).count == 100_000)
        #expect(FileManager.default.fileExists(atPath: files.libraryFile.path))
        // Again, over the existing install: still one engine folder and no staging leftovers.
        try await LocalEngine.install(library: library, weights: weights, into: files) { _ in }
        #expect(files.isInstalled)
        #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.url.appendingPathComponent("engines").path) == ["nano"])
    }

    @Test func wrongChecksumInstallsNothing() async throws {
        let tmp = TempDir()
        var (library, weights) = try fakeAssets(in: tmp.url)
        weights.sha256 = String(repeating: "0", count: 64)
        let files = LocalEngine.Files(directory: tmp.url.appendingPathComponent("engines/nano", isDirectory: true))
        await #expect(throws: LocalEngine.InstallError.checksum("model.gguf")) {
            try await LocalEngine.install(library: library, weights: weights, into: files) { _ in }
        }
        #expect(!files.isInstalled)
        #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.url.appendingPathComponent("engines").path).isEmpty)
    }

    @Test func olderInstallIsNotInstalled() throws {
        let tmp = TempDir()
        let files = LocalEngine.Files(directory: tmp.url)
        try FileManager.default.createDirectory(at: files.libraryFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: files.libraryFile)
        try Data().write(to: files.modelFile)
        try Data(#"{"version": "transcribe.cpp 0.5.0"}"#.utf8).write(to: files.marker)
        #expect(!files.isInstalled)
    }
}

struct LocalSpeechTests {
    /// An installed-looking engine folder (the helper below never opens the files).
    func fakeInstall(_ dir: URL) throws -> LocalEngine.Files {
        let files = LocalEngine.Files(directory: dir.appendingPathComponent("engine", isDirectory: true))
        try FileManager.default.createDirectory(at: files.libraryFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: files.libraryFile)
        try Data().write(to: files.modelFile)
        try JSONSerialization.data(withJSONObject: ["version": LocalEngine.version]).write(to: files.marker)
        return files
    }

    /// A stand-in for eko-local-stt: checks its arguments and input, then answers like the real helper.
    func fakeHelper(_ dir: URL, body: String) throws -> URL {
        let url = dir.appendingPathComponent("eko-local-stt")
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func part(in dir: URL, seconds: Double) throws -> AudioPart {
        let rec = dir.appendingPathComponent("r.m4a")
        try makeRecording(rec, seconds: seconds, left: true, right: false)
        let parts = try AudioPrep.prepare(rec, sides: [.channel(0, .you)], chunkSeconds: 600, into: dir).parts
        return try #require(parts.first)
    }

    @Test func runsTheHelperAndMakesLines() async throws {
        guard LocalEngine.isSupportedMac else { return }
        let tmp = TempDir()
        let files = try fakeInstall(tmp.url)
        // $3 is the PCM file: 3 s of 16 kHz float32 is 192,000 bytes.
        let helper = try fakeHelper(tmp.url, body: """
            [ "$4" = en ] || { echo "error: language $4" >&2; exit 1; }
            [ "$(wc -c < "$3" | tr -d ' ')" -ge 180000 ] || { echo "error: short audio" >&2; exit 1; }
            printf '500\\t800\\tHello\\n900\\t1200\\tthere.\\n2000\\t2300\\tBye\\nEND\\t3\\tok\\n'
            """)
        let speech = try LocalSpeech(files: files, helper: helper)
        let result = try await speech.transcribe(try part(in: tmp.url, seconds: 3), names: NamesList())
        #expect(result.segments == [Segment(start: 0.5, speaker: .you, text: "Hello there."),
                                    Segment(start: 2.0, speaker: .you, text: "Bye")])
        #expect(result.usage == Usage())
        // The PCM file is removed after the run.
        #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.url.path).allSatisfy { !$0.hasSuffix(".f32") })
    }

    @Test func helperErrorsReachTheUser() async throws {
        guard LocalEngine.isSupportedMac else { return }
        let tmp = TempDir()
        let helper = try fakeHelper(tmp.url, body: "echo 'ggml noise' >&2; echo 'error: out of memory' >&2; exit 1")
        let speech = try LocalSpeech(files: try fakeInstall(tmp.url), helper: helper)
        do {
            _ = try await speech.transcribe(try part(in: tmp.url, seconds: 2), names: NamesList())
            Issue.record("expected an error")
        } catch let LocalSpeech.LocalError.failed(detail) {
            #expect(detail == "out of memory")
        }
    }

    @Test func notInstalledOrNoHelperIsAClearError() throws {
        guard LocalEngine.isSupportedMac else { return }
        let tmp = TempDir()
        #expect(throws: LocalSpeech.LocalError.self) { try LocalSpeech(files: LocalEngine.Files(directory: tmp.url), helper: tmp.url) }
        #expect(throws: LocalSpeech.LocalError.self) { try LocalSpeech(files: try fakeInstall(tmp.url), helper: nil) }
    }
}

struct LocalSettingsTests {
    @Test func transcriptEngineSetting() throws {
        let suite = "eko-tests-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        #expect(NotesSettings.load(from: d).transcriptEngine == .gemini)
        d.set("local", forKey: "notes.transcriptEngine")
        #expect(NotesSettings.load(from: d).transcriptEngine == .local)
        d.set("something-else", forKey: "notes.transcriptEngine")
        #expect(NotesSettings.load(from: d).transcriptEngine == .gemini)
    }
}

extension NotesPipelineTests {
    @Test func transcriptOnlyWritesNoSummary() async throws {
        let tmp = TempDir()
        let rec = tmp.url.appendingPathComponent("r.m4a")
        try makeRecording(rec, seconds: 4, left: true, right: true)
        let speech = FakeSpeech(), summary = FakeSummary()
        let outcome = try await pipeline(speech, summary).run(rec, options: .init(transcriptOnly: true))
        #expect(outcome.transcribed)
        #expect(outcome.summary == nil && outcome.summaryError == nil)
        #expect(summary.prompts.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: OutputFile.summaryURL(for: rec).path))
    }
}
