import Foundation
#if os(iOS)
import AVFoundation
import UIKit
#else
import AppKit
import CoreAudio
import CoreGraphics
#endif

/// Device facts for playback diagnostics: audio output, app state and lock / display state.
@MainActor
enum DeviceContext {
    #if os(iOS)
    /// Current audio output: iOS route port types (`BluetoothA2DPOutput`), macOS default output
    /// device transport and id (`bluetooth#93`).
    static var audioOutput: String {
        AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue).joined(separator: ",")
    }

    /// `active` / `inactive` / `background` on iOS; `active` or `inactive` plus `,hidden` and
    /// `,occluded` on macOS.
    static var appState: String {
        switch UIApplication.shared.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "?"
        }
    }

    /// iOS: `locked` / `unlocked` (protected data); macOS: `locked` / `unlocked`, plus
    /// `,display-asleep` and `,off-console` when they apply.
    static var lockState: String {
        UIApplication.shared.isProtectedDataAvailable ? "unlocked" : "locked"
    }
    #else
    /// Current audio output: iOS route port types (`BluetoothA2DPOutput`), macOS default output
    /// device transport and id (`bluetooth#93`).
    static var audioOutput: String {
        let device: AudioDeviceID = self.property(
            AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, default: 0
        )
        guard device != 0 else { return "none" }
        let transport: UInt32 = self.property(device, kAudioDevicePropertyTransportType, default: 0)
        let name: String = switch transport {
        case kAudioDeviceTransportTypeBuiltIn: "builtin"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "bluetooth"
        case kAudioDeviceTransportTypeAirPlay: "airplay"
        case kAudioDeviceTransportTypeUSB: "usb"
        case kAudioDeviceTransportTypeHDMI: "hdmi"
        case kAudioDeviceTransportTypeDisplayPort: "displayport"
        case kAudioDeviceTransportTypeVirtual: "virtual"
        case kAudioDeviceTransportTypeAggregate: "aggregate"
        case kAudioDeviceTransportTypeThunderbolt: "thunderbolt"
        default: String(format: "0x%08x", transport)
        }
        return "\(name)#\(device)"
    }

    /// `active` / `inactive` / `background` on iOS; `active` or `inactive` plus `,hidden` and
    /// `,occluded` on macOS.
    static var appState: String {
        var state = NSApp.isActive ? "active" : "inactive"
        if NSApp.isHidden { state += ",hidden" }
        if !NSApp.windows.contains(where: { $0.isVisible && $0.occlusionState.contains(.visible) }) {
            state += ",occluded"
        }
        return state
    }

    /// iOS: `locked` / `unlocked` (protected data); macOS: `locked` / `unlocked`, plus
    /// `,display-asleep` and `,off-console` when they apply.
    static var lockState: String {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        var parts = [session?["CGSSessionScreenIsLocked"] as? Bool == true ? "locked" : "unlocked"]
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { parts.append("display-asleep") }
        if session?["kCGSSessionOnConsoleKey"] as? Bool == false { parts.append("off-console") }
        return parts.joined(separator: ",")
    }

    /// Number of audio devices CoreAudio lists (inputs and outputs).
    static var deviceCount: Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr
        else { return 0 }
        return Int(size) / MemoryLayout<AudioDeviceID>.size
    }

    private static func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, default value: T) -> T {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var result = value
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result)
        return status == noErr ? result : value
    }
    #endif
}
