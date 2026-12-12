/// How Smorza shows a feature an extension unlocks.
public enum FeatureAccess: Sendable {
    /// Not offered: Smorza behaves as without the feature.
    case hidden
    /// Offered, but the user has to unlock it first.
    case locked
    case unlocked
}
