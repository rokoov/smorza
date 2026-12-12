import Foundation

/// A saved mix to switch to in one go: each listed app's volume, mute and output, and whether apps
/// the profile leaves out are muted (a "Meeting" that silences everything but Zoom). It can switch
/// on by itself when a device connects or an app opens.
public struct Profile: Codable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var apps: [String: AppVolume]
    public var mutesOtherApps: Bool
    /// The device each listed app plays on; a listed app missing here follows the system output.
    /// Nil in a profile saved before profiles kept outputs, which leaves outputs alone.
    public var outputs: [String: ProfileOutput]?
    /// When Smorza switches to the profile by itself, if ever.
    public var trigger: ProfileTrigger?

    public init(
        id: UUID = UUID(),
        name: String,
        apps: [String: AppVolume],
        mutesOtherApps: Bool = false,
        outputs: [String: ProfileOutput]? = nil,
        trigger: ProfileTrigger? = nil
    ) {
        self.id = id
        self.name = name
        self.apps = apps
        self.mutesOtherApps = mutesOtherApps
        self.outputs = outputs
        self.trigger = trigger
    }

    /// Profiles from before outputs and triggers still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        apps = try container.decode([String: AppVolume].self, forKey: .apps)
        mutesOtherApps = try container.decodeIfPresent(Bool.self, forKey: .mutesOtherApps) ?? false
        outputs = try container.decodeIfPresent([String: ProfileOutput].self, forKey: .outputs)
        trigger = try container.decodeIfPresent(ProfileTrigger.self, forKey: .trigger)
    }

    /// The settings each app gets when switching to this profile, given the mixer's apps now.
    /// Listed apps take the profile's values even while they are not running; apps left out are
    /// muted with `mutesOtherApps` and left alone without it.
    public func changes(from current: [String: AppVolume]) -> [String: AppVolume] {
        var changes = apps
        guard mutesOtherApps else { return changes }
        for (key, setting) in current where apps[key] == nil {
            var muted = setting
            muted.isMuted = true
            changes[key] = muted
        }
        return changes
    }

    /// The device each listed app goes to when switching to this profile, nil for the system output, or
    /// nothing for a profile that leaves outputs alone.
    public func outputChanges() -> [String: ProfileOutput?] {
        guard let outputs else { return [:] }
        return Dictionary(uniqueKeysWithValues: apps.keys.map { ($0, outputs[$0]) })
    }

    /// The first profile that switches on by itself for this event.
    public static func triggered(by event: ProfileTrigger.Event, in profiles: [Profile]) -> Profile? {
        profiles.first { $0.trigger?.matches(event) == true }
    }
}

/// A device a profile sends an app to, with its name for while it is not connected.
public struct ProfileOutput: Codable, Equatable, Sendable {
    public var uid: String
    public var name: String

    public init(uid: String, name: String) {
        self.uid = uid
        self.name = name
    }
}

/// What makes a profile switch on by itself.
public enum ProfileTrigger: Codable, Equatable, Hashable, Sendable {
    /// An output device, by UID, connects.
    case deviceConnects(uid: String, name: String)
    /// An app, by bundle identifier, opens.
    case appOpens(bundleID: String, name: String)

    /// Something that happened, to match triggers against.
    public enum Event: Equatable, Sendable {
        case deviceConnected(uid: String)
        case appOpened(bundleID: String)
    }

    public func matches(_ event: Event) -> Bool {
        switch (self, event) {
        case (.deviceConnects(let uid, _), .deviceConnected(let connected)): uid == connected
        case (.appOpens(let bundleID, _), .appOpened(let opened)): bundleID == opened
        default: false
        }
    }

    /// The device's or app's name, for the menus.
    public var name: String {
        switch self {
        case .deviceConnects(_, let name), .appOpens(_, let name): name
        }
    }
}
