import SwiftUI

/// A row an extension adds to a section of the settings window.
public struct SettingsRow: Identifiable {
    public let id: String
    public let content: AnyView

    public init(id: String, content: AnyView) {
        self.id = id
        self.content = content
    }
}
