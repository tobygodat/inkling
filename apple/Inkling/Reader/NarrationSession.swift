#if os(iOS)
import AVFAudio
import Foundation
import MediaPlayer

/// Own the phone's audio session and remote commands only while this reader has the floor.
@MainActor
final class NarrationSession {
    private weak var narration: Narration?
    private let title: String
    private let audio = AVAudioSession.sharedInstance()
    private var active = false
    private var interrupted = false
    private var commands: [(MPRemoteCommand, Any)] = []
    private var observers: [NSObjectProtocol] = []

    init(_ narration: Narration, title: String) {
        self.narration = narration
        self.title = title
        let remote = MPRemoteCommandCenter.shared()
        bind(remote.playCommand) { $0.resume() }
        bind(remote.pauseCommand) { $0.pause() }
        bind(remote.stopCommand) { $0.stop() }
        bind(remote.nextTrackCommand) { $0.next() }
        bind(remote.previousTrackCommand) { $0.previous() }
        bind(remote.togglePlayPauseCommand) {
            if $0.state == .playing { $0.pause() } else { $0.resume() }
        }
        observe(AVAudioSession.routeChangeNotification) { note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            return reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue ? .disconnected : nil
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { _ in .reset }
        observeInterruptions()
    }

    func activate() throws {
        try audio.setCategory(.playback, mode: .spokenAudio)
        try audio.setPrefersInterruptionOnRouteDisconnect(true)
        try audio.setActive(true)
        active = true
        interrupted = false
        update()
    }

    func update() {
        guard let narration else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: narration.rate,
            MPNowPlayingInfoPropertyPlaybackRate: narration.state == .playing ? narration.rate : 0
        ]
    }

    func pause() {
        interrupted = false
        deactivate()
        update()
    }

    func close() {
        narration = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        for (command, token) in commands { command.removeTarget(token) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        deactivate()
    }

    private func deactivate() {
        guard active else { return }
        active = false
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func bind(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Narration) -> Void) {
        let token = command.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, let narration = self.narration else { return }
                self.interrupted = false
                action(narration)
            }
            return .success
        }
        commands.append((command, token))
    }

    private enum Event: Sendable {
        case disconnected, reset, interrupted, ended(resume: Bool)
    }

    private func observe(_ name: Notification.Name, _ event: @escaping @Sendable (Notification) -> Event?) {
        let observer = NotificationCenter.default.addObserver(forName: name, object: audio, queue: nil) { [weak self] note in
            guard let event = event(note) else { return }
            Task { @MainActor in self?.handle(event) }
        }
        observers.append(observer)
    }

    private func handle(_ event: Event) {
        guard let narration else { return }
        switch event {
        case .disconnected:
            interrupted = false
            narration.pause()
        case .reset:
            narration.stop()
            narration.notice = "Audio was reset. Start listening again to continue."
        case .interrupted:
            guard narration.state == .playing else { return }
            active = false
            narration.pause()
            interrupted = true
        case .ended(let resume):
            guard interrupted else { return }
            interrupted = false
            if resume { narration.resume() }
        }
    }

    private func observeInterruptions() {
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            observe(AVAudioSession.didBecomeInactiveNotification) { note in
                let context = note.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext
                guard context?.source == .system else { return nil }
                return context?.interruptionContext?.reason == .routeDisconnected ? .disconnected : .interrupted
            }
            observe(AVAudioSession.resumptionRecommendationNotification) { note in
                let context = note.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
                return .ended(resume: context?.recommendation == .shouldResume)
            }
            return
        }
        #endif
        observe(AVAudioSession.interruptionNotification) { note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.began.rawValue {
                let reason = note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
                return reason == AVAudioSession.InterruptionReason.routeDisconnected.rawValue ? .disconnected : .interrupted
            }
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            return .ended(resume: AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume))
        }
    }
}
#endif
