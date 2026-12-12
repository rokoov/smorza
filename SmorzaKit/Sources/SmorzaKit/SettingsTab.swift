import SwiftUI

/// A tab an extension adds to the settings window.
public struct SettingsTab: Identifiable {
    public let id: String
    /// Already localized.
    public let title: String
    public let systemImage: String
    public let content: AnyView

    public init(id: String, title: String, systemImage: String, content: AnyView) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.content = content
    }
}
