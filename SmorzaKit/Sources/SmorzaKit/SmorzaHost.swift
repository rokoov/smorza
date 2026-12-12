import AppKit

/// What Smorza offers the extension built into it: the mixer's apps, outputs and profiles, and the changes the
/// user could make by hand.
@MainActor
public protocol SmorzaHost: AnyObject {
    /// The apps in the mixer, as its rows show them.
    var apps: [HostApp] { get }
    /// The app the playing-app shortcuts change now, if any.
    var targetApp: String? { get }
    /// Apps recording from a microphone now, by key, whether or not the mixer lists them: helpers count for their
    /// app, so a call in a browser tab names the browser.
    var appsUsingMicrophone: Set<String> { get }
    func setVolume(_ volume: Double, ofApp key: String)
    func setMuted(_ isMuted: Bool, ofApp key: String)
    var isMuteAllOn: Bool { get }
    func setMuteAll(_ isOn: Bool)
    /// The devices sound can go to.
    var outputDevices: [HostOutputDevice] { get }
    var systemOutputUID: String { get }
    func setSystemOutput(uid: String)
    var profiles: [HostProfile] { get }
    func applyProfile(id: UUID)
    /// Saves the mix as it is now as a profile, as the Profiles menu does, and returns its id. A profile with the same
    /// name is replaced; a name with nothing in it saves nothing.
    func saveProfile(named name: String) -> UUID?
    /// The app's own colour, the one tinted sliders use.
    func tint(ofApp key: String) -> NSColor?
    /// The extension's features or their access changed: Smorza asks again and builds every route anew.
    func extensionDidChange()
    /// Whether the extension processes one app's sound changed: Smorza routes the app or lets it go. A route that
    /// stays keeps its processor.
    func processingDidChange(forApp key: String)
    /// Opens the settings window on the extension's tab with this id, or on the tab the user left it at.
    func showSettings(tab: String?)
}

extension SmorzaHost {
    public func showSettings() {
        showSettings(tab: nil)
    }
}
