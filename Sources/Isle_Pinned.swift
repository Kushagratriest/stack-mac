import Cocoa
import SwiftUI

// MARK: - Tear-off & pinning (06): pull a card off the notch and it floats on the desktop as its own panel.
// Release before 64 pt down / 150 pt sideways and it springs back. Pinned cards drag anywhere; drop one near the
// notch (top within 74 pt, centre within 180 pt) and it docks back into the island, expanded.

final class IslePinPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class IslePinned {
    let act: IsleAct
    let panel: IslePinPanel
    var onDock: (IsleAct) -> Void = { _ in }
    private var upWatch: Any?
    private let margin: CGFloat

    init(act: IsleAct, card: CGRect, model: IsleModel, actions: IsleActions) {
        self.act = act
        let k = model.geo.k
        margin = 40 * k
        panel = IslePinPanel(contentRect: card.insetBy(dx: -margin, dy: -margin), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        var startOrigin = CGPoint.zero
        let host = NSHostingView(rootView: IslePinnedView(m: model, act: act, actions: actions, margin: margin, move: { _, _ in }))
        host.sizingOptions = []
        panel.contentView = host
        var startMouse = CGPoint.zero
        host.rootView = IslePinnedView(m: model, act: act, actions: actions, margin: margin, move: { [weak self] _, ended in
            guard let self else { return }
            // screen-space pointer deltas (the gesture's own coordinates move with the window)
            let p = NSEvent.mouseLocation
            if startOrigin == .zero { startOrigin = self.panel.frame.origin; startMouse = p }
            self.panel.setFrameOrigin(CGPoint(x: startOrigin.x + p.x - startMouse.x, y: startOrigin.y + p.y - startMouse.y))
            if ended { startOrigin = .zero; self.settle(model.geo) }
        })
        panel.orderFrontRegardless()

    }

    func resize(to card: CGSize) {
        var f = panel.frame
        let w = card.width + 2 * margin, h = card.height + 2 * margin
        f.origin.x += (f.width - w) / 2; f.origin.y += f.height - h
        f.size = CGSize(width: w, height: h)
        panel.setFrame(f, display: true, animate: false)
    }

    private func settle(_ g: IsleGeo) {
        let card = panel.frame.insetBy(dx: margin, dy: margin)
        let topGap = g.screen.maxY - card.maxY, off = abs(card.midX - g.notch.midX)
        if topGap < 74 * g.k && off < 180 * g.k { onDock(act); return }
        var f = panel.frame, vis = (NSScreen.screens.first { $0.frame.intersects(card) } ?? NSScreen.main)?.visibleFrame ?? g.screen
        vis = vis.insetBy(dx: -margin, dy: -margin)
        f.origin.x = min(max(f.origin.x, vis.minX), vis.maxX - f.width)
        f.origin.y = min(max(f.origin.y, vis.minY), vis.maxY - f.height)
        if f != panel.frame { panel.animator().setFrame(f, display: true) }
    }

    func close() {
        if let u = upWatch { NSEvent.removeMonitor(u) }
        panel.orderOut(nil)
    }
}

/// The pinned card: the same content as on the notch, plus a 34 × 4 grab handle and a deeper shadow.
struct IslePinnedView: View {
    @ObservedObject var m: IsleModel
    var act: IsleAct, actions: IsleActions, margin: CGFloat
    var move: (CGSize, Bool) -> Void
    @Namespace private var ns
    var body: some View {
        let v = IsleView.expanded(act), t = m.geo.measure(v), k = m.geo.k
        let shape = RoundedRectangle(cornerRadius: min(t.r, t.h / 2), style: .circular)
        ZStack(alignment: .top) {
            IsleContent(m: m, view: v, t: t, actions: actions, ns: ns)
            Capsule().fill(Color.white.opacity(0.26)).frame(width: 34 * k, height: 4 * k).padding(.top, 6 * k).allowsHitTesting(false)
        }
        .frame(width: t.w, height: t.h)
        .background(shape.fill(.black))
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { move($0.translation, false) }
            .onEnded { move($0.translation, true) })
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5))
        .overlay(IsleRim(s: IsleShapeNow(w: t.w, h: t.h, r: t.r, rt: t.r, y: 1, nw: 0)))
        .background(shape.fill(.black).shadow(color: .black.opacity(0.6), radius: 25 * k, y: 26 * k).padding(14 * k))
        .padding(margin)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }
}
