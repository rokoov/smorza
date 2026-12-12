import AppKit

/// An app in the mixer, as its row shows it.
public struct HostApp: Identifiable {
    /// The app's key: its bundle identifier, or a stand-in for a process without one.
    public let id: String
    public let name: String
    public let icon: NSImage
    /// 0 to 1, or up to 2 with boost.
    public let volume: Double
    public let isMuted: Bool
    public let isPlaying: Bool
    public let isRunning: Bool
    /// The device the user picked for the app, by UID, or nil while it follows the system output.
    public let outputDeviceUID: String?

    public init(
        id: String,
        name: String,
        icon: NSImage,
        volume: Double,
        isMuted: Bool,
        isPlaying: Bool,
        isRunning: Bool,
        outputDeviceUID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.volume = volume
        self.isMuted = isMuted
        self.isPlaying = isPlaying
        self.isRunning = isRunning
        self.outputDeviceUID = outputDeviceUID
    }
}
