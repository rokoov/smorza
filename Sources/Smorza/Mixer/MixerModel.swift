import AppKit
import CoreAudio
import Foundation
import KeyboardShortcuts
import MixerCore
import Observation
import SmorzaKit

/// The state the panel shows, and the link between the audio clients, the saved settings, the
/// capture check and the routes.
@MainActor
@Observable
final class MixerModel {
    enum Timing {
        /// How often playing states are read again while routing or while the panel is open,
        /// because macOS does not announce every change.
        static let heartbeat: Duration = .seconds(1)
        /// Pause after waking from sleep, while devices come back, before routes are rebuilt.
        static let wakeRebuild: Duration = .seconds(2)
        /// How often the level meters read the routes while the panel is open.
        static let meterUpdate: Duration = .milliseconds(50)
        /// The same with Reduce Motion on: a calm reading twice a second instead of a moving bar.
        static let calmMeterUpdate: Duration = .milliseconds(500)
    }

    private(set) var entries: [MixerEntry] = []
    private(set) var profiles: [Profile] = []
    /// The app playing solo, with every other app in the mixer muted.
    private(set) var solo: SoloSession?
    /// Every app in the mixer muted by Mute All.
    private(set) var muteAll: MuteAllSession?
    /// The user's order of output devices, for automatic switching.
    private(set) var outputPriority = OutputPriority()
    /// The apps Smorza leaves alone, by key.
    private(set) var ignoredApps: [String] = []
    let output = SystemOutput()
    /// The volume of alert and notification sounds.
    let alerts = AlertVolume()
    /// How far the sliders go: to 100%, or to 200% where the built-in extension unlocks boost.
    private(set) var volumeScale = VolumeScale.standard
    /// Saved mixes and their shortcuts, where the built-in extension unlocks them.
    private(set) var isProfilesEnabled = false
    /// The settings window's tab, when the built-in extension adds tabs: the window's own settings, or one of the
    /// extension's by id.
    var settingsTab = MixerModel.generalSettingsTab
    static let generalSettingsTab = "general"
    let volumeKeys = VolumeKeys()
    let meters = MeterLevels()
    /// Each app's colour, for sliders tinted with it.
    @ObservationIgnored let appTints = AppTints()
    /// Off only for the `--snapshot` previews, which must never touch anyone's audio.
    @ObservationIgnored var routesAudio = true
    /// While the welcome window explains the permission, routes wait, so macOS does not ask first.
    @ObservationIgnored var defersCaptureCheck = false

    private let capture = CaptureCheckController()
    private let routes = RouteManager()
    @ObservationIgnored private let monitor = AudioProcessMonitor()
    @ObservationIgnored private let resolver = AppResolver()
    @ObservationIgnored private let store = MixerSettingsStore()
    @ObservationIgnored private let hotKeys = HotKeyCenter()
    @ObservationIgnored private let hud = VolumeHUD()
    @ObservationIgnored private var identities: [AudioObjectID: AppIdentity] = [:]
    @ObservationIgnored private var listedKeys: Set<String> = []
    /// When each app was last seen playing, for the order of the quiet rows.
    @ObservationIgnored private var lastPlayed: [String: Date] = [:]
    /// When each playing app started, for the target app.
    @ObservationIgnored private var playingSince: [String: Date] = [:]
    @ObservationIgnored private let heldKey = HeldKey()
    /// Whether the volume key now held went to an app, so its release goes there too.
    @ObservationIgnored private var tookVolumeKey = false
    /// False until the first output device is read, so starting up shows no overlay.
    @ObservationIgnored private var hasLoadedOutput = false
    @ObservationIgnored private var rowSummary: [String] = []
    private(set) var isPanelVisible = false
    @ObservationIgnored private var isDemo = false
    /// Set once the app quits: from then on nothing touches audio.
    @ObservationIgnored private var hasShutDown = false
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var meterLoop: Task<Void, Never>?
    @ObservationIgnored private var napBlocker: NSObjectProtocol?
    @ObservationIgnored private var restartListener: PropertyListener?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var launchObserver: NSObjectProtocol?
    /// The devices connected at the last change, nil before the first list: new ones can switch a profile on.
    @ObservationIgnored private var knownDeviceUIDs: Set<String>?
    /// The extension built into this copy: Smorza Pro in release builds, none in a build of this repository.
    @ObservationIgnored private let builtInExtension: (any SmorzaExtension)?
    @ObservationIgnored private var extensionHost: ExtensionHost?

    init() {
        builtInExtension = BuiltInExtension.make()
        applyExtensionAccess()
    }

    var captureState: CaptureCheckController.State { capture.state }
    var wasCaptureBlocked: Bool { capture.wasBlocked }
    var routingError: String? { routes.lastError ?? capture.lastError }

