import AppKit
import MixerCore
import SmorzaKit
import SwiftUI

/// What the built-in extension sees of the mixer and may change, through the same calls the panel and the
/// shortcuts make.
@MainActor
final class ExtensionHost: SmorzaHost {
    private unowned let model: MixerModel
    private let openSettings: () -> Void

    init(model: MixerModel, showSettings: @escaping () -> Void) {
        self.model = model
        openSettings = showSettings
    }

    var apps: [HostApp] {
        model.entries.map { entry in
            HostApp(
                id: entry.id,
                name: entry.name,
                icon: entry.icon,
                volume: entry.volume,
                isMuted: entry.isMuted,
                isPlaying: entry.isPlaying,
                isRunning: entry.isRunning,
                outputDeviceUID: entry.outputDeviceUID
            )
        }
    }

    var targetApp: String? { model.targetApp() }

    var appsUsingMicrophone: Set<String> { model.appsUsingMicrophone }

    func setVolume(_ volume: Double, ofApp key: String) {
        model.setVolume(volume, for: key)
    }

    func setMuted(_ isMuted: Bool, ofApp key: String) {
        model.changeMute(isMuted ? .mute : .unmute, for: key)
    }

    var isMuteAllOn: Bool { model.muteAll != nil }

    func setMuteAll(_ isOn: Bool) {
        model.changeMuteAll(isOn ? .mute : .unmute)
    }

    var outputDevices: [HostOutputDevice] {
        model.output.devices.map { HostOutputDevice(uid: $0.uid, name: $0.name, symbolName: $0.symbolName) }
    }

    var systemOutputUID: String { model.output.deviceUID }

    func setSystemOutput(uid: String) {
        guard let device = model.output.devices.first(where: { $0.uid == uid }) else { return }
        model.output.select(device)
    }

    var profiles: [HostProfile] {
        model.profiles.map { HostProfile(id: $0.id, name: $0.name) }
    }

    func applyProfile(id: UUID) {
        guard let profile = model.profiles.first(where: { $0.id == id }) else { return }
        model.applyProfile(profile)
    }

    func saveProfile(named name: String) -> UUID? {
        model.saveProfile(named: name, mutesOtherApps: false)
    }

    func tint(ofApp key: String) -> NSColor? {
        guard let icon = model.entries.first(where: { $0.id == key })?.icon,
            let tint = model.appTints.tint(for: key, icon: icon)
        else { return nil }
        return NSColor(tint)
    }

    func extensionDidChange() {
        model.extensionChanged()
    }

    func processingDidChange(forApp key: String) {
        model.processingChanged(for: key)
    }

    func showSettings(tab: String?) {
        if let tab {
            model.settingsTab = tab
        }
        openSettings()
    }
}
