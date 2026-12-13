import SwiftUI
import AppKit

// Your MacBook: notch 179 x 32 pt, menu bar 32 pt. Apple (HIG, Live Activities): compact wings ~62 x 37,
// minimal 37-45 x 37 (detached circles beside the island), expanded ~408 wide x 84-160 tall, black opaque,
// content snug against the camera, balanced left/right, expanded = an enlarged compact (same places).
let notchW: CGFloat = 179, barH: CGFloat = 32, wing: CGFloat = 62
let W: CGFloat = 760, H: CGFloat = 240

struct Island: Shape {                     // flush with the screen top, rounded below (like the notch)
    var r: CGFloat
    func path(in b: CGRect) -> Path {
        Path(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 0, bottomLeading: r, bottomTrailing: r, topTrailing: 0), style: .continuous)
            .path(in: b).cgPath)
    }
}

struct MenuBar: View {
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.16, green: 0.22, blue: 0.20), Color(red: 0.07, green: 0.09, blue: 0.10)], startPoint: .top, endPoint: .bottom)
            HStack(spacing: 14) {
                Image(systemName: "applelogo").font(.system(size: 13))
                Text("Stack").font(.system(size: 13, weight: .bold)); Text("File"); Text("Edit"); Text("View")
                Spacer()
                Image(systemName: "wifi"); Image(systemName: "battery.75percent"); Text("Wed 5:42 PM")
            }
            .font(.system(size: 13)).foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 14).frame(height: barH)
            .background(Color.black.opacity(0.25))
        }
    }
}

struct Ring: View {                         // timer progress, same glyph in every size
    var p: Double; var size: CGFloat
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.22), lineWidth: size * 0.16)
            Circle().trim(from: 0, to: p).stroke(.white, style: StrokeStyle(lineWidth: size * 0.16, lineCap: .round)).rotationEffect(.degrees(-90))
        }.frame(width: size, height: size)
    }
}

/// Compact: one thing, split around the camera; both halves read as one, same weight, snug to the notch.
struct Compact<L: View, R: View>: View {
    var leading: L; var trailing: R
    var body: some View {
        HStack(spacing: 0) {
            leading.frame(width: 44, alignment: .trailing).padding(.leading, 10).padding(.trailing, 8)   // hugs the notch
            Color.clear.frame(width: notchW)                       // the camera: nothing here
            trailing.frame(width: 44, alignment: .leading).padding(.leading, 8).padding(.trailing, 10)
        }
        .frame(height: barH)
        .background(Island(r: 11).fill(.black))
        .overlay(Island(r: 11).stroke(.white.opacity(0.13), lineWidth: 0.8).mask(Rectangle().padding(.top, 2)))   // key line
    }
}

struct Minimal<C: View>: View {             // a second activity: a detached circle beside the island
    var content: C
    var body: some View {
        content.frame(width: 28, height: 28).background(Circle().fill(.black))
            .overlay(Circle().stroke(.white.opacity(0.13), lineWidth: 0.8))
    }
}

/// Expanded: the compact, enlarged, growing out of the notch. Same things on the same sides.
struct Expanded<Top: View, Bottom: View>: View {
    var height: CGFloat; var top: Top; var bottom: Bottom
    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: barH)                        // the notch row: content wraps around it
            VStack(alignment: .leading, spacing: 12) { top; bottom }
                .padding(.horizontal, 20).padding(.bottom, 18).padding(.top, 4)
        }
        .frame(width: 408, height: height, alignment: .top)
        .background(Island(r: 32).fill(.black))
        .overlay(Island(r: 32).stroke(.white.opacity(0.13), lineWidth: 0.8).mask(Rectangle().padding(.top, 2)))
    }
}

struct Pill: View {
    var text: String; var primary = false
    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 16).frame(height: 30)
            .foregroundStyle(primary ? .black : .white)
            .background(Capsule().fill(primary ? .white : .white.opacity(0.14)))
    }
}

struct Frame<C: View>: View {
    var label: String; var note: String; var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .top) {
                MenuBar()
                content
            }
            .frame(width: W, height: H).clipShape(RoundedRectangle(cornerRadius: 14))
            Text(label).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            Text(note).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).frame(width: W, alignment: .leading)
        }
    }
}

let timeFont = Font.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit()

