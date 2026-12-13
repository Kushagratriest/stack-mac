import Cocoa
import SwiftUI

// MARK: - Isle cards: what each state shows (prototype IslandContent / ViewContent / compactParts / minimal /
// AlertContent / MusicPanel / TimerPanel / SessionPanel / VideoPanel / NotePanel / ReplyBox / CommandPanel).

struct IsleContent: View {
    @ObservedObject var m: IsleModel
    var view: IsleView
    var t: IsleTarget
    var actions: IsleActions
    var ns: Namespace.ID

    var body: some View {
        let k = t.y > 0 ? IsleGeo.cardScale(view, k: m.geo.k, kc: m.geo.kc) : m.geo.kc   // pills (and notes) use the menu-bar scale
        ZStack(alignment: .top) {
            if let spec = ambient { IsleAmbient(spec: spec, k: k).frame(width: t.w, height: t.h) }
            content(k)
        }
        .frame(width: t.w, height: t.h, alignment: .top)
        .font(.system(size: 12.5 * k, weight: .semibold))
        .tracking(-0.01 * 12.5 * k)
    }

    /// ambientFor(): every card borrows colour from what it shows; compact pills stay pure black.
    private var ambient: IsleAmbientSpec? {
        let now = Date()
        switch view {
        case .expanded(.music): return IsleAmbientSpec(mode: .wash, a: m.artTint, image: m.artBlur)
        case .expanded(.video):
            guard let v = IsleExtras.shared.video else { return nil }
            return IsleAmbientSpec(mode: .wash, a: v.tint, image: v.still.flatMap(IsleArt.cachedBlur))
        case .ringing:
            guard let r = IsleExtras.shared.ringing, let p = IsleProvider.all[r.provider] else { return nil }
            return IsleAmbientSpec(mode: .wash, a: p.color)
        case .expanded(.call):
            guard let c = IsleExtras.shared.call, let p = IsleProvider.all[c.provider] else { return nil }
            return IsleAmbientSpec(mode: .wash, a: p.color)
        case .expanded(.timer):
            guard let tm = IsleExtras.shared.timer else { return nil }
            return IsleAmbientSpec(mode: .fill, a: IsleTint.orange, level: min(1, tm.shown(now) / max(1, tm.total)), muted: tm.paused)
        case .expanded(.session):
            guard let s = m.session else { return nil }
            return IsleAmbientSpec(mode: .fill, a: IsleTint.session(s.mode).color, level: s.left(now), muted: !s.running)
        case .alert(.charging): return IsleAmbientSpec(mode: .fill, a: IsleTint.green, level: m.alert?.level ?? 0.82)
        case .alert(.focus): return IsleAmbientSpec(mode: .wash, a: (m.alert?.on ?? true) ? IsleTint.indigo : IsleTint.gray)
        case .alert(.timerDone): return IsleAmbientSpec(mode: .wash, a: IsleTint.orange)
        case .alert(.airpods): return IsleAmbientSpec(mode: .wash, a: IsleTint.hex(0xc7d3e6), b: IsleTint.green)
        default: return nil
        }
    }

