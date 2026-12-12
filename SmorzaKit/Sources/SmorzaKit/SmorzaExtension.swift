import Foundation

/// A part built into Smorza that adds features to it. Smorza runs the same without one: every requirement has a
/// default that changes nothing.
@MainActor
public protocol SmorzaExtension: AnyObject {
    /// Once at launch, after the mixer started.
    func start(host: any SmorzaHost)
    /// As the app quits.
    func stop()
    /// Whether a feature Smorza itself implements is offered, and whether it is unlocked.
    func access(to feature: HostFeature) -> FeatureAccess
    /// The user reached for a locked feature, so the extension can say how to unlock it.
    func requestAccess(to feature: HostFeature)
    /// The user used one of the features `access(to:)` unlocks.
    func hostDidUse(_ feature: HostFeature)
    /// The mixer's apps changed: one came or went, or started or stopped playing or using the microphone.
    func hostAppsDidChange()
    /// Whether the app's sound has to go through Smorza although it plays at 100% on the system output.
    func processesAudio(ofApp key: String) -> Bool
    /// Devices the app also plays on, by UID, next to the one it plays on now. Smorza routes an app with any and
    /// leaves out devices that are not connected; `SmorzaHost.processingDidChange(forApp:)` applies a change.
    func additionalOutputs(forApp key: String) -> [String]
    /// The processor for a route Smorza is building for the app, at the rate the route plays, or nil to play it as
    /// Smorza does on its own. Asked once per route, so a processor that has to follow later changes reads them as
    /// it plays; `SmorzaHost.extensionDidChange()` builds every route again.
    func makeProcessor(forApp key: String, sampleRate: Double) -> (any AudioProcessor)?
    /// Rows the panel shows.
    func panelRows() -> [PanelRow]
    /// Items added to an app row's context menu.
    func appMenuItems(forApp key: String) -> [AppMenuItem]
    /// Tabs the settings window shows after its own.
    func settingsTabs() -> [SettingsTab]
    /// Rows added to the settings window's shortcuts.
    func shortcutRows() -> [SettingsRow]
    /// The user saved the mix as a profile, new or over one with the same name.
    func profileDidSave(id: UUID)
    /// Smorza switched to a profile, after setting its apps.
    func profileDidApply(id: UUID)
    func profileDidDelete(id: UUID)
}

extension SmorzaExtension {
    public func start(host: any SmorzaHost) {}
    public func stop() {}
    public func access(to feature: HostFeature) -> FeatureAccess { .hidden }
    public func requestAccess(to feature: HostFeature) {}
    public func hostDidUse(_ feature: HostFeature) {}
    public func hostAppsDidChange() {}
    public func processesAudio(ofApp key: String) -> Bool { false }
    public func additionalOutputs(forApp key: String) -> [String] { [] }
    public func makeProcessor(forApp key: String, sampleRate: Double) -> (any AudioProcessor)? { nil }
    public func panelRows() -> [PanelRow] { [] }
    public func appMenuItems(forApp key: String) -> [AppMenuItem] { [] }
    public func settingsTabs() -> [SettingsTab] { [] }
    public func shortcutRows() -> [SettingsRow] { [] }
    public func profileDidSave(id: UUID) {}
    public func profileDidApply(id: UUID) {}
    public func profileDidDelete(id: UUID) {}
}
