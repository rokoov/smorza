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
    /// Whether the app's sound has to go through Smorza although it plays at 100% on the system output.
    func processesAudio(ofApp key: String) -> Bool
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
}

extension SmorzaExtension {
    public func start(host: any SmorzaHost) {}
    public func stop() {}
    public func access(to feature: HostFeature) -> FeatureAccess { .hidden }
    public func requestAccess(to feature: HostFeature) {}
    public func hostDidUse(_ feature: HostFeature) {}
    public func processesAudio(ofApp key: String) -> Bool { false }
    public func makeProcessor(forApp key: String, sampleRate: Double) -> (any AudioProcessor)? { nil }
    public func panelRows() -> [PanelRow] { [] }
    public func appMenuItems(forApp key: String) -> [AppMenuItem] { [] }
    public func settingsTabs() -> [SettingsTab] { [] }
    public func shortcutRows() -> [SettingsRow] { [] }
}
