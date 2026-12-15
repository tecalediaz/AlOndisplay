import AppKit
import SwiftUI

/// Borderless and non-activating, like a menu: it takes the keyboard without
/// bringing AlOndisplay to the front, so the app you were in keeps its focus.
final class KeyPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc.
    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// The panel's content plus what the window needs from it: its size, and an
/// edge where the system material gives none.
struct PanelRoot: View {
    @ObservedObject var model: AppModel
    let drawsEdge: Bool
    let onSize: (CGSize) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        PanelView(model: model)
            .overlay {
                if drawsEdge {
                    RoundedRectangle(cornerRadius: PanelController.cornerRadius, style: .continuous)
                        .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 1)
                }
            }
            .onGeometryChange(for: CGSize.self, of: { $0.size }, action: onSize)
            // While the window catches up with a new size, the content stays
            // pinned to the top instead of being centered and cut off. The
            // zero minimums let the frame be shorter than the content.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
    }
}

/// Shows the panel under the menu-bar icon, keeps its top edge in place when
/// its content grows or shrinks, and closes it on Esc or a click elsewhere.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    static let width: CGFloat = 320
    static var cornerRadius: CGFloat {
        if #available(macOS 26, *) { return 16 }
        return 12
    }
    private static let gap: CGFloat = 5

    private let panel: KeyPanel
    private var hosting: NSHostingView<PanelRoot>!
    private var outsideClicks: Any?
    /// The top edge, in screen coordinates, while the panel is shown.
    private var top: CGFloat = 0
    private var lastSize = CGSize.zero
    /// When the panel last closed. The click on the icon that closed it must
    /// not open it again.
    private(set) var lastClosed = Date.distantPast
    var onClose: (() -> Void)?
    /// Clicks elsewhere that should leave the panel open.
    var ignoresClick: (NSEvent) -> Bool = { _ in false }

    var isShown: Bool { panel.isVisible }

    init(model: AppModel) {
        panel = KeyPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 400),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        super.init()

        panel.title = "AlOndisplay"
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }

        var glass = false
        if #available(macOS 26, *) { glass = true }
        let root = PanelRoot(model: model, drawsEdge: !glass) { [weak self] size in
            self?.fit(size)
        }
        let hosting = NSHostingView(rootView: root)
        // The window follows the content's own size (fit), not constraints.
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        self.hosting = hosting
        panel.contentView = Self.background(around: hosting, glass: glass)
    }

    func show(below button: NSStatusBarButton) {
        guard let buttonWindow = button.window else { return }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let size = measuredSize()
        top = anchor.minY - Self.gap
        // Left edge under the icon, like a menu, kept on screen.
        var x = anchor.minX
        if let visible = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame {
            x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        }
        panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        watchOutsideClicks()
    }

    func close() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        lastClosed = Date()
        if let outsideClicks {
            NSEvent.removeMonitor(outsideClicks)
            self.outsideClicks = nil
        }
        onClose?()
    }

    // MARK: Size

    private func measuredSize() -> CGSize {
        if lastSize.height > 0 { return lastSize }
        let fitting = hosting.fittingSize
        return CGSize(width: Self.width, height: fitting.height > 0 ? fitting.height : 400)
    }

    private func fit(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let size = CGSize(width: ceil(size.width), height: ceil(size.height))
        lastSize = size
        guard panel.isVisible else { return }
        var frame = panel.frame
        guard abs(frame.height - size.height) > 0.5 || abs(frame.width - size.width) > 0.5 else { return }
        frame.size = size
        frame.origin.y = top - size.height
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(frame, display: true)
            panel.invalidateShadow()
            return
        }
        // Grows and shrinks from the bottom edge, like a menu opening.
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.panel.invalidateShadow() }
        })
    }

    // MARK: Clicks elsewhere

    /// The panel stays open until you close it: a click anywhere outside it,
    /// a click on the icon, or Esc. Its buttons never close it. Clicks on
    /// AlOndisplay's own icon are not global and go to its button instead.
    private func watchOutsideClicks() {
        guard outsideClicks == nil else { return }
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, !self.ignoresClick(event) else { return }
                self.close()
            }
        }
    }

    // MARK: Material

    /// Liquid Glass on macOS 26 and later, the popover material before it.
    private static func background(around content: NSView, glass: Bool) -> NSView {
        if #available(macOS 26, *), glass {
            let view = NSGlassEffectView()
            view.style = .regular
            view.cornerRadius = cornerRadius
            view.contentView = content
            return view
        }
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.maskImage = roundedMask(radius: cornerRadius)
        content.frame = view.bounds
        view.addSubview(content)
        return view
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
