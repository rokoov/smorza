/// An item an extension adds to an app row's context menu: a command, a setting with a checkmark, or a submenu of
/// either.
public struct AppMenuItem: Identifiable {
    public let id: String
    /// Already localized.
    public let title: String
    public let systemImage: String?
    /// Shows a checkmark: the item is a setting that is on.
    public let isChecked: Bool
    /// The items of a submenu. Their own children are not shown.
    public let children: [AppMenuItem]
    public let action: @MainActor () -> Void

    public init(
        id: String,
        title: String,
        systemImage: String? = nil,
        isChecked: Bool = false,
        action: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.isChecked = isChecked
        children = []
        self.action = action
    }

    /// A submenu.
    public init(id: String, title: String, systemImage: String? = nil, children: [AppMenuItem]) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        isChecked = false
        self.children = children
        action = {}
    }
}