    @ViewBuilder private func content(_ k: CGFloat) -> some View {
        switch view {
        case .idle:
            Button(action: actions.openStack) { Color.clear.frame(width: t.w, height: t.h).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Stack")
        case .stack: IsleStackCard(k: k, h: t.h, close: actions.closeStack)
        case .batteries: IsleBatteriesCard(k: k, h: t.h)
        case .ringing: IsleRingingCard(k: k, h: t.h, ns: ns, accept: actions.acceptCall, decline: actions.declineCall)
        case .share: IsleShareCard(k: k, h: t.h, pick: actions.shareTo, cancel: { IsleExtras.shared.shareFiles = [] })
        case .compact(let a, _):
            Button { actions.expand(a) } label: { compact(a, k) }.buttonStyle(.plain)
        case .expanded(.music): IsleMusicCard(m: m, k: k, actions: actions, ns: ns, h: t.h)
        case .expanded(.session): IsleSessionCard(m: m, k: k, h: t.h, actions: actions, ns: ns)
        case .expanded(.timer): IsleTimerCard(k: k, h: t.h, ns: ns, toggle: actions.toggleTimer, cancel: actions.cancelTimer)
        case .expanded(.call): IsleCallCard(k: k, h: t.h, ns: ns, mute: actions.muteCall, speaker: actions.toggleOutput, openApp: actions.openCallApp, end: actions.endCall)
        case .expanded(.privacy): IslePrivacyCard(k: k, h: t.h, cutMic: actions.muteCall)
        case .expanded(.video):
            IsleVideoCard(k: k, w: t.w, h: t.h, ns: ns, hoverAt: m.seekPreview,
                          seek: { f in let len = IsleExtras.shared.video?.length ?? 0; IsleExtras.shared.video?.position = f * len
                                     IsleVideoBridge.command(["action": "seek", "to": f * len]) },
                          toggle: { IsleExtras.shared.video?.playing.toggle(); IsleVideoBridge.command(["action": "toggle"]) },
                          skip: { by in IsleVideoBridge.command(["action": "skip", "by": by]) },
                          popOut: { IsleVideoBridge.pictureInPicture() })
        case .expanded(.shelf): IsleShelfCard(k: k, h: t.h, ns: ns, clear: actions.clearShelf)
        case .expanded: Color.clear
        case .hud: IsleHudPill(k: k, w: t.w, gap: m.geo.notch.width)
        case .clipboard: IsleClipCard(k: k, h: t.h, ns: ns, copy: actions.copyClip, orbit: actions.clipToOrbit)
        case .orbit: if let o = IsleExtras.shared.orbit { IsleOrbitView(orbit: o, k: k, d: t.w, run: actions.runTool) }
        case .alert(.tool): if let r = IsleExtras.shared.toolRun { IsleToolCard(run: r, k: k, h: t.h) }
        case .alert(let id): IsleAlertView(m: m, id: id, k: k, t: t, ns: ns)
        case .notify(let replying): IsleNoteCard(m: m, k: k, h: t.h, replying: replying, actions: actions, ns: ns)
        case .command: IsleCommandCard(m: m, k: k, h: t.h, actions: actions)
        }
    }

    /// compactParts(): lead beside the camera on the left, trail on the right, the notch-wide gap between.
    @ViewBuilder private func compact(_ a: IsleAct, _ k: CGFloat) -> some View {
        switch a {
        case .music:
            IsleCompactRow(k: k, w: t.w, gap: m.geo.notch.width) {
                IsleArtView(image: m.art, size: 18 * k, radius: 5 * k).morph("music-art", ns)
            } trail: {
                IsleWave(playing: m.song?.playing ?? false, color: m.artTint, height: 14, k: k).morph("music-wave", ns)
            }
        case .session:
            if let s = m.session {
                let info = IsleTint.session(s.mode)
                IsleSessionTicker(s: s) { now in
                    IsleCompactRow(k: k, w: t.w, gap: m.geo.notch.width) {
                        IsleProgressRing(value: 1 - s.left(now), size: 16 * k, color: info.color).morph("session-ring", ns)
                        Text(info.label).foregroundStyle(info.color)
                    } trail: {
                        IsleDigits(value: isleFmt(s.countUp ? s.shown(now) : s.shown(now).rounded(.up)), size: 12.5 * k, color: info.color, roll: false).morph("session-time", ns)
                    }
                }
            }
        default: IsleMoreCompact(act: a, k: k, w: t.w, gap: m.geo.notch.width, ns: ns)
        }
    }
}

/// The compact grid: `1fr | notch | 1fr`, padding 0 11, items 6 apart.
struct IsleCompactRow<L: View, T: View>: View {
    var k: CGFloat, w: CGFloat, gap: CGFloat
    @ViewBuilder var lead: L
    @ViewBuilder var trail: T
    var body: some View {
        let side = max(0, (w - 22 * k - gap) / 2)
        HStack(spacing: 0) {
            HStack(spacing: 6 * k) { lead }.fixedSize().frame(width: side, alignment: .leading)
            Spacer(minLength: gap)
            HStack(spacing: 6 * k) { trail }.fixedSize().frame(width: side, alignment: .trailing)
        }
        .lineLimit(1)
        .padding(.horizontal, 11 * k)
        .frame(width: w).frame(maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

/// Re-renders once a second while a session runs (low-rate; paused when stopped).
struct IsleSessionTicker<C: View>: View {
    var s: IsleSession
    @ViewBuilder var content: (Date) -> C
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in content(s.running || s.countUp ? ctx.date : s.at) }
    }
}

struct IsleArtView: View {
    var image: NSImage?
    var size: CGFloat
    var radius: CGFloat
    var circle = false
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
            else { LinearGradient(colors: [IsleTint.hex(0x3a3a3c), IsleTint.hex(0x1c1c1e)], startPoint: .top, endPoint: .bottom)
                    .overlay(Glyph(name: "note", size: size * 0.5, color: IsleTint.label(0.5))) }
        }
        .frame(width: size, height: size)
        .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: radius, style: .circular)))
    }
}

