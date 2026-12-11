import AppKit
import SwiftUI

/// The menu bar icon and the panel it opens. The panel is AppKit's own rather than a SwiftUI
/// MenuBarExtra, which code cannot open: here the icon, a shortcut and smorza://open all can, also
/// over a full-screen app.
@MainActor
final class MixerPanelController: NSObject, NSWindowDelegate {
    /// Space between the menu bar and the panel, and between the panel and the screen's edges.
    private static let margin: CGFloat = 6
    private static let cornerRadius: CGFloat = 16

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let panel: PanelWindow
    private let host: PanelHostingView
    private var clickMonitor: Any?
    /// The tallest the panel may be on the screen it opened on: down to just above the Dock or the
    /// screen's bottom edge. Taller content scrolls inside it.
    private var heightLimit = CGFloat.greatestFiniteMagnitude
    /// Told when the panel opens, before it shows, and after it closes.
    var onVisibilityChange: ((Bool) -> Void)?

    var isShown: Bool { panel.isVisible }

    init(content: some View) {
        host = PanelHostingView(rootView: AnyView(content))
        panel = PanelWindow(
            contentRect: NSRect(origin: .zero, size: host.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        super.init()
        panel.contentView = Self.background(holding: host)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        host.onSizeChange = { [weak self] in self?.fitToContent() }
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(iconClicked)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        setIcon(MenuBarIcon.image(isAllMuted: false, outputLevel: nil))
    }

    func setIcon(_ image: NSImage) {
        statusItem.button?.image = image
    }

    func toggle() {
        isShown ? close() : show()
    }

    func show() {
        guard !isShown else { return }
        // Rows settle before the panel shows, and then hold still until it closes.
        onVisibilityChange?(true)
        position()
        panel.makeKeyAndOrderFront(nil)
        statusItem.button?.highlight(true)
        // A click anywhere else, in any app, closes the panel as it does a menu.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.clickedElsewhere() }
        }
    }

    func close() {
        guard isShown else { return }
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
        }
        clickMonitor = nil
        onVisibilityChange?(false)
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    private func clickedElsewhere() {
        // The menu bar shows the icon for this app, so its click arrives here too, ahead of the
        // icon's own action, which closes the panel by itself.
        if let iconFrame = statusItem.button?.window?.frame, iconFrame.contains(NSEvent.mouseLocation) {
            return
        }
        close()
    }

    @objc private func iconClicked() {
        toggle()
    }

    /// Under the icon on the screen the pointer is on, or at the top right of that screen when the
    /// icon is elsewhere or its menu bar is hidden, as over a full-screen app.
    private func position() {
        var size = host.fittingSize
        let iconWindow = statusItem.button?.window
        let pointer = NSEvent.mouseLocation
        guard
            let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) })
                ?? iconWindow?.screen ?? NSScreen.main
        else { return }
        let visible = screen.visibleFrame
        var top = visible.maxY - Self.margin
        var left = visible.maxX - size.width - Self.margin
        if let iconFrame = iconWindow?.frame, iconWindow?.isVisible == true,
            screen.frame.minX...screen.frame.maxX ~= iconFrame.midX
        {
            top = min(iconFrame.minY - Self.margin, top)
            left = iconFrame.midX - size.width / 2
        }
        left = min(max(left, visible.minX + Self.margin), visible.maxX - size.width - Self.margin)
        heightLimit = top - visible.minY - Self.margin
        size.height = min(size.height, heightLimit)
        panel.setFrame(NSRect(x: left, y: top - size.height, width: size.width, height: size.height), display: true)
    }

    /// Rows come and go while the panel is open; it grows or shrinks downwards from the menu bar, up
    /// to the height of the screen.
    private func fitToContent() {
        DispatchQueue.main.async { [weak self] in
            guard let self, isShown else { return }
            var size = host.fittingSize
            size.height = min(size.height, heightLimit)
            let frame = panel.frame
            guard size != frame.size else { return }
            panel.setFrame(
                NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height),
                display: true
            )
            // The shadow takes its shape from the window's rounded corners, which just moved.
            panel.invalidateShadow()
        }
    }

    /// Liquid Glass on macOS 26 and later, the panel material before.
    private static func background(holding content: NSView) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            // The glass also draws faintly into the square corners outside its radius, and the window
            // shadow, which follows what the window draws, came out square with a dark outline at
            // each corner (#29). A clip with the glass's own shape leaves those corners empty; the
            // glass rounds its corners with circular arcs, a layer's default corner curve.
            let clip = NSView()
            clip.wantsLayer = true
            clip.layer?.cornerRadius = cornerRadius
            clip.layer?.masksToBounds = true
            fill(clip, with: glass)
            return clip
        }
        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        // A layer corner radius does not clip what a behind-window material blurs, so the square
        // corners showed through over light windows (#29). A mask image clips the blur itself.
        material.maskImage = roundedMask(radius: cornerRadius)
        fill(material, with: content)
        return material
    }

    private static func fill(_ container: NSView, with view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    /// A rounded rectangle that stretches to any size and keeps its corners.
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// A panel that takes keyboard focus without making the app active, like a menu, and closes on
/// Escape.
private final class PanelWindow: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// Tells the controller when the panel's content wants another size.
private final class PanelHostingView: NSHostingView<AnyView> {
    var onSizeChange: (() -> Void)?

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        onSizeChange?()
    }
}