    func start() {
        monitor.onChange = { [weak self] in self?.clientsChanged() }
        output.onDeviceChange = { [weak self] in self?.outputDeviceChanged() }
        output.onDevicesChange = { [weak self] in self?.outputDevicesChanged() }
        output.onLevelsChange = { [weak self] in self?.outputLevelsChanged() }
        outputPriority = store.outputPriority
        ignoredApps = store.ignoredApps
        capture.onFinish = { [weak self] in self?.syncRoutes() }
        routes.onRetry = { [weak self] in self?.syncRoutes() }
        routes.onRoutesChanged = { [weak self] in self?.updateBackgroundWork() }
        routes.makeProcessor = { [weak self] key, sampleRate in
            self?.builtInExtension?.makeProcessor(forApp: key, sampleRate: sampleRate)
        }
        output.start()
        hasLoadedOutput = true
        applyOutputPriority()
        monitor.start()
        listenForServiceRestart()
        profilesChanged()
        volumeKeys.onKey = { [weak self] key, isPressed, isFine in
            self?.handleVolumeKey(key, isPressed: isPressed, isFine: isFine) ?? false
        }
        volumeKeys.start()
        KeyboardShortcuts.onKeyUp(for: .muteAll) { [weak self] in
            self?.toggleMuteAll()
        }
        KeyboardShortcuts.onKeyDown(for: .targetVolumeUp) { [weak self] in
            self?.holdTargetStep(1)
        }
        KeyboardShortcuts.onKeyDown(for: .targetVolumeDown) { [weak self] in
            self?.holdTargetStep(-1)
        }
        for name in [KeyboardShortcuts.Name.targetVolumeUp, .targetVolumeDown] {
            KeyboardShortcuts.onKeyUp(for: name) { [weak self] in
                self?.heldKey.release()
            }
        }
        KeyboardShortcuts.onKeyDown(for: .targetMute) { [weak self] in
            self?.toggleTargetMute()
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemDidWake() }
        }
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let bundleID = app?.bundleIdentifier else { return }
            MainActor.assumeIsolated { self?.applyProfile(triggeredBy: .appOpened(bundleID: bundleID)) }
        }
        log.notice("Started")
    }

    /// Starts the built-in extension once the mixer runs. `showSettings` opens the settings window.
    func startExtension(showSettings: @escaping () -> Void) {
        guard let builtInExtension, extensionHost == nil else { return }
        let host = ExtensionHost(model: self, showSettings: showSettings)
        extensionHost = host
        builtInExtension.start(host: host)
    }

    func stopExtension() {
        guard extensionHost != nil else { return }
        builtInExtension?.stop()
    }

    var hasBuiltInExtension: Bool { builtInExtension != nil }

    /// How the built-in extension offers one of the features this app implements; hidden without one.
    func access(to feature: HostFeature) -> FeatureAccess {
        builtInExtension?.access(to: feature) ?? .hidden
    }

    /// The user reached for a locked feature.
    func requestAccess(to feature: HostFeature) {
        builtInExtension?.requestAccess(to: feature)
    }

    var extensionPanelRows: [PanelRow] { builtInExtension?.panelRows() ?? [] }
    var extensionSettingsTabs: [SettingsTab] { builtInExtension?.settingsTabs() ?? [] }
    var extensionShortcutRows: [SettingsRow] { builtInExtension?.shortcutRows() ?? [] }

    func extensionMenuItems(for key: String) -> [AppMenuItem] {
        builtInExtension?.appMenuItems(forApp: key) ?? []
    }

    /// A trial started or ended, or a license came or went: the sliders, profiles and routes follow, and
    /// every route is built again so it gets or loses its processor.
    func extensionChanged() {
        applyExtensionAccess()
        profilesChanged()
        syncRoutes()
        routes.rebuildAll(reason: "the extension changed")
    }

    /// What the extension does to one app's sound changed, so the app may need a route or no longer.
    func processingChanged(for key: String) {
        routes.clearFailures(for: key)
        syncRoutes()
    }

    /// Sample rows for README screenshots. The model is never started, so nothing is routed.
    func showDemo(_ demoEntries: [MixerEntry]) {
        isDemo = true
        routesAudio = false
        entries = demoEntries
    }

    func panelDidAppear() {
        guard !isPanelVisible else { return }
        // Fresh state first, while rows may still reorder; then they hold still until it closes.
        monitor.refreshPlaying()
        output.refreshLevels()
        if UserDefaults.standard.object(forKey: PanelPreferences.showsAlertsKey) as? Bool ?? true {
            alerts.refresh()
        }
        isPanelVisible = true
        updateBackgroundWork()
        log.notice("Panel opened")
    }

    func panelDidDisappear() {
        guard isPanelVisible else { return }
        isPanelVisible = false
        meters.clear()
        rebuildEntries(from: currentApps())
        updateBackgroundWork()
        log.notice("Panel closed")
    }

    func setVolume(_ volume: Double, for key: String) {
        var setting = store.volume(for: key, on: outputDeviceUID(for: key))
        setting.volume = volumeScale.clamped(volume)
        apply(setting, to: key)
    }

    /// Moves an app's slider by `change` of its length, for scrolling over its row.
    func nudgeVolume(of key: String, byPosition change: Double) {
        let current = volumeScale.clamped(store.volume(for: key, on: outputDeviceUID(for: key)).volume)
        let position = min(max(volumeScale.position(of: current) + change, 0), 1)
        setVolume(volumeScale.volume(atPosition: position), for: key)
    }

    /// Mutes, unmutes or toggles an app, for the Shortcuts actions and links.
    func changeMute(_ change: MuteChange, for key: String) {
        adjust(key) { $0.isMuted = change.applied(to: $0.isMuted) }
    }

    /// Mute All on, off or toggled, for the Shortcuts actions and links.
    func changeMuteAll(_ change: MuteChange) {
        guard change.applied(to: muteAll != nil) != (muteAll != nil) else { return }
        toggleMuteAll()
    }

    /// Turns an app up or down one 5% step, for the shortcuts and links. Turning it up unmutes it,
    /// like the volume keys.
    func stepVolume(of key: String, by direction: Int) {
        adjust(key) { setting in
            setting.volume = volumeScale.shortcutStepped(setting.volume, by: direction)
            if direction > 0 {
                setting.isMuted = false
            }
        }
    }

    /// The app the shortcuts for one app and the volume keys change: the one that started playing
    /// most recently, or the app in front when nothing plays. Nil when that is Smorza itself.
    func targetApp() -> String? {
        // macOS does not announce every start, and here the order matters.
        monitor.refreshPlaying()
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            .flatMap { $0 == Bundle.main.bundleIdentifier || ignoredApps.contains($0) ? nil : $0 }
        return TargetApp.choose(playingSince: playingSince, frontmost: frontmost)
    }

    /// Every app back to 100%, unmuted, on the system output, for the reset link. Pins stay.
    func resetAll() {
        endSolo(restoring: false)
        muteAll = nil
        for key in store.appKeys {
            routes.clearFailures(for: key)
        }
        store.resetApps()
        log.notice("Reset every app")
        syncRoutes()
    }

    /// The app a link names, by bundle identifier or by name, among the apps in the mixer, the
    /// running apps and then the installed ones.
    func appKey(matching name: String) -> String? {
        let known = entries.map { ($0.id, $0.name) } + shortcutApps().map { ($0.key, $0.name) }
        if let match = known.first(where: { $0.0.caseInsensitiveCompare(name) == .orderedSame }) {
            return match.0
        }
        if let match = known.first(where: { $0.1.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            return match.0
        }
        return resolver.identity(forBundleIdentifier: name)?.key
    }

    /// Shows an app's volume in the overlay, for a change made with the panel closed.
    func showVolumeOverlay(for key: String) {
        let identity =
            entries.first { $0.id == key }.map { (name: $0.name, icon: $0.icon) }
            ?? shortcutApp(id: key).map { (name: $0.name, icon: $0.icon) }
        guard let identity else { return }
        let setting = store.volume(for: key, on: outputDeviceUID(for: key))
        hud.show(
            VolumeHUDView(
                name: identity.name,
                icon: identity.icon,
                volume: volumeScale.clamped(setting.volume),
                isMuted: setting.isMuted,
                scale: volumeScale
            )
        )
    }

    /// Releases an app: no tap, its sound as macOS plays it, and no row. Its volumes, device and
    /// pin are forgotten.
    func ignore(_ key: String) {
        let name = entries.first { $0.id == key }?.name ?? key
        if solo?.key == key {
            endSolo(restoring: true)
        }
        store.setIgnored(true, for: key)
        ignoredApps = store.ignoredApps
        routes.clearFailures(for: key)
        listedKeys.remove(key)
        log.notice("Ignoring \(name, privacy: .public)")
        syncRoutes()
    }

    func stopIgnoring(_ key: String) {
        store.setIgnored(false, for: key)
        ignoredApps = store.ignoredApps
        let name = resolver.identity(forKey: key).name
        log.notice("No longer ignoring \(name, privacy: .public)")
        syncRoutes()
    }

    /// An ignored app's name and icon, also while it is not running.
    func ignoredIdentity(_ key: String) -> AppIdentity {
        resolver.identity(forKey: key)
    }

    /// Running apps with a bundle, for the app picker of the Shortcuts actions.
    func shortcutApps() -> [AppIdentity] {
        let ignored = Set(ignoredApps)
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .filter { !ignored.contains($0.bundleIdentifier ?? "") }
            .compactMap { app in
                guard let key = app.bundleIdentifier else { return nil }
                return AppIdentity(key: key, name: app.localizedName ?? key, icon: app.icon ?? NSImage())
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// An app a shortcut names, running or only installed.
    func shortcutApp(id: String) -> AppIdentity? {
        shortcutApps().first { $0.key == id } ?? resolver.identity(forBundleIdentifier: id)
    }

    /// Keeps an app's row while it is quiet or not running, or lets it go again.
    func togglePin(for key: String) {
        let isPinned = !store.settings(for: key).isPinned
        store.setPinned(isPinned, for: key)
        let name = entries.first { $0.id == key }?.name ?? key
        log.notice("\(isPinned ? "Pinned" : "Unpinned", privacy: .public) \(name, privacy: .public)")
        rebuildEntries(from: currentApps())
    }

    func toggleMute(for key: String) {
        changeMute(.toggle, for: key)
    }

    /// Mutes every other app in the mixer and unmutes this one. Soloing it again, or quitting it,
    /// puts every other app's mute back as it was.
    func toggleSolo(for key: String) {
        guard solo?.key != key else {
            endSolo(restoring: true)
            return
        }
        endMuteAll()
        endSolo(restoring: true)
        let session = SoloSession(
            key: key,
            mutesBefore: Dictionary(entries.map { ($0.id, $0.isMuted) }, uniquingKeysWith: { first, _ in first })
        )
        solo = session
        let name = entries.first { $0.id == key }?.name ?? key
        log.notice("Solo: \(name, privacy: .public)")
        setMutes(session.mutes)
    }

    /// Mutes every app in the mixer, or gives each one its mute from before. Shown in the overlay,
    /// since the shortcut works with the panel closed.
    func toggleMuteAll() {
        if muteAll != nil {
            endMuteAll()
        } else {
            endSolo(restoring: true)
            let session = MuteAllSession(
                mutesBefore: Dictionary(entries.map { ($0.id, $0.isMuted) }, uniquingKeysWith: { first, _ in first })
            )
            muteAll = session
            log.notice("Muted all apps")
            setMutes(session.mutes)
        }
        hud.show(
            VolumeHUDView(
                name: String(localized: "All apps"),
                icon: NSApp.applicationIconImage ?? NSImage(),
                volume: 0,
                isMuted: muteAll != nil,
                scale: volumeScale,
                status: muteAll != nil ? String(localized: "Muted") : String(localized: "Back as they were"),
                showsLevel: false
            )
        )
    }

    /// Saves the mix as it is now: every app in the mixer with its volume, mute and output. A profile
    /// with the same name is replaced, so saving "Gaming" again updates it. Returns the profile's id.
    @discardableResult
    func saveProfile(named name: String, mutesOtherApps: Bool, trigger: ProfileTrigger? = nil) -> UUID? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let existing = profiles.first { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }
        let mix = currentMix()
        var outputs: [String: ProfileOutput] = [:]
        for key in mix.keys {
            let settings = store.settings(for: key)
            if let uid = settings.outputDeviceUID {
                outputs[key] = ProfileOutput(uid: uid, name: settings.outputDeviceName ?? uid)
            }
        }
        let profile = Profile(
            id: existing?.id ?? UUID(),
            name: trimmed,
            apps: mix,
            mutesOtherApps: mutesOtherApps,
            outputs: outputs,
            trigger: trigger
        )
        store.saveProfile(profile)
        log.notice("Saved profile \(trimmed, privacy: .public)")
        builtInExtension?.hostDidUse(.profiles)
        profilesChanged()
        builtInExtension?.profileDidSave(id: profile.id)
        return profile.id
    }

    func applyProfile(_ profile: Profile) {
        endSolo(restoring: false)
        muteAll = nil
        // Outputs first: a volume belongs to the device the app plays on.
        for (key, output) in profile.outputChanges() {
            store.setOutputDevice(uid: output?.uid, name: output?.name, for: key)
        }
        for (key, setting) in profile.changes(from: currentMix()) {
            store.setVolume(setting, for: key, on: outputDeviceUID(for: key))
            routes.clearFailures(for: key)
        }
        capture.retry()
        let name = profile.name
        log.notice("Switched to profile \(name, privacy: .public)")
        builtInExtension?.hostDidUse(.profiles)
        syncRoutes()
        builtInExtension?.profileDidApply(id: profile.id)
    }

    func deleteProfile(_ profile: Profile) {
        store.deleteProfile(id: profile.id)
        profilesChanged()
        builtInExtension?.profileDidDelete(id: profile.id)
    }

    /// What a profile can switch on for: each connected device, and each app open now.
    var profileTriggerChoices: [ProfileTrigger] {
        let devices = output.devices.map { ProfileTrigger.deviceConnects(uid: $0.uid, name: $0.name) }
        let ownID = Bundle.main.bundleIdentifier
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != ownID }
            .compactMap { app -> ProfileTrigger? in
                guard let bundleID = app.bundleIdentifier else { return nil }
                return .appOpens(bundleID: bundleID, name: app.localizedName ?? bundleID)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return devices + apps
    }

    /// Switches to the profile set to come on for `event`, if there is one.
    private func applyProfile(triggeredBy event: ProfileTrigger.Event) {
        guard isProfilesEnabled, !hasShutDown, let profile = Profile.triggered(by: event, in: profiles) else { return }
        let name = profile.name
        log.notice(
            "Profile \(name, privacy: .public) comes on by itself: \(String(describing: event), privacy: .public)"
        )
        applyProfile(profile)
    }

    /// Sends the app to `device`, or back to the system output with nil.
    func setOutputDevice(_ device: OutputDevice?, for key: String) {
        guard !isIgnored(key) else { return }
        store.setOutputDevice(uid: device?.uid, name: device?.name, for: key)
        routes.clearFailures(for: key)
        syncRoutes()
    }

    /// Turns automatic switching to the first connected device of the user's order on or off.
    func setOutputSwitching(_ isEnabled: Bool) {
        outputPriority.isEnabled = isEnabled
        if isEnabled {
            rememberOutputVolume()
        }
        store.setOutputPriority(outputPriority)
        applyOutputPriority()
    }

    /// Moves a device up (negative) or down (positive) the user's order.
    func moveOutputDevice(_ uid: String, by offset: Int) {
        outputPriority.move(uid, by: offset)
        store.setOutputPriority(outputPriority)
        applyOutputPriority()
    }

    func forgetOutputDevice(_ uid: String) {
        outputPriority.forget(uid)
        store.setOutputPriority(outputPriority)
    }

    /// Starts the capture check, which makes macOS ask for the permission the first time.
    func requestCapturePermission() {
        guard !hasShutDown else { return }
        defersCaptureCheck = false
        capture.retry()
        capture.begin(on: output.deviceID)
    }

    /// The welcome window closed: routes no longer wait for it.
    func endCaptureDeferral() {
        guard defersCaptureCheck else { return }
        defersCaptureCheck = false
        syncRoutes()
    }

    func retryCaptureCheck() {
        capture.retry()
        syncRoutes()
    }

    /// Changes an app's volume or mute as the user does by hand.
    private func adjust(_ key: String, _ change: (inout AppVolume) -> Void) {
        let before = store.volume(for: key, on: outputDeviceUID(for: key))
        var setting = before
        change(&setting)
        guard setting != before else { return }
        // Muting or unmuting by hand takes over from a solo or Mute All, whose saved mutes no
        // longer apply.
        if setting.isMuted != before.isMuted {
            endSolo(restoring: false)
            muteAll = nil
        }
        apply(setting, to: key)
    }

    private func apply(_ setting: AppVolume, to key: String) {
        guard !isIgnored(key) else { return }
        store.setVolume(setting, for: key, on: outputDeviceUID(for: key))
        if let index = entries.firstIndex(where: { $0.id == key }) {
            entries[index].volume = setting.volume
            entries[index].isMuted = setting.isMuted
        }
        // After the row has the new volume, which the extension may read.
        if setting.isBoosted {
            builtInExtension?.hostDidUse(.boost)
        }
        // Touching a slider gives a failed route, or a failed capture check, another chance.
        routes.clearFailures(for: key)
        capture.retry()
        syncRoutes()
    }

    /// A volume key changes the target app, not the whole Mac, and shows the overlay. With no app
    /// the mixer could change (nothing playing, and this app or one with no bundle in front), the
    /// system keeps it.
    private func handleVolumeKey(_ key: VolumeKeyTap.Key, isPressed: Bool, isFine: Bool) -> Bool {
        // The release only has to be kept from the system, like its press.
        guard isPressed else { return tookVolumeKey }
        guard let appKey = targetApp() else {
            tookVolumeKey = false
            return false
        }
        tookVolumeKey = true
        adjust(appKey) { setting in
            switch key {
            case .up:
                // Like the system volume, raising it also unmutes.
                setting.volume = volumeScale.stepped(setting.volume, by: 1, fine: isFine)
                setting.isMuted = false
            case .down:
                setting.volume = volumeScale.stepped(setting.volume, by: -1, fine: isFine)
            case .mute:
                setting.isMuted.toggle()
            }
        }
        showVolumeOverlay(for: appKey)
        return true
    }

    /// A shortcut turns the target app up or down a step, and on while its keys are held. The app is
    /// picked once per press, so a held key keeps to it.
    private func holdTargetStep(_ direction: Int) {
        guard let key = targetApp() else { return }
        heldKey.press { [weak self] in
            guard let self else { return false }
            let before = store.volume(for: key, on: outputDeviceUID(for: key))
            stepVolume(of: key, by: direction)
            showVolumeOverlay(for: key)
            return store.volume(for: key, on: outputDeviceUID(for: key)).volume != before.volume
        }
    }

    private func toggleTargetMute() {
        guard let key = targetApp() else { return }
        changeMute(.toggle, for: key)
        showVolumeOverlay(for: key)
    }

    /// A link or a shortcut that names an ignored app leaves it alone.
    private func isIgnored(_ key: String) -> Bool {
        guard ignoredApps.contains(key) else { return false }
        log.notice("Left \(key, privacy: .public) alone: it is ignored")
        return true
    }

    /// Every app in the mixer with the volume and mute it has now.
    private func currentMix() -> [String: AppVolume] {
        Dictionary(
            entries.map { ($0.id, AppVolume(volume: $0.volume, isMuted: $0.isMuted)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// The first nine profiles answer to Control-Option-1 to 9. Without them unlocked the saved profiles
    /// stay untouched but hidden, with no shortcuts.
    private func profilesChanged() {
        hotKeys.unregisterAll()
        guard isProfilesEnabled else {
            profiles = []
            return
        }
        profiles = store.profiles
        var shortcuts = 0
        for (index, profile) in profiles.prefix(9).enumerated() {
            let isRegistered = hotKeys.registerControlOption(number: index + 1) { [weak self] in
                self?.applyProfile(profile)
            }
            shortcuts += isRegistered ? 1 : 0
        }
        if !profiles.isEmpty {
            log.notice("Profiles: \(self.profiles.count), with shortcuts: \(shortcuts)")
        }
    }

    private func applyExtensionAccess() {
        volumeScale = access(to: .boost) == .unlocked ? .boosted : .standard
        isProfilesEnabled = access(to: .profiles) == .unlocked
    }

    private func endMuteAll() {
        guard let session = muteAll else { return }
        muteAll = nil
        log.notice("Unmuted all apps")
        setMutes(session.mutesBefore)
    }

    private func endSolo(restoring: Bool) {
        guard let session = solo else { return }
        solo = nil
        if restoring {
            setMutes(session.mutesBefore)
        }
    }

    /// Sets several apps' mutes on the devices they play on now, then syncs once.
    private func setMutes(_ mutes: [String: Bool]) {
        for (key, isMuted) in mutes {
            let deviceUID = outputDeviceUID(for: key)
            var setting = store.volume(for: key, on: deviceUID)
            guard setting.isMuted != isMuted else { continue }
            setting.isMuted = isMuted
            store.setVolume(setting, for: key, on: deviceUID)
            routes.clearFailures(for: key)
        }
        syncRoutes()
    }

    private func clientsChanged() {
        let clients = monitor.clients
        identities = clients.mapValues { resolver.identity(for: $0) }
        resolver.forget(allBut: Set(clients.values.map(\.pid)))
        syncRoutes()
        builtInExtension?.hostAppsDidChange()
    }

    /// Apps recording from a microphone now, by key, listed in the mixer or not.
    var appsUsingMicrophone: Set<String> {
        Set(monitor.clients.values.filter(\.isUsingInput).compactMap { identities[$0.objectID]?.key })
    }

    private func syncRoutes() {
        // Windows close after the app said it quits, and nothing may build a route or a check then.
        guard !hasShutDown else { return }
        let apps = currentApps()
        if let solo, !apps.contains(where: { $0.key == solo.key }) {
            // The solo app quit; the others get their sound back.
            endSolo(restoring: true)
            return
        }
        // A device an app plays on for the first time gets its own copy of the app's last volume,
        // so a later change on another device leaves this one alone.
        for app in apps where !app.settings.isDefault {
            store.adoptVolume(for: app.key, on: app.outputDeviceUID)
        }
        if routesAudio, !defersCaptureCheck, apps.contains(where: \.needsRoute), capture.state != .allowed {
            capture.begin(on: output.deviceID)
        }
        let canRoute = routesAudio && capture.state == .allowed
        routes.sync(
            apps.map { app in
                RouteManager.Request(
                    key: app.key,
                    label: app.identity.name,
                    processObjectIDs: app.processObjectIDs,
                    outputDevice: app.outputDeviceID,
                    extraOutputDevices: app.extraOutputDeviceIDs,
                    gain: app.volume.gain,
                    isPlaying: app.isPlaying,
                    isWanted: canRoute && app.needsRoute
                )
            }
        )
        updateBackgroundWork()
        rebuildEntries(from: apps)
    }

    private func currentApps() -> [AppAudio] {
        var clientsByKey: [String: [AudioClient]] = [:]
        var identityByKey: [String: AppIdentity] = [:]
        let ignored = Set(ignoredApps)
        for client in monitor.clients.values {
            guard let identity = identities[client.objectID], !ignored.contains(identity.key) else { continue }
            clientsByKey[identity.key, default: []].append(client)
            identityByKey[identity.key] = identity
        }
        let connected = Set(output.devices.map(\.uid))
        return identityByKey.map { key, identity in
            let settings = store.settings(for: key)
            let deviceUID = settings.outputDeviceUID(systemOutputUID: output.deviceUID, connectedUIDs: connected)
            let device = output.device(withUID: deviceUID)
            var volume = settings.volume(on: deviceUID)
            volume.volume = volumeScale.clamped(volume.volume)
            let extraOutputs = extraOutputDevices(for: key, besides: deviceUID)
            return AppAudio(
                identity: identity,
                clients: clientsByKey[key, default: []],
                settings: settings,
                volume: volume,
                chosenDevice: settings.outputDeviceUID.flatMap(output.device(withUID:)),
                outputDeviceID: device?.id ?? output.deviceID,
                outputDeviceUID: deviceUID,
                outputSymbol: device?.symbolName ?? output.symbolName,
                extraOutputDeviceIDs: extraOutputs,
                needsRoute: settings.needsRoute(
                    systemOutputUID: output.deviceUID,
                    connectedUIDs: connected,
                    scale: volumeScale
                ) || !extraOutputs.isEmpty || builtInExtension?.processesAudio(ofApp: key) == true
            )
        }
    }

    /// The connected devices the extension also plays the app on, without the one it plays on anyway.
    private func extraOutputDevices(for key: String, besides deviceUID: String) -> [AudioObjectID] {
        guard let uids = builtInExtension?.additionalOutputs(forApp: key), !uids.isEmpty else { return [] }
        var seen: Set<String> = [deviceUID]
        return uids.compactMap { uid in
            guard seen.insert(uid).inserted else { return nil }
            return output.device(withUID: uid)?.id
        }
    }

    /// Where the app plays now: its picked device while connected, otherwise the system output.
    private func outputDeviceUID(for key: String) -> String {
        store.settings(for: key).outputDeviceUID(
            systemOutputUID: output.deviceUID,
            connectedUIDs: Set(output.devices.map(\.uid))
        )
    }

    private func rebuildEntries(from apps: [AppAudio]) {
        guard !isDemo else { return }
        // Once an app has a row it keeps it until it quits, so pausing it or dragging it back to
        // 100% never pulls the row away in the middle of an adjustment.
        let now = Date()
        for app in apps where app.isPlaying {
            lastPlayed[app.key] = now
        }
        let playing = Set(apps.filter(\.isPlaying).map(\.key)).subtracting([Bundle.main.bundleIdentifier ?? ""])
        playingSince = playingSince.filter { playing.contains($0.key) }
        for key in playing where playingSince[key] == nil {
            playingSince[key] = now
        }
        listedKeys.formIntersection(apps.map(\.key))
        let pinned = Set(store.pinnedApps)
        let shown = apps.filter {
            $0.isPlaying || $0.needsRoute || listedKeys.contains($0.key) || pinned.contains($0.key)
        }
        listedKeys.formUnion(shown.map(\.key))
        let running = shown.map { app in
            MixerEntry(
                id: app.key,
                name: app.identity.name,
                icon: app.identity.icon,
                volume: app.volume.volume,
                isMuted: app.volume.isMuted,
                isPlaying: app.isPlaying,
                outputDeviceUID: app.settings.outputDeviceUID,
                outputDeviceName: app.settings.outputDeviceName,
                outputSymbol: app.outputSymbol,
                isOutputConnected: app.settings.outputDeviceUID == nil || app.chosenDevice != nil,
                isSolo: app.key == solo?.key,
                isPinned: pinned.contains(app.key),
                isRouted: app.needsRoute
            )
        }
        let rows = running + pinnedRows(for: pinned.subtracting(apps.map(\.key)))
        let ordered = RowOrder.arrange(
            rows,
            lastPlayed: lastPlayed,
            keepingPlacesOf: isPanelVisible ? entries.map(\.id) : nil
        )
        if ordered != entries {
            entries = ordered
        }
        logRows(ordered)
    }

    /// Rows for pinned apps that are not running, from their saved settings, so they can be set
    /// before they start.
    private func pinnedRows(for keys: Set<String>) -> [MixerEntry] {
        let connected = Set(output.devices.map(\.uid))
        return keys.compactMap { key in
            guard let identity = resolver.identity(forBundleIdentifier: key) else { return nil }
            let settings = store.settings(for: key)
            let deviceUID = settings.outputDeviceUID(systemOutputUID: output.deviceUID, connectedUIDs: connected)
            var volume = settings.volume(on: deviceUID)
            volume.volume = volumeScale.clamped(volume.volume)
            return MixerEntry(
                id: key,
                name: identity.name,
                icon: identity.icon,
                volume: volume.volume,
                isMuted: volume.isMuted,
                isPlaying: false,
                outputDeviceUID: settings.outputDeviceUID,
                outputDeviceName: settings.outputDeviceName,
                outputSymbol: output.device(withUID: deviceUID)?.symbolName ?? output.symbolName,
                isOutputConnected: settings.outputDeviceUID.map(connected.contains) ?? true,
                isPinned: true,
                isRunning: false
            )
        }
    }

    private func logRows(_ rows: [MixerEntry]) {
        let summary = rows.map { $0.isPlaying ? "\($0.name) (playing)" : $0.name }
        guard summary != rowSummary else { return }
        rowSummary = summary
        let text = summary.isEmpty ? "none" : summary.joined(separator: ", ")
        log.notice("Rows: \(text, privacy: .public)")
    }

    private func outputDeviceChanged() {
        capture.outputDeviceChanged(to: output.deviceID)
        // Each device keeps its own volume, for devices that do not keep it themselves.
        if outputPriority.isEnabled, output.canSetVolume,
            let volume = outputPriority.volumes[output.deviceUID], abs(volume - output.volume) > 0.005
        {
            output.setVolume(volume)
        }
        // In the panel the switch is in plain sight; elsewhere the overlay says where sound went.
        if hasLoadedOutput, !isPanelVisible {
            showOutputOverlay()
        }
        // Routes still on the old device are replaced by the next sync.
        syncRoutes()
    }

    /// A device came or went: apps sent to it move there or fall back to the system output. Only
    /// routes whose device changed are rebuilt, each new one starting before the old one goes.
    private func outputDevicesChanged() {
        log.notice("Output devices changed: \(self.output.devices.count) connected")
        let seen = output.devices.map { OutputPriority.Device(uid: $0.uid, name: $0.name) }
        if outputPriority.learn(seen) {
            store.setOutputPriority(outputPriority)
        }
        applyOutputPriority()
        syncRoutes()
        // The first list is what was there at launch: nothing connected then.
        let uids = Set(output.devices.map(\.uid))
        let connected = knownDeviceUIDs.map { uids.subtracting($0) } ?? []
        knownDeviceUIDs = uids
        for uid in connected.sorted() {
            applyProfile(triggeredBy: .deviceConnected(uid: uid))
        }
    }

    /// Makes the first connected device of the user's order the default output, when it is not.
    /// Only a device coming or going, or a change to the order, switches: a device the user picks
    /// by hand stays until then.
    private func applyOutputPriority() {
        // The device list loads before the current output, and snapshots never change the output.
        guard hasLoadedOutput, routesAudio,
            let uid = outputPriority.preferredDevice(among: Set(output.devices.map(\.uid))),
            uid != output.deviceUID,
            let device = output.device(withUID: uid)
        else { return }
        log.notice("Output priority: switching to \(device.name, privacy: .public)")
        output.select(device)
    }

    private func outputLevelsChanged() {
        if outputPriority.isEnabled {
            rememberOutputVolume()
        }
    }

    private func rememberOutputVolume() {
        guard !output.deviceUID.isEmpty, output.canSetVolume else { return }
        outputPriority.volumes[output.deviceUID] = output.volume
        store.setOutputPriority(outputPriority)
    }

    private func showOutputOverlay() {
        let icon = NSImage(systemSymbolName: output.symbolName, accessibilityDescription: nil) ?? NSImage()
        hud.show(
            VolumeHUDView(
                name: output.name,
                icon: icon,
                volume: output.volume,
                isMuted: output.isMuted,
                scale: .standard,
                status: output.canSetVolume ? nil : String(localized: "Fixed volume"),
                showsLevel: output.canSetVolume
            )
        )
    }

    private func systemDidWake() {
        Task { [weak self] in
            try? await Task.sleep(for: Timing.wakeRebuild)
            self?.routes.rebuildAll(reason: "woke from sleep")
        }
    }

    private func listenForServiceRestart() {
        restartListener = PropertyListener(.system, kAudioHardwarePropertyServiceRestarted) { [weak self] in
            self?.audioServiceRestarted()
        }
    }

    /// Puts a report of what the mixer sees and does on the clipboard, for a bug report.
    func copyDiagnostics() async {
        let report = await Diagnostics.report(mixer: diagnosticSummary())
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
    }

    private func diagnosticSummary() -> [String] {
        var lines = ["Capture check: \(capture.state)"]
        if let routingError {
            lines.append("Last error: \(routingError)")
        }
        lines.append("Output devices:")
        for device in output.devices {
            let marker = device.id == output.deviceID ? "*" : " "
            let inputs = device.id.streamCount(scope: kAudioObjectPropertyScopeInput)
            lines.append("  \(marker) \(device.name) [\(device.uid)], \(inputs) input streams")
        }
        let apps = currentApps()
        let quiet = apps.filter { !$0.isPlaying && !$0.needsRoute && $0.settings.isDefault }
        lines.append("Apps (\(quiet.count) more idle at 100% on the default output):")
        for app in apps where !quiet.contains(where: { $0.key == app.key }) {
            let level = app.volume.isMuted ? "muted" : "\(VolumeCurve.percent(app.volume.volume))%"
            let state = app.isPlaying ? "playing" : "idle"
            let route = app.needsRoute ? ", routed" : ""
            lines.append("  \(app.identity.name) [\(app.key)]: \(state), \(level) on \(app.outputDeviceUID)\(route)")
        }
        if !ignoredApps.isEmpty {
            lines.append("Ignored: \(ignoredApps.joined(separator: ", "))")
        }
        lines.append("Routes:")
        lines += routes.summary().map { "  \($0)" }
        return lines
    }

    /// Takes every route and check down before the app exits. A process that dies with routes
    /// running leaves coreaudiod tearing them down for up to a minute, and a mixer launched
    /// meanwhile hangs on its first route.
    func shutDown() {
        hasShutDown = true
        heartbeat?.cancel()
        heartbeat = nil
        capture.shutDown()
        routes.shutDown()
        log.notice("Shut down")
    }

    /// coreaudiod restarted: every tap, device and listener the mixer had is gone, and their IDs may
    /// already belong to something else, so nothing old is touched.
    private func audioServiceRestarted() {
        log.notice("Audio service restarted, starting over")
        routes.abandonAll()
        capture.abandon()
        listenForServiceRestart()
        output.start()
        monitor.restart()
    }

    private func updateBackgroundWork() {
        let isBusy = !routes.isEmpty || capture.isRunning
        if isBusy, napBlocker == nil {
            // App Nap would delay the "started playing" notice and leave a routed app muted for longer.
            napBlocker = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Routing app audio"
            )
        } else if !isBusy, let blocker = napBlocker {
            ProcessInfo.processInfo.endActivity(blocker)
            napBlocker = nil
        }

        let needsHeartbeat = !routes.isEmpty || isPanelVisible
        if needsHeartbeat, heartbeat == nil {
            heartbeat = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Timing.heartbeat)
                    guard !Task.isCancelled, let self else { return }
                    beat()
                }
            }
        } else if !needsHeartbeat {
            heartbeat?.cancel()
            heartbeat = nil
        }

        // Meters only matter while someone looks at them, and only routes have levels to show.
        let needsMeters = isPanelVisible && !routes.isEmpty
        if needsMeters, meterLoop == nil {
            meterLoop = Task { [weak self] in
                while !Task.isCancelled {
                    let isCalm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    try? await Task.sleep(for: isCalm ? Timing.calmMeterUpdate : Timing.meterUpdate)
                    guard !Task.isCancelled, let self else { return }
                    meters.update(with: routes.sampleLevels(), isSmoothed: !isCalm)
                }
            }
        } else if !needsMeters {
            meterLoop?.cancel()
            meterLoop = nil
            meters.clear()
        }
    }

    private func beat() {
        monitor.refreshPlaying()
        // While the panel is open the meters read the routes; otherwise this only logs first audio.
        if meterLoop == nil {
            _ = routes.sampleLevels()
        }
    }
}
