// Island Lab: a live prototype of Stack's new island, drawn at your MacBook's real notch.
// Keys: 1 compact timer · 2 Claude working · 3 three at once · 4 expanded · 5 alert · 6 music · 0 idle
//       D demo (plays all) · Esc or Q quits. Click the island to open/close it; hover to make it swell.
import SwiftUI
import AppKit

// MARK: geometry of your screen's notch
struct Notch {
    static let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main!
    static var width: CGFloat {
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea { return r.minX - l.maxX }
        return 180
    }
    static var height: CGFloat { max(screen.safeAreaInsets.top, 32) }
}

enum Mode: Equatable { case idle, timer, claude, three, expanded, alert, music }

final class Lab: ObservableObject {
    @Published var mode: Mode = .idle
    @Published var hover = false
    @Published var seconds = 24 * 60 + 13
    var demo: Task<Void, Never>?
    func set(_ m: Mode) {
        withAnimation(.spring(response: m == .idle ? 0.42 : 0.5, dampingFraction: m == .alert ? 0.68 : 0.8)) { mode = m }
        if m == .alert {                                   // an alert opens, then tucks back by itself
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_200_000_000)
                if self.mode == .alert { self.set(.claude) }
            }
        }
    }
    func runDemo() {
        demo?.cancel()
        demo = Task { @MainActor in
            for (m, wait) in [(Mode.idle, 0.8), (.timer, 1.6), (.expanded, 2.2), (.timer, 1.2), (.three, 2.0),
                              (.alert, 4.2), (.music, 2.4), (.three, 1.6), (.idle, 1.0)] {
                if Task.isCancelled { return }
                set(m)
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
            }
        }
    }
}

// MARK: the shape: one black body that is the notch, growing with springs; bubbles pull off like ink

/// Everything that moves is animatable, so SwiftUI's springs drive the drawing frame by frame.
struct InkBody: View, Animatable {
    var w: CGFloat, h: CGFloat, r: CGFloat, bubbles: CGFloat, swell: CGFloat
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
        get { .init(.init(w, h), .init(r, .init(bubbles, swell))) }
        set { w = newValue.first.first; h = newValue.first.second; r = newValue.second.first
              bubbles = newValue.second.second.first; swell = newValue.second.second.second }
    }
    var body: some View {
        Canvas { ctx, size in
            // the "ink" trick: draw blurred, then keep only what's dense enough -> shapes merge like liquid
            ctx.addFilter(.alphaThreshold(min: 0.5, color: .black))
            ctx.addFilter(.blur(radius: 5))
            ctx.drawLayer { c in
                let cx = size.width / 2
                let W = w + swell * 8, H = h + swell * 3
                let rect = CGRect(x: cx - W / 2, y: -40, width: W, height: H + 40)   // flush with the top of the screen
                c.fill(Path(roundedRect: rect, cornerRadius: min(r, H / 2)), with: .color(.black))
                // shoulders: the body flares into the menu bar like the notch itself
                let s: CGFloat = 7
                c.fill(Path(CGRect(x: cx - W / 2 - s, y: -2, width: W + s * 2, height: s)), with: .color(.black))
                // detached bubbles (minimal): they slide out from inside the body
                let d: CGFloat = 26
                for i in 0..<2 {
                    let t = min(max(bubbles - CGFloat(i), 0), 1)
                    guard t > 0 else { continue }
                    // slides out from inside the body to its own spot: 8 pt clear of the body, 7 pt apart
                    let x = cx + W / 2 - d / 2 + t * (d + 8 + CGFloat(i) * (d + 7))
                    c.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: (Notch.height - d) / 2, width: d, height: d)), with: .color(.black))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: content

struct Ring: View {
    var p: Double; var size: CGFloat
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.22), lineWidth: size * 0.15)
            Circle().trim(from: 0, to: p).stroke(.white, style: StrokeStyle(lineWidth: size * 0.15, lineCap: .round)).rotationEffect(.degrees(-90))
        }.frame(width: size, height: size)
    }
}

struct IslandView: View {
    @ObservedObject var lab: Lab
    let nw = Notch.width, nh = Notch.height

    var dims: (w: CGFloat, h: CGFloat, r: CGFloat, b: CGFloat) {
        switch lab.mode {
        case .idle: return (nw, nh, 10, 0)
        case .timer, .claude: return (nw + 112, nh, 13, 0)
        case .three: return (nw + 112, nh, 13, 2)
        case .expanded: return (420, nh + 112, 34, 0)
        case .alert: return (420, nh + 92, 32, 0)
        case .music: return (420, nh + 104, 34, 0)
        }
    }
    var time: String { String(format: "%d:%02d", lab.seconds / 60, lab.seconds % 60) }
    var compact: Bool { [.timer, .claude, .three].contains(lab.mode) }
    var big: Bool { [.expanded, .alert, .music].contains(lab.mode) }

