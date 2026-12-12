/// An item an extension adds to an app row's context menu.
public struct AppMenuItem: Identifiable {
    public let id: String
    /// Already localized.
    public let title: String
    public let systemImage: String?
    public let action: @MainActor () -> Void

    public init(id: String, title: String, systemImage: String? = nil, action: @escaping @MainActor () -> Void) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }
}
