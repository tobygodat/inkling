#if os(iOS)
import BackgroundTasks
import Foundation
import InklingCore

/// Carries book audio on while the iPhone charges with the app out of sight. The system picks the
/// time, usually overnight, and may take it back at any point.
@MainActor
final class BookRenderBackground {
    /// Must be listed under `BGTaskSchedulerPermittedIdentifiers` as `$(INKLING_BUNDLE_ID).book-audio`.
    static let identifier = (Bundle.main.bundleIdentifier ?? "") + ".book-audio"

    private let coordinator: BookRenderCoordinator
    private let power: BookRenderPower
    private var task: BGTask?
    private var registered = false

    init(_ coordinator: BookRenderCoordinator, power: BookRenderPower) {
        self.coordinator = coordinator
        self.power = power
    }

    /// Call once, before the app finishes launching: from the App's `init` or
    /// `didFinishLaunching`. The system kills an app that registers late or twice.
    func register() {
        guard !registered else { return }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) { task in
            // `using: .main` runs this on the main queue.
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated { self.run(task) }
        }
    }

    /// Call as the app leaves the screen. Asks for time if a book is unfinished, and withdraws the
    /// request if none is. A new request replaces the last.
    func schedule() async {
        guard registered else { return }
        await coordinator.restore().value
        guard coordinator.hasPendingWork else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
            return
        }
        await Self.submit(Self.identifier)
    }

    /// Off the main thread, as the scheduler asks. A refusal, as in the Simulator or with
    /// Background App Refresh off, leaves the work for when the app is open.
    @concurrent
    private nonisolated static func submit(_ identifier: String) async {
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = false
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            try? await BGTaskScheduler.shared.submitTaskRequest(request)
            return
        }
        #endif
        try? BGTaskScheduler.shared.submit(request)
    }

    private func run(_ task: BGTask) {
        self.task = task
        let id = ObjectIdentifier(task)
        task.expirationHandler = {
            Task { @MainActor in
                guard self.isCurrent(id) else { return }
                self.coordinator.endBackgroundTime()
                self.finish(id, success: false)
            }
        }
        power.onPowerIfUnknown = true
        Task {
            // Ask for the next stretch first. An expiring task has no time left for it.
            await schedule()
            guard isCurrent(id) else { return }
            await coordinator.useBackgroundTime()
            guard isCurrent(id) else { return }
            await schedule()
            finish(id, success: true)
        }
    }

    private func isCurrent(_ id: ObjectIdentifier) -> Bool { task.map(ObjectIdentifier.init) == id }

    /// The first of the work and the expiration to get here completes the task.
    private func finish(_ id: ObjectIdentifier, success: Bool) {
        guard let task, isCurrent(id) else { return }
        self.task = nil
        power.onPowerIfUnknown = false
        task.setTaskCompleted(success: success)
    }
}
#endif