/// minimal(): the bubble's content.
struct IsleMinimal: View {
    @ObservedObject var m: IsleModel
    var act: IsleAct
    var ns: Namespace.ID
    var body: some View {
        let k = m.geo.kc
        switch act {
        case .music: IsleArtView(image: m.art, size: 16 * k, radius: 8 * k, circle: true).morph("music-art", ns)
        case .session:
            if let s = m.session {
                IsleSessionTicker(s: s) { now in
                    IsleProgressRing(value: 1 - s.left(now), size: 15 * k, color: IsleTint.session(s.mode).color).morph("session-ring", ns)
                }
            }
        default: IsleMoreMinimal(act: act, k: k, ns: ns)
        }
    }
}

// MARK: alerts

struct IsleAlertView: View {
    @ObservedObject var m: IsleModel
    var id: IsleAlertID, k: CGFloat, t: IsleTarget, ns: Namespace.ID
    var body: some View {
        let a = m.alert ?? IsleAlert(id: id)
        let row = { (lead: AnyView, trail: AnyView) in IsleCompactRow(k: k, w: t.w, gap: m.geo.notch.width) { lead } trail: { trail } }
        switch id {
        case .timerDone:
            row(AnyView(Glyph(name: "timer", size: 16 * k, color: IsleTint.orange).morph("timer-icon", ns).fx()),
                AnyView(Text("Done").foregroundStyle(IsleTint.orange).fx()))
        case .focus:
            let c = a.on ? IsleTint.indigo : IsleTint.gray
            row(AnyView(HStack(spacing: 6 * k) { Glyph(name: "moon", size: 14 * k, color: c); Text("Focus") }.fx()),
                AnyView(Text(a.on ? "On" : "Off").foregroundStyle(c).fx()))
        case .toast:
            row(AnyView(HStack(spacing: 6 * k) { Glyph(name: a.glyph, size: 15 * k, color: a.color); Text(a.text).fx() }),
                AnyView(Text(a.detail).font(.system(size: 12 * k, weight: .semibold)).foregroundStyle(IsleTint.secondary)
                    .truncationMode(.tail).frame(maxWidth: 100 * k, alignment: .trailing).fixedSize(horizontal: false, vertical: true).fx()))
        case .replySent:
            row(AnyView(HStack(spacing: 6 * k) { IsleAppBadge(app: a.app, size: 17 * k).morph("note-icon", ns); Text("Replied").fx() }),
                AnyView(Text(a.text).font(.system(size: 12 * k, weight: .semibold)).foregroundStyle(IsleTint.secondary).fx()))
        case .copied:
            row(AnyView(HStack(spacing: 6 * k) { Glyph(name: "clipboard", size: 15 * k, color: .white).morph("clip-icon", ns); Text("Copied").fx() }),
                AnyView(Text(a.text).font(.system(size: 12 * k, weight: .semibold)).foregroundStyle(IsleTint.secondary)
                    .truncationMode(.tail).frame(maxWidth: 100 * k, alignment: .trailing).fx()))
        case .charging:
            row(AnyView(HStack(spacing: 7 * k) {
                    Glyph(name: "bolt", size: 12 * k, color: IsleTint.hex(0x032b10))
                        .frame(width: 18 * k, height: 18 * k)
                        .background(Circle().fill(LinearGradient(colors: [IsleTint.hex(0x5cf08a), IsleTint.hex(0x22b14c)], startPoint: .top, endPoint: .bottom))
                            .shadow(color: IsleTint.green.opacity(0.6), radius: 5 * k))
                    Text("Charging")
                }.fx()),
                AnyView(HStack(spacing: 7 * k) {
                    Text("\(Int((a.level * 100).rounded()))%").foregroundStyle(IsleTint.green).monospacedDigit()
                    IsleBatteryGlyph(level: a.level, k: k)
                }.fx()))
        default: IsleMoreAlert(id: id, k: k, w: t.w, gap: m.geo.notch.width, ns: ns)
        }
    }
}

