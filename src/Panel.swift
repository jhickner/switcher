import Cocoa
import SwiftUI

final class SwitcherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var onWheel: ((CGFloat, CGFloat, Bool) -> Void)?

    override func sendEvent(_ e: NSEvent) {
        if e.type == .scrollWheel { onWheel?(e.scrollingDeltaX, e.scrollingDeltaY, e.hasPreciseScrollingDeltas) } else { super.sendEvent(e) }
    }
}

final class PanelHost {
    let panel: SwitcherPanel
    let fx: NSVisualEffectView
    let fanFx: NSVisualEffectView
    let c: Controller

    private static func glass<V: View>(_ v: V) -> NSVisualEffectView {
        let fx = NSVisualEffectView()
        fx.material = .popover
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 14
        fx.layer?.cornerCurve = .continuous
        fx.layer?.masksToBounds = true
        let host = NSHostingView(rootView: v)
        host.sizingOptions = []
        host.frame = fx.bounds
        host.autoresizingMask = [.width, .height]
        fx.addSubview(host)
        return fx
    }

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
        fx = PanelHost.glass(PanelView(c: c))
        fanFx = PanelHost.glass(FanView(c: c))
        fanFx.isHidden = true
        let root = NSView()
        root.addSubview(fx)
        root.addSubview(fanFx)
        panel.contentView = root
        panel.onWheel = { [weak c] dx, dy, precise in c?.wheel(dx, dy, precise: precise) }
        c.onShow = { [weak self] in self?.show() }
        c.onHide = { [weak self] in self?.panel.orderOut(nil) }
        c.onLayout = { [weak self] in self?.layout() }
        c.onAppearance = { [weak self] in self?.restyle() }
    }

    func restyle() {
        fx.appearance = NSAppearance(named: c.dark ? .darkAqua : .aqua)
        fanFx.appearance = fx.appearance
        if panel.isVisible { panel.invalidateShadow() }
    }

    func show() {
        restyle()
        arrange()
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.invalidateShadow()
    }

    func layout() {
        guard panel.isVisible else { return }
        arrange()
        panel.invalidateShadow()
    }

    private func arrange() {
        let h = c.height
        let fan = c.fan.map { CGSize(width: $0.width, height: $0.height) }
        let size = CGSize(width: panelWidth + (fan.map { $0.width + fanGap } ?? 0), height: max(h, fan?.height ?? 0))
        fx.frame = NSRect(x: 0, y: size.height - h, width: panelWidth, height: h)
        fanFx.isHidden = fan == nil
        if let fan { fanFx.frame = NSRect(x: panelWidth + fanGap, y: size.height - fan.height, width: fan.width, height: fan.height) }
        panel.setFrame(NSRect(x: c.origin.x, y: c.origin.y - size.height, width: size.width, height: size.height), display: true)
    }

    func snapshot(_ path: String, backdrop: Bool) -> String {
        MainActor.assumeIsolated {
            let pad: CGFloat = backdrop ? 40 : 0
            let view = HStack(alignment: .top, spacing: fanGap) { PanelView(c: c); FanView(c: c) }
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
