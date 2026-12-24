import Foundation
import InklingCore

#if os(macOS)
import IOKit.ps
#else
import UIKit
#endif

/// Keeps a coordinator's conditions current for as long as the app runs.
@MainActor
final class BookRenderPower {
    private let coordinator: BookRenderCoordinator
    private var observers: [NSObjectProtocol] = []
    #if os(macOS)
    private var source: CFRunLoopSource?
    #else
    /// A background task that requires power is proof of it before the battery has reported.
    var onPowerIfUnknown = false { didSet { refresh() } }
    #endif

    init(_ coordinator: BookRenderCoordinator) {
        self.coordinator = coordinator
        observe(.NSProcessInfoPowerStateDidChange)
        observe(ProcessInfo.thermalStateDidChangeNotification)
        #if os(macOS)
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            // The source is on the main run loop, and invalidated before this object goes.
            let address = UInt(bitPattern: context)
            MainActor.assumeIsolated {
                guard let context = UnsafeRawPointer(bitPattern: address) else { return }
                Unmanaged<BookRenderPower>.fromOpaque(context).takeUnretainedValue().refresh()
            }
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        #else
        UIDevice.current.isBatteryMonitoringEnabled = true
        observe(UIDevice.batteryStateDidChangeNotification)
        #endif
        refresh()
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        #if os(macOS)
        if let source { CFRunLoopSourceInvalidate(source) }
        #endif
    }

    /// Also worth calling when the app comes forward, since a suspended app misses notifications.
    func refresh() {
        let process = ProcessInfo.processInfo
        coordinator.conditions = BookRenderConditions(
            externalPower: externalPower, lowPowerMode: process.isLowPowerModeEnabled, thermalState: process.thermalState
        )
    }

    private var externalPower: Bool {
        #if os(macOS)
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let provider = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return provider as String == kIOPSACPowerValue
        #else
        #if DEBUG && targetEnvironment(simulator)
        // A headless Simulator has no battery to plug in. Exercise the same
        // monitor and queue on the snapshot bundle, with no real audio session.
        let environment = ProcessInfo.processInfo.environment
        if environment["INKLING_FAKE_AI"] == "1", environment["INKLING_SILENT_SPEECH"] == "1",
           environment["INKLING_DATA_DIR"] != nil, let power = environment["INKLING_TEST_BOOK_POWER"] {
            return power == "1"
        }
        #endif
        switch UIDevice.current.batteryState {
        case .charging, .full: return true
        case .unplugged: return false
        default: return onPowerIfUnknown
        }
        #endif
    }

    private func observe(_ name: Notification.Name) {
        // These arrive on any queue.
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
    }
}