let a = Frame(label: "1  Compact: focus timer",
              note: "One thing, split around the camera: progress ring on the left, time on the right. Same size on both sides, snug to the notch, nothing in the camera area.",
              content: Compact(leading: Ring(p: 0.62, size: 15), trailing: Text("24:13").font(timeFont).foregroundStyle(.white)))
let b = Frame(label: "2  Compact: Claude working",
              note: "Claude's mark on the left, how long it's been working on the right. Tap opens that chat in Stack.",
              content: Compact(leading: Image(systemName: "sparkle").font(.system(size: 13, weight: .bold)).foregroundStyle(.white),
                               trailing: Text("3m").font(timeFont).foregroundStyle(.white)))
let c = Frame(label: "3  Minimal: three at once",
              note: "The most important stays attached (timer); the others become small circles beside it, up to two: Claude working, music. Tap a circle to open it; hover to peek.",
              content: HStack(spacing: 6) {
                  Compact(leading: Ring(p: 0.62, size: 15), trailing: Text("24:13").font(timeFont).foregroundStyle(.white))
                  Minimal(content: Image(systemName: "sparkle").font(.system(size: 11, weight: .bold)).foregroundStyle(.white))
                  Minimal(content: RoundedRectangle(cornerRadius: 5).fill(LinearGradient(colors: [.gray, .white.opacity(0.6)], startPoint: .top, endPoint: .bottom)).frame(width: 16, height: 16))
              }.offset(x: 21))
let d = Frame(label: "4  Expanded: focus timer (hover or click)",
              note: "The compact, enlarged: the ring is still on the left and the time on the right, now with what you're studying and one action. It grows out of the notch, 408 wide.",
              content: Expanded(height: 150,
                  top: HStack(alignment: .center) {
                      Ring(p: 0.62, size: 38)
                      VStack(alignment: .leading, spacing: 2) {
                          Text("2025 QUES PAPER").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                          Text("OOP · exam in 16h").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
                      }
                      Spacer()
                      Text("24:13").font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
                  },
                  bottom: HStack { Spacer(); Pill(text: "Done"); Pill(text: "Pause", primary: true) }))
let e = Frame(label: "5  Alert: Claude needs you (then tucks back)",
              note: "Only for things that need you. It opens from the island for a few seconds with one action, then shrinks back to compact. No separate notification for the same thing.",
              content: Expanded(height: 136,
                  top: HStack(alignment: .top, spacing: 12) {
                      Image(systemName: "sparkle").font(.system(size: 20, weight: .bold)).foregroundStyle(.white).frame(width: 38, height: 38)
                          .background(Circle().fill(.white.opacity(0.12)))
                      VStack(alignment: .leading, spacing: 3) {
                          Text("Delete option on click needs you").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                          Text("Allow it to run the build script?").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
                      }
                      Spacer()
                  },
                  bottom: HStack { Spacer(); Pill(text: "Open chat", primary: true) }))
let f = Frame(label: "6  Expanded: music",
              note: "Cover on the left, controls on the right, song in the middle. Same black, same corners; the compact form is the cover left, a small level meter right.",
              content: Expanded(height: 140,
                  top: HStack(spacing: 12) {
                      RoundedRectangle(cornerRadius: 10).fill(LinearGradient(colors: [.gray, .white.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 52, height: 52)
                      VStack(alignment: .leading, spacing: 2) {
                          Text("Song title").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                          Text("Artist").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
                      }
                      Spacer()
                      HStack(spacing: 18) {
                          Image(systemName: "backward.fill"); Image(systemName: "pause.fill").font(.system(size: 20)); Image(systemName: "forward.fill")
                      }.font(.system(size: 15)).foregroundStyle(.white)
                  },
                  bottom: Capsule().fill(.white.opacity(0.18)).frame(height: 4).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 140, height: 4) }))

MainActor.assumeIsolated {
    for (name, v) in [("1_compact_timer", AnyView(a)), ("2_compact_claude", AnyView(b)), ("3_minimal", AnyView(c)),
                      ("4_expanded_timer", AnyView(d)), ("5_alert", AnyView(e)), ("6_music", AnyView(f))] {
        let view = v.padding(20).background(Color(white: 0.08)).environment(\.colorScheme, .dark)
        let r = ImageRenderer(content: view); r.scale = 2
        try! NSBitmapImageRep(cgImage: r.cgImage!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name + ".png"))
    }
}
