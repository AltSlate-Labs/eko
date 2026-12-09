import CryptoKit
import Foundation

/// The on-device speech engine: Cohere Transcribe 2 Nano (English, Apache-2.0) run by transcribe.cpp (MIT).
/// Neither is part of Eko: Settings (or `eko notes --install-local`) downloads both, pinned by URL and SHA-256, into
/// ~/Library/Application Support/Eko/engines/. The helper `eko-local-stt`, shipped inside Eko, runs them.
public enum LocalEngine {
    public static let name = "Cohere Transcribe 2 Nano"
    public static let model = "cohere-transcribe-2.0-nano-Q8_0"
    /// The model knows 14 languages but not Hindi; Eko uses it for English calls.
    public static let language = "en"

    public struct Asset: Equatable {
        public var url: URL
        public var sha256: String
        public var size: Int64
        public init(url: URL, sha256: String, size: Int64) {
            self.url = url
            self.sha256 = sha256
            self.size = size
        }
    }

    /// transcribe.cpp v0.6.0, the release build for Apple silicon with Metal (ad-hoc signed dylibs).
    public static let library = Asset(
        url: URL(string: "https://github.com/handy-computer/transcribe.cpp/releases/download/v0.6.0/transcribe-native-0.6.0-macos-arm64-metal.tar.gz")!,
        sha256: "fd0449374270bf29e38669dbb503d9ab646b0ee6f04a6fff208f2e76c41bde2a", size: 2_823_711)
    /// The 8-bit GGUF, checked against Cohere's reference by transcribe.cpp's authors; pinned to a commit.
    public static let weights = Asset(
        url: URL(string: "https://huggingface.co/handy-computer/cohere-transcribe-2.0-nano-gguf/resolve/e964315c3683c5c767418452ccce0819f455ac11/cohere-transcribe-2.0-nano-Q8_0.gguf")!,
        sha256: "2afb16bce03e75f2c25aefc3dbc0eaba8734a98a6ddb3bba50147d6b6fcbcd89", size: 527_797_280)
    /// Written to installed.json; a different value (a newer Eko pinning other files) means "install again".
    static let version = "transcribe.cpp 0.6.0; \(model) e964315"
    /// Folder name inside the library tarball.
    static let tarballFolder = "transcribe-native-macos-arm64-metal"

    public static var downloadSize: Int64 { library.size + weights.size }

    /// The library is built for Apple silicon only; on an Intel Mac (or under Rosetta) the engine is unavailable.
    public static var isSupportedMac: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    public static var directory: URL {
        NotesSettings.supportDirectory.appendingPathComponent("engines/cohere-transcribe-2.0-nano", isDirectory: true)
    }

    public struct Files: Equatable {
        public var directory: URL
        public var libraryFile: URL { directory.appendingPathComponent("lib/libtranscribe.dylib") }
        public var modelFile: URL { directory.appendingPathComponent("\(LocalEngine.model).gguf") }
        var marker: URL { directory.appendingPathComponent("installed.json") }
        public init(directory: URL) { self.directory = directory }

        public var isInstalled: Bool {
            guard let data = try? Data(contentsOf: marker),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["version"] as? String == LocalEngine.version else { return false }
            let fm = FileManager.default
            return fm.fileExists(atPath: libraryFile.path) && fm.fileExists(atPath: modelFile.path)
        }
    }

    public static var files: Files { Files(directory: directory) }
    public static var isInstalled: Bool { files.isInstalled }

