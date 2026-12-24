import InklingCore
import SwiftUI

/// One owner for the entire app, including an iPhone launch with no reader scene.
@MainActor
final class BookAudio {
    private let coordinator: BookRenderCoordinator
    private let power: BookRenderPower
    #if os(iOS)
    private let background: BookRenderBackground
    private var transition = UIBackgroundTaskIdentifier.invalid
    #endif

    init(shelf: Shelf) {
        let voices = NarrationVoices.shared
        let jobs = BookRenderCoordinator { [weak shelf, weak voices] id in
            guard let shelf, let voices else { return nil }
            return await NarrationBook.reopen(id: id, shelf: shelf, voices: voices)
        }
        coordinator = jobs
        voices.books = jobs
        #if os(iOS)
        jobs.isActive = false
        #endif
        power = BookRenderPower(jobs)
        #if os(iOS)
        background = BookRenderBackground(jobs, power: power)
        background.register()
        #endif
        jobs.restore()
    }

    func changed(_ phase: ScenePhase) {
        if phase == .active {
            power.refresh()
            coordinator.isActive = true
            coordinator.restore()
        } else if phase == .background {
            NarrationVoices.shared.audition.stop()
            #if os(iOS)
            coordinator.isActive = false
            guard transition == .invalid else { return }
            transition = UIApplication.shared.beginBackgroundTask(withName: "Schedule book audio") { [weak self] in
                self?.finishTransition()
            }
            Task {
                await background.schedule()
                finishTransition()
            }
            #endif
        }
    }

    #if os(iOS)
    private func finishTransition() {
        guard transition != .invalid else { return }
        UIApplication.shared.endBackgroundTask(transition)
        transition = .invalid
    }
    #endif
}
