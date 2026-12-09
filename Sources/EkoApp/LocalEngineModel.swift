import EkoCore
import Foundation

/// Install state of the on-device speech engine (LocalEngine), for Settings. One per app, so a download keeps
/// going, and stays visible, when Settings is closed and reopened.
@MainActor
final class LocalEngineModel: ObservableObject {
    static let shared = LocalEngineModel()

    enum Phase: Equatable {
        case notInstalled, installing(Double), installed, failed(String)
    }

    @Published private(set) var phase: Phase
    private var task: Task<Void, Never>?

    private init() {
        phase = LocalEngine.isInstalled ? .installed : .notInstalled
    }

    func install() {
        guard task == nil else { return }
        phase = .installing(0)
        RecordingSession.dlog("notes: installing the on-device speech engine")
        task = Task {
            do {
                try await LocalEngine.install { fraction in
                    Task { @MainActor in
                        // Many callbacks per second: publish whole-percent steps only.
                        if case let .installing(shown) = self.phase, Int(fraction * 100) != Int(shown * 100) {
                            self.phase = .installing(fraction)
                        }
                    }
                }
                phase = .installed
                RecordingSession.dlog("notes: on-device speech engine installed")
            } catch is CancellationError {
                phase = .notInstalled
            } catch {
                phase = .failed(error.localizedDescription)
                RecordingSession.dlog("notes: on-device speech engine install failed: \(error.localizedDescription)")
            }
            task = nil
        }
    }

    func cancel() {
        task?.cancel()
    }

    func remove() {
        do {
            try LocalEngine.remove()
            phase = .notInstalled
            RecordingSession.dlog("notes: on-device speech engine removed")
        } catch {
            phase = .failed("Could not remove the speech engine: \(error.localizedDescription)")
        }
    }
}