    var body: some View {
        let d = dims
        ZStack(alignment: .top) {
            InkBody(w: d.w, h: d.h, r: d.r, bubbles: d.b, swell: lab.hover && compact ? 1 : 0)
            // compact: both halves hug the camera
            if compact {
                HStack(spacing: 0) {
                    Group {
                        if lab.mode == .claude { Image(systemName: "sparkle").font(.system(size: 13, weight: .bold)) }
                        else { Ring(p: 0.62, size: 15) }
                    }
                    .frame(width: 44, alignment: .trailing).padding(.trailing, 10)
                    Color.clear.frame(width: nw)
                    Group {
                        if lab.mode == .claude { Text("3m") } else { Text(time).contentTransition(.numericText(countsDown: true)) }
                    }
                    .font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
                    .frame(width: 44, alignment: .leading).padding(.leading, 10)
                }
                .foregroundStyle(.white)
                .frame(height: nh)
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.6)), removal: .opacity))
            }
            if lab.mode == .three {
                HStack(spacing: 7) {
                    Image(systemName: "sparkle").font(.system(size: 10, weight: .bold)).frame(width: 26, height: 26)
                    RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.75)).frame(width: 14, height: 14).frame(width: 26, height: 26)
                }
                .foregroundStyle(.white)
                .offset(x: (nw + 112) / 2 + 8 + 26 + 3.5)
                .frame(height: nh)
                .transition(.opacity.combined(with: .scale(scale: 0.3)))
            }
            if big {
                Group {
                    switch lab.mode {
                    case .expanded: expanded
                    case .alert: alert
                    default: music
                    }
                }
                .frame(width: 420 - 40)
                .padding(.top, nh + 4)
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.86, anchor: .top)).animation(.spring(response: 0.45, dampingFraction: 0.82).delay(0.08)),
                                        removal: .opacity.combined(with: .scale(scale: 0.8, anchor: .top)).animation(.easeIn(duration: 0.09))))
            }
        }
        .frame(width: 600, height: 220, alignment: .top)
        .contentShape(Rectangle().size(width: d.w, height: d.h).offset(x: (600 - d.w) / 2))
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { lab.hover = h } }
        .onTapGesture { lab.set(big ? (lab.mode == .music ? .three : .timer) : (lab.mode == .idle ? .timer : .expanded)) }
        .task { while true { try? await Task.sleep(nanoseconds: 1_000_000_000); withAnimation(.snappy) { lab.seconds = max(0, lab.seconds - 1) } } }
    }

    var expanded: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Ring(p: 0.62, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("2025 QUES PAPER").font(.system(size: 15, weight: .semibold))
                    Text("OOP · exam in 16h").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                Text(time).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
            }
            HStack { Spacer(); pill("Done"); pill("Pause", true) }
        }
        .foregroundStyle(.white)
    }
    var alert: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "sparkle").font(.system(size: 18, weight: .bold)).frame(width: 40, height: 40).background(Circle().fill(.white.opacity(0.12)))
            VStack(alignment: .leading, spacing: 2) {
                Text("Delete option on click needs you").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text("Allow it to run the build script?").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            pill("Open", true)
        }
        .foregroundStyle(.white)
    }
    var music: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10).fill(LinearGradient(colors: [.gray, .white.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Song title").font(.system(size: 15, weight: .semibold))
                    Text("Artist").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                HStack(spacing: 18) { Image(systemName: "backward.fill"); Image(systemName: "pause.fill").font(.system(size: 20)); Image(systemName: "forward.fill") }
            }
            Capsule().fill(.white.opacity(0.18)).frame(height: 4).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 150, height: 4) }
        }
        .foregroundStyle(.white)
    }
    func pill(_ t: String, _ primary: Bool = false) -> some View {
        Text(t).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 16).frame(height: 30)
            .foregroundStyle(primary ? .black : .white).background(Capsule().fill(primary ? .white : .white.opacity(0.14)))
    }
}

// MARK: window at the notch

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class App: NSObject, NSApplicationDelegate {
    let lab = Lab()
    var panel: Panel!
    func applicationDidFinishLaunching(_ n: Notification) {
        let s = Notch.screen.frame, w: CGFloat = 600, h: CGFloat = 220
        panel = Panel(contentRect: NSRect(x: s.midX - w / 2, y: s.maxY - h, width: w, height: h),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar + 1
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: IslandView(lab: lab))
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "1": self.lab.set(.timer); case "2": self.lab.set(.claude); case "3": self.lab.set(.three)
            case "4": self.lab.set(.expanded); case "5": self.lab.set(.alert); case "6": self.lab.set(.music)
            case "0": self.lab.set(.idle); case "d": self.lab.runDemo()
            case "q": NSApp.terminate(nil)
            default: if e.keyCode == 53 { NSApp.terminate(nil) } else { return e }
            }
            return nil
        }
        lab.runDemo()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let d = App()
    app.delegate = d
    app.setActivationPolicy(.accessory)
    app.run()
}
