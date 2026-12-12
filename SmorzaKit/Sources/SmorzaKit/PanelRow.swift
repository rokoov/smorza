import SwiftUI

/// A row an extension adds to the panel.
public struct PanelRow: Identifiable {
    public enum Placement: Sendable {
        /// Above the apps.
        case aboveApps
        /// Below the apps, above the output devices.
        case belowApps
    }

    public let id: String
    public let placement: Placement
    public let content: AnyView

    public init(id: String, placement: Placement, content: AnyView) {
        self.id = id
        self.placement = placement
        self.content = content
    }
}