    /// `eko-local-stt`, next to the running executable: Eko.app/Contents/MacOS in the app, .build/<config> for the
    /// CLI. `EKO_LOCAL_STT` overrides it (tests).
    public static var helper: URL? {
        let candidates = [ProcessInfo.processInfo.environment["EKO_LOCAL_STT"].map { URL(fileURLWithPath: $0) },
                          Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
                              .appendingPathComponent("eko-local-stt")]
        return candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    // MARK: Install

    public enum InstallError: LocalizedError, Equatable {
        case unsupportedMac, httpStatus(Int, String), checksum(String), unpack(String)
        public var errorDescription: String? {
            switch self {
            case .unsupportedMac: return "On-device transcripts need a Mac with Apple silicon (M1 or later)."
            case let .httpStatus(code, file): return "Download of \(file) failed (HTTP \(code)). Try again later."
            case let .checksum(file): return "\(file) did not match its expected checksum, so it was not installed. Try again."
            case let .unpack(detail): return "The speech engine could not be unpacked: \(detail)"
            }
        }
    }

    /// Downloads, checks and installs the engine; replaces an older install only once everything is in place.
    /// `progress` gets 0…1 (on any thread).
    public static func install(progress: @escaping (Double) -> Void = { _ in }) async throws {
        guard isSupportedMac else { throw InstallError.unsupportedMac }
        try NotesSettings.ensureSupportDirectory()
        try await install(library: library, weights: weights, into: files, progress: progress)
    }

    static func install(library: Asset, weights: Asset, into files: Files, progress: @escaping (Double) -> Void) async throws {
        let fm = FileManager.default
        let parent = files.directory.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Staging on the same volume, so the final step is a rename.
        let staging = parent.appendingPathComponent(".install-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }

        let total = Double(library.size + weights.size)
        let tarball = staging.appendingPathComponent("library.tar.gz")
        try await download(library, to: tarball) { progress(Double($0) / total) }
        let unpacked = staging.appendingPathComponent("unpacked", isDirectory: true)
        try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
        try untar(tarball, into: unpacked)
        let libFolder = unpacked.appendingPathComponent(tarballFolder, isDirectory: true)
        guard fm.fileExists(atPath: libFolder.appendingPathComponent("libtranscribe.dylib").path) else {
            throw InstallError.unpack("libtranscribe.dylib is missing from the download")
        }
        let target = Files(directory: staging.appendingPathComponent("engine", isDirectory: true))
        try fm.createDirectory(at: target.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.moveItem(at: libFolder, to: target.libraryFile.deletingLastPathComponent())

        try await download(weights, to: target.modelFile) { progress(Double(library.size + $0) / total) }
        let marker = try JSONSerialization.data(withJSONObject: ["version": version, "installed": ISO8601DateFormatter().string(from: Date())],
                                                options: [.prettyPrinted, .sortedKeys])
        try marker.write(to: target.marker)

        if fm.fileExists(atPath: files.directory.path) { try fm.removeItem(at: files.directory) }
        try fm.moveItem(at: target.directory, to: files.directory)
        progress(1)
    }

    public static func remove() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    /// Downloads `asset` to `destination` and checks its SHA-256; nothing is left at `destination` on failure.
    static func download(_ asset: Asset, to destination: URL, progress: @escaping (Int64) -> Void) async throws {
        let file = asset.url.lastPathComponent
        let temporary = try await Downloader.fetch(asset.url, progress: progress)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard try sha256(of: temporary) == asset.sha256 else { throw InstallError.checksum(file) }
        try FileManager.default.moveItem(at: temporary, to: destination)
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func untar(_ tarball: URL, into dir: URL) throws {
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", tarball.path, "-C", dir.path]
        let errors = Pipe()
        tar.standardError = errors
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else {
            let text = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw InstallError.unpack(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

/// One file download with progress and cancellation, kept on disk (the model is 0.5 GB).
private final class Downloader: NSObject, URLSessionDownloadDelegate {
    private var continuation: CheckedContinuation<URL, Error>?
    private let progress: (Int64) -> Void
    private let lock = NSLock()

    private init(progress: @escaping (Int64) -> Void) { self.progress = progress }

    static func fetch(_ url: URL, progress: @escaping (Int64) -> Void) async throws -> URL {
        let downloader = Downloader(progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: downloader, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                downloader.lock.withLock { downloader.continuation = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        let continuation = lock.withLock { () -> CheckedContinuation<URL, Error>? in
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            finish(.failure(LocalEngine.InstallError.httpStatus(http.statusCode, downloadTask.originalRequest?.url?.lastPathComponent ?? "a file")))
            return
        }
        // The system deletes `location` when this returns: keep the file.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("eko-download-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: kept)
            finish(.success(kept))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure((error as? URLError)?.code == .cancelled ? CancellationError() : error))
        }
    }
}
