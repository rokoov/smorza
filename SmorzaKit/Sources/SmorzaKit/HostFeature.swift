/// Features Smorza implements itself that an extension unlocks.
public enum HostFeature: String, CaseIterable, Sendable {
    /// Volumes above 100%, kept clean by the limiter.
    case boost
    /// Saved mixes and their shortcuts.
    case profiles
}
