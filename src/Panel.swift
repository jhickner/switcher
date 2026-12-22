import Cocoa
import SwiftUI

final class SwitcherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var onWheel: ((CGFloat, Bool) -> Void)?

    override func sendEvent(_ e: NSEvent) {
        if e.type == .scrollWheel { onWheel?(e.scrollingDeltaY, e.hasPreciseScrollingDeltas) } else { super.sendEvent(e) }
    }
}

final class PanelHost {
    let panel: SwitcherPanel
    let fx = NSVisualEffectView()
    let host: NSHostingView<PanelView>
    let c: Controller
    private var top: CGFloat = 0

    init(c: Controller) {
        self.c = c
        panel = SwitcherPanel(contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: 200),
                              styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        fx.material = .popover
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 14
        fx.layer?.cornerCurve = .continuous
        fx.layer?.masksToBounds = true
        host = NSHostingView(rootView: PanelView(c: c))
        host.frame = fx.bounds
        host.autoresizingMask = [.width, .height]
        fx.addSubview(host)
        panel.contentView = fx
        panel.onWheel = { [weak c] dy, precise in c?.wheel(dy, precise: precise) }
        c.onShow = { [weak self] in self?.show() }
        c.onHide = { [weak self] in self?.panel.orderOut(nil) }
        c.onLayout = { [weak self] in self?.layout() }
        c.onAppearance = { [weak self] in self?.restyle() }
    }

    func restyle() {
        fx.appearance = NSAppearance(named: c.dark ? .darkAqua : .aqua)
        if panel.isVisible { panel.invalidateShadow() }
    }

    func show() {
        restyle()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let v = screen.visibleFrame
        let h = c.height
        top = min(v.maxY - 8, v.midY + h / 2 + v.height * 0.06).rounded()
        panel.setFrame(NSRect(x: (v.midX - panelWidth / 2).rounded(), y: top - h, width: panelWidth, height: h), display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.invalidateShadow()
    }

    func layout() {
        guard panel.isVisible else { return }
        let h = c.height
        panel.setFrame(NSRect(x: panel.frame.minX, y: top - h, width: panelWidth, height: h), display: true)
        panel.invalidateShadow()
    }

    func snapshot(_ path: String, backdrop: Bool) -> String {
        MainActor.assumeIsolated {
            let pad: CGFloat = backdrop ? 40 : 0
            let view = PanelView(c: c)
                .padding(pad)
                .background(backdrop ? AnyView(LinearGradient(colors: c.dark
                    ? [Color(white: 0.16), Color(white: 0.26)]
                    : [Color(red: 0.86, green: 0.88, blue: 0.92), Color(red: 0.70, green: 0.72, blue: 0.76)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyView(Color.clear))
            let r = ImageRenderer(content: view)
            r.scale = 2
            guard let cg = r.cgImage else { return "error: render failed" }
            let rep = NSBitmapImageRep(cgImage: cg)
            guard let data = rep.representation(using: .png, properties: [:]) else { return "error: png" }
            do { try data.write(to: URL(fileURLWithPath: path)) } catch { return "error: \(error)" }
            return path
        }
    }
}
