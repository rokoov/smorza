/// A device sound can go to.
public struct HostOutputDevice: Identifiable, Equatable, Sendable {
    /// Stays the same across launches and reconnects.
    public let uid: String
    public let name: String
    /// The SF Symbol that stands for it.
    public let symbolName: String

    public var id: String { uid }

    public init(uid: String, name: String, symbolName: String) {
        self.uid = uid
        self.name = name
        self.symbolName = symbolName
    }
}
