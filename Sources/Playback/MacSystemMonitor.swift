#if os(macOS)
import AppKit
import CoreAudio

/// macOS counterpart of the iOS route-change and lifecycle logging: logs output-device changes,
/// sleep / wake, screen lock and app activation, so a pause can be matched with its cause.
@MainActor
final class MacSystemMonitor {
    /// The one monitor; listeners are process-wide.
    static let shared = MacSystemMonitor()

    private let log = SpikeLog.shared
    private var tasks: [Task<Void, Never>] = []
    private var audioListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var lastOutput = ""

    private init() {}

    /// Starts listening; calling it again does nothing.
    func start() {
        guard self.tasks.isEmpty, self.audioListeners.isEmpty else { return }
        self.lastOutput = DeviceContext.audioOutput
        self.log.log("audio", "output \(self.lastOutput) devices=\(DeviceContext.deviceCount)")

        self.listen(kAudioHardwarePropertyDefaultOutputDevice) {
            MainActor.assumeIsolated { MacSystemMonitor.shared.outputChanged() }
        }
        self.listen(kAudioHardwarePropertyDevices) {
            MainActor.assumeIsolated { MacSystemMonitor.shared.devicesChanged() }
        }

        self.observe(NSWorkspace.shared.notificationCenter, [
            (NSWorkspace.willSleepNotification, "willSleep"),
            (NSWorkspace.didWakeNotification, "didWake"),
            (NSWorkspace.screensDidSleepNotification, "screensDidSleep"),
            (NSWorkspace.screensDidWakeNotification, "screensDidWake"),
            (NSWorkspace.sessionDidResignActiveNotification, "sessionDidResignActive"),
            (NSWorkspace.sessionDidBecomeActiveNotification, "sessionDidBecomeActive"),
        ], category: "system")
        self.observe(DistributedNotificationCenter.default(), [
            (Notification.Name("com.apple.screenIsLocked"), "screenLocked"),
            (Notification.Name("com.apple.screenIsUnlocked"), "screenUnlocked"),
        ], category: "system")
        self.observe(NotificationCenter.default, [
            (NSApplication.didBecomeActiveNotification, "didBecomeActive"),
            (NSApplication.didResignActiveNotification, "didResignActive"),
            (NSApplication.didHideNotification, "didHide"),
            (NSApplication.didUnhideNotification, "didUnhide"),
        ], category: "app")
    }

    /// Removes every listener and observer.
    func stop() {
        self.tasks.forEach { $0.cancel() }
        self.tasks.removeAll()
        for (address, block) in self.audioListeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
        }
        self.audioListeners.removeAll()
    }

    private func listen(_ selector: AudioObjectPropertySelector, _ action: @escaping @Sendable () -> Void) {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { _, _ in action() }
        let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
        if status == noErr {
            self.audioListeners.append((address, block))
        } else {
            self.log.log("audio", "listener failed \(status)")
        }
    }

    private func outputChanged() {
        let now = DeviceContext.audioOutput
        guard now != self.lastOutput else { return }
        self.log.log("audio", "output → \(now) (was \(self.lastOutput))")
        self.lastOutput = now
    }

    private func devicesChanged() {
        self.log.log("audio", "devices changed: \(DeviceContext.deviceCount), output \(DeviceContext.audioOutput)")
    }

    private func observe(_ center: NotificationCenter, _ names: [(Notification.Name, String)], category: String) {
        for (name, label) in names {
            self.tasks.append(Task { [weak self] in
                for await _ in center.notifications(named: name) {
                    self?.log.log(category, label)
                }
            })
        }
    }
}
#endif