/// BatteryCharging(): 27 × 13 outline, green level, bolt cut-out.
struct IsleBatteryGlyph: View {
    var level: Double, k: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let s = size.width / 27
            ctx.stroke(Path(roundedRect: CGRect(x: 0.7 * s, y: 0.7 * s, width: 22.6 * s, height: 11.6 * s), cornerRadius: 3.4 * s),
                       with: .color(IsleTint.green.opacity(0.5)), lineWidth: 1.2 * s)
            ctx.fill(Path(roundedRect: CGRect(x: 2.4 * s, y: 2.4 * s, width: 16.4 * s * max(0.1, level / 0.82 > 1 ? 1 : 1), height: 8.2 * s), cornerRadius: 1.8 * s),
                     with: .color(IsleTint.green))
            var cap = Path(); cap.move(to: CGPoint(x: 24.8 * s, y: 4.4 * s)); cap.addLine(to: CGPoint(x: 24.8 * s, y: 8.6 * s))
            cap.addArc(center: CGPoint(x: 24.8 * s, y: 6.5 * s), radius: 2.1 * s, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
            ctx.fill(cap, with: .color(IsleTint.green.opacity(0.5)))
            var bolt = Path()
            for (i, p) in [(12.6, 1.6), (8.4, 7.2), (11.4, 7.2), (10.5, 11.4), (14.9, 5.6), (11.8, 5.6)].enumerated() {
                let pt = CGPoint(x: p.0 * s, y: p.1 * s); if i == 0 { bolt.move(to: pt) } else { bolt.addLine(to: pt) }
            }
            bolt.closeSubpath()
            ctx.fill(bolt, with: .color(.black))
        }
        .frame(width: 27 * k, height: 13 * k)
    }
}

// MARK: music (440 × 206, radius 38)

struct IsleMusicCard: View {
    @ObservedObject var m: IsleModel
    var k: CGFloat, actions: IsleActions, ns: Namespace.ID, h: CGFloat
    var body: some View {
        let song = m.song ?? IsleSong(name: "", artist: "", playing: false, artURL: "", position: 0, duration: 1)
        VStack(spacing: 0) {
            HStack(spacing: 14 * k) {
                IsleArtView(image: m.art, size: 64 * k, radius: 14 * k)
                    .shadow(color: .black.opacity(0.45), radius: 10 * k, y: 8 * k)
                    .morph("music-art", ns)
                VStack(alignment: .leading, spacing: 1 * k) {
                    Text(song.name).font(.system(size: 16 * k, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(song.artist).font(.system(size: 13 * k, weight: .medium)).foregroundStyle(IsleTint.secondary).lineLimit(1)
                    if !m.output.isEmpty {
                        HStack(spacing: 4 * k) {
                            Glyph(name: "airpods", size: 11 * k, color: IsleTint.label(0.5))
                            Text(m.output).font(.system(size: 11 * k, weight: .medium)).lineLimit(1)
                        }
                        .foregroundStyle(IsleTint.label(0.5)).padding(.top, 2 * k)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fx()
                .id(song.name)
                IsleWave(playing: song.playing, color: m.artTint, height: 22, k: k).morph("music-wave", ns)
            }
            .frame(height: 64 * k)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                IsleScrubber(position: song.pos(ctx.date), length: max(1, song.duration), k: k, hoverAt: m.seekPreview) { actions.seek($0) }
            }
            .padding(.top, 16 * k)
            .fx()
            HStack {
                // Like on Spotify: only on a Mac with its own Spotify app set up (spotifyClientID); otherwise an empty slot keeps the row even
                if IsleSpotify.shared.clientID != nil {
                    Button(action: actions.toggleLike) {
                        Glyph(name: m.liked ? "heartFill" : "heart", size: 19 * k, color: m.liked ? IsleTint.pink : .white.opacity(0.7)).id(m.liked).swapIn()
                    }.buttonStyle(IslePlainControl(size: 44 * k))
                } else { Color.clear.frame(width: 44 * k, height: 44 * k) }
                Spacer()
                Button { actions.music("previous") } label: { Glyph(name: "backward", size: 26 * k, color: .white) }.buttonStyle(IslePlainControl(size: 44 * k))
                Spacer()
                Button { actions.music("playpause") } label: {
                    Glyph(name: song.playing ? "pause" : "play", size: 24 * k, color: .black).id(song.playing).swapIn()
                }
                .buttonStyle(IslePlay(size: 52 * k, glow: m.artTint))
                Spacer()
                Button { actions.music("next") } label: { Glyph(name: "forward", size: 26 * k, color: .white) }.buttonStyle(IslePlainControl(size: 44 * k))
                Spacer()
                Button(action: actions.toggleOutput) { Glyph(name: "airplay", size: 19 * k, color: .white.opacity(0.7)) }.buttonStyle(IslePlainControl(size: 44 * k))
            }
            .padding(.horizontal, 2 * k)
            .frame(height: 52 * k)
            .padding(.top, 8 * k)
            .fx()
            Spacer(minLength: 0)
        }
        .padding(.top, 18 * k).padding(.horizontal, 22 * k).padding(.bottom, 16 * k)
        .frame(height: h, alignment: .top)
    }
}

/// The play disc: white glass with a faint glow in the art colour.
struct IslePlay: ButtonStyle {
    var size: CGFloat, glow: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: size, height: size)
            .background(Circle().fill(LinearGradient(colors: [.white, IsleTint.hex(0xe2e2e8)], startPoint: .top, endPoint: .bottom))
                .shadow(color: glow.opacity(0.7), radius: size * 0.25)
                .shadow(color: .black.opacity(0.6), radius: size * 0.19, y: size * 0.15))
            .contentShape(Circle())
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: session (Stack's study timer, 400 × 80): pause/resume and end on the left, label + 36-pt readout on the right

struct IsleSessionCard: View {
    @ObservedObject var m: IsleModel
    var k: CGFloat, h: CGFloat, actions: IsleActions, ns: Namespace.ID
    var body: some View {
        if let s = m.session {
            let info = IsleTint.session(s.mode)
            IsleSessionTicker(s: s) { now in
                HStack(spacing: 12 * k) {
                    HStack(spacing: 12 * k) {
                        Button(action: actions.toggleSession) {
                            Glyph(name: s.running ? "pause" : "play", size: 20 * k, color: info.color).id(s.running).swapIn()
                        }.buttonStyle(IsleRound(kind: .tint(info.color), size: 46 * k))
                        Button(action: actions.stopSession) { Glyph(name: "xmark", size: 17 * k, color: .white) }
                            .buttonStyle(IsleRound(kind: .gray, size: 46 * k))
                    }
                    .fx()
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(info.label).font(.system(size: 13 * k, weight: .semibold)).fx()
                        IsleDigits(value: isleFmt(s.countUp ? s.shown(now) : s.shown(now).rounded(.up)), size: 36 * k, weight: .regular,
                                   color: info.color, tracking: -0.02 * 36 * k)
                            .frame(height: 36 * k)
                            .morph("session-time", ns)
                    }
                    .foregroundStyle(info.color)
                }
                .padding(.horizontal, (h - 46 * k) / 2)
                .frame(height: h)
            }
        }
    }
}

// MARK: notifications with reply (420 × 98 / 176)

struct IsleNoteCard: View {
    @ObservedObject var m: IsleModel
    var k: CGFloat, h: CGFloat, replying: Bool, actions: IsleActions, ns: Namespace.ID
    @State private var hover = false
    @State private var lift: CGFloat = 0
    var body: some View {
        if let note = m.notes.first {
            let app = IsleTint.app(note.app)
            let more = m.notes.count - 1
            ZStack(alignment: .topLeading) {
                // a faint glow of the app colour in the top-left corner
                Canvas { ctx, size in
                    IsleAmbient.ellipse(&ctx, center: .zero, rx: size.width * 0.7, ry: size.height * 1.2, color: app.color.opacity(0.2), stop: 0.7, size: size)
                }
                .allowsHitTesting(false)
                VStack(spacing: 8 * k) {
                    HStack(spacing: 12 * k) {
                        ZStack(alignment: .bottomTrailing) {
                            if let p = note.person {
                                if let ph = note.photo {
                                    Image(nsImage: ph).resizable().aspectRatio(contentMode: .fill).frame(width: 46 * k, height: 46 * k).clipShape(Circle())
                                } else { IsleAvatar(person: p, size: 46 * k) }
                                IsleAppBadge(app: note.app, size: 18 * k).padding(1).background(RoundedRectangle(cornerRadius: 6 * k).fill(.black))
                                    .offset(x: 3 * k, y: 3 * k).morph("note-icon", ns)
                            } else {
                                IslePlate(k: k, fill: app.color.mix(IsleTint.hex(0x1c1c1e), 0.18)) { Glyph(name: app.glyph, size: 24 * k, color: app.color) }
                            }
                        }
                        .fx()
                        .onTapGesture(perform: actions.openNote)
                        VStack(alignment: .leading, spacing: 2 * k) {
                            HStack(alignment: .firstTextBaseline, spacing: 6 * k) {
                                Text(note.from).font(.system(size: 14 * k, weight: .semibold)).layoutPriority(1)
                                Text(note.title ?? app.name).font(.system(size: 12 * k)).foregroundStyle(IsleTint.label(0.55)).truncationMode(.tail)
                                Spacer(minLength: 0)
                                if hover && !replying {
                                    Button(action: actions.dismissNote) {
                                        Glyph(name: "xmark", size: 7 * k, color: .white)
                                            .frame(width: 18 * k, height: 18 * k)
                                            .background(Circle().fill(Color.white.opacity(0.16)))
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(.plain).help("Dismiss")
                                    .transition(.opacity.animation(.easeOut(duration: 0.15)))
                                } else {
                                    TimelineView(.periodic(from: .now, by: 30)) { ctx in
                                        Text(Self.age(note.time, ctx.date)).font(.system(size: 11 * k)).foregroundStyle(IsleTint.label(0.45))
                                    }
                                }
                            }
                            .lineLimit(1)
                            Text(note.text).font(.system(size: 13 * k)).foregroundStyle(IsleTint.label(0.85))
                                .lineSpacing(13 * k * 0.35 - 13 * k * 0.2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: actions.openNote)
                        .fx()
                        if !replying {
                            Button(action: actions.replyNote) { Glyph(name: note.canReply ? "reply" : "chevron", size: 18 * k, color: .white) }
                                .buttonStyle(IsleRound(kind: .gray, size: 46 * k)).fx()
                        }
                    }
                    .frame(minHeight: 66 * k)
                    if replying { IsleReplyBox(m: m, note: note, k: k, actions: actions).fx() }
                }
                // symmetric: the 46-pt photo and button sit as far from the sides as from the top and bottom
                .padding(.vertical, 16 * k).padding(.horizontal, 26 * k)
                .frame(height: h, alignment: .top)
                if more > 0 && !replying {
                    Button(action: actions.dismissNote) {
                        Text("+\(more) more").font(.system(size: 10.5 * k, weight: .semibold)).foregroundStyle(IsleTint.label(0.75))
                            .padding(.horizontal, 8 * k).padding(.vertical, 1 * k)
                            .background(Capsule().fill(Color.white.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 26 * k).padding(.bottom, 7 * k)
                    .fx()
                }
            }
            .frame(height: h)
            // dismiss: swipe the card up, or the × that replaces "now" on hover
            .offset(y: min(0, lift))
            .opacity(1 + Double(min(0, lift)) / Double(60 * k))
            .onHover { on in withAnimation(.easeOut(duration: 0.15)) { hover = on } }
            .simultaneousGesture(DragGesture(minimumDistance: 6)
                .onChanged { g in if !replying && g.translation.height < 0 { lift = g.translation.height } }
                .onEnded { g in
                    if !replying && g.translation.height < -30 * k { actions.dismissNote() }
                    withAnimation(IsleMotion.css) { lift = 0 }
                })
        }
    }
    static func age(_ t: Date, _ now: Date) -> String {
        let s = now.timeIntervalSince(t)
        return s < 60 ? "now" : s < 3600 ? "\(Int(s / 60))m" : "\(Int(s / 3600))h"
    }
}

struct IsleReplyBox: View {
    @ObservedObject var m: IsleModel
    var note: IsleNote, k: CGFloat, actions: IsleActions
    @Environment(\.isleStatic) private var still
    @FocusState private var focus: Bool
    var body: some View {
        let app = IsleTint.app(note.app)
        let text = m.replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 8 * k) {
            if let rs = note.replies, !rs.isEmpty {
                HStack(spacing: 6 * k) {
                    ForEach(rs, id: \.self) { r in
                        Button { actions.sendReply(r) } label: {
                            Text(r).font(.system(size: 12 * k, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                .padding(.horizontal, 11 * k).padding(.vertical, 5 * k)
                                .background(Capsule().fill(app.color.mix(Color.white.opacity(0.06), 0.22)))
                                .overlay(Capsule().strokeBorder(app.color.opacity(0.45), lineWidth: 0.5))
                        }
                        .buttonStyle(IsleHoverChip(color: app.color))
                    }
                }
            }
            HStack(spacing: 8 * k) {
                if still {
                    Text(m.replyText.isEmpty ? "Reply to \(note.from.split(separator: " ").first.map(String.init) ?? note.from)" : m.replyText)
                        .font(.system(size: 13 * k)).foregroundStyle(m.replyText.isEmpty ? IsleTint.label(0.45) : .white).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                TextField("", text: $m.replyText, prompt: Text("Reply to \(note.from.split(separator: " ").first.map(String.init) ?? note.from)").foregroundStyle(IsleTint.label(0.45)))
                    .textFieldStyle(.plain).font(.system(size: 13 * k)).foregroundStyle(.white)
                    .focused($focus)
                    .onSubmit { if !text.isEmpty { actions.sendReply(text) } }
                }
                Button { if !text.isEmpty { actions.sendReply(text) } } label: {
                    Glyph(name: "send", size: 15 * k, color: .white).frame(width: 30 * k, height: 30 * k).background(Circle().fill(app.color))
                }
                .buttonStyle(.plain).opacity(text.isEmpty ? 0.35 : 1).disabled(text.isEmpty)
            }
            .padding(.leading, 14 * k).padding(.trailing, 4 * k)
            .frame(height: 38 * k)
            .background(RoundedRectangle(cornerRadius: 19 * k).fill(Color.white.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 19 * k).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
        }
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focus = true } }
    }
}

struct IsleHoverChip: ButtonStyle {
    var color: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.95 : 1).animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: command bar (480 × 108): ⌥Space quick capture into Stack, maths, units, sessions

struct IsleCommandCard: View {
    @ObservedObject var m: IsleModel
    var k: CGFloat, h: CGFloat, actions: IsleActions
    @Environment(\.isleStatic) private var still
    @FocusState private var focus: Bool
    var body: some View {
        let r = IsleCommand.parse(m.commandText, chips: m.chips)
        VStack(alignment: .leading, spacing: 10 * k) {
            HStack(spacing: 10 * k) {
                Glyph(name: "search", size: 15 * k, color: IsleTint.secondary)
                if still {
                    Text(m.commandText.isEmpty ? "Add a task, or calculate, convert …" : m.commandText).font(.system(size: 15 * k))
                        .foregroundStyle(m.commandText.isEmpty ? IsleTint.label(0.45) : .white).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                TextField("", text: Binding(get: { m.commandText }, set: { actions.command($0) }),
                          prompt: Text("Add a task, or calculate, convert …").foregroundStyle(IsleTint.label(0.45)))
                    .textFieldStyle(.plain).font(.system(size: 15 * k)).foregroundStyle(.white)
                    .focused($focus)
                    .onSubmit { if r.kind != .none { actions.runCommand() } }
                }
                Text("esc").font(.system(size: 10.5 * k)).foregroundStyle(IsleTint.secondary)
                    .padding(.horizontal, 6 * k).padding(.vertical, 1 * k)
                    .background(RoundedRectangle(cornerRadius: 5 * k).fill(Color.white.opacity(0.1)))
            }
            .padding(.horizontal, 12 * k)
            .frame(height: 40 * k)
            .background(RoundedRectangle(cornerRadius: 14 * k).fill(Color.white.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 14 * k).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            .fx()
            HStack(spacing: 10 * k) {
                Glyph(name: r.glyph, size: 15 * k, color: r.color)
                    .frame(width: 28 * k, height: 28 * k)
                    .background(RoundedRectangle(cornerRadius: 9 * k).fill(r.color.opacity(0.22)))
                if r.kind == .none {
                    Text(r.title).font(.system(size: 12.5 * k, weight: .medium)).foregroundStyle(IsleTint.label(0.5)).lineLimit(1)
                } else {
                    Text(r.title).font(.system(size: 15 * k, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 0)
                if !r.detail.isEmpty {
                    Text(r.detail).font(.system(size: 11.5 * k)).foregroundStyle(IsleTint.label(0.45)).lineLimit(1).layoutPriority(-1)
                }
            }
            .padding(.horizontal, 4 * k)
            .id(r.kind == .none ? 0 : r.kind == .task ? 1 : 2)
            .fx()
        }
        .padding(.vertical, 16 * k).padding(.horizontal, 18 * k)
        .frame(height: h, alignment: .top)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focus = true } }
    }
}
