import SwiftUI

/// Focus (no exam / not in study mode): the timer and what you're working on, music,
/// and the exam card with the Add exam sheet (Focus_AddExam.swift). Data and actions: Focus_Model.swift.
struct FocusScreen: View {
    static let isReady = true
    @ObservedObject var model: FocusModel
    @ObservedObject private var vis = WindowVisibility.shared
    @State private var addingExam = false

    init(model: FocusModel? = nil) { _model = ObservedObject(wrappedValue: model ?? FocusModel.shared) }

    var body: some View {
        ScrollView { content }
            .sheet(isPresented: $addingExam) {
                AddExamSheet(onAdded: { Task { await model.load() }; StackAPI.shared.changed() })
            }
            .task(id: vis.visible) {                 // read while you can see it (not while the window is closed)
                guard vis.visible else { return }
                var n = 0
                while !Task.isCancelled && vis.visible {
                    await model.load()
                    if n % 2 == 0 { await model.loadMusic() }
                    n += 1
                    try? await Task.sleep(for: .seconds(model.nextPoll))
                }
            }
    }

    var content: some View {
        VStack(spacing: 14) {
            FocusHeroCard(model: model)
            FocusExamCard(model: model, addExam: { addingExam = true })
            FocusMusicPrompt(model: model)
            if let m = model.message {
                HStack(spacing: 8) {
                    Text(m).font(.system(size: 13)).foregroundStyle(.secondary)
                    Button { model.message = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss")
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            }
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 28).padding(.top, 56).padding(.bottom, 40)
    }
}

/// The hero: what you're working on, the timer, and its controls (the break flow matches Study mode's NowCard).
struct FocusHeroCard: View {
    @ObservedObject private var vis = WindowVisibility.shared
    @ObservedObject var model: FocusModel
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mainLabel: String {
        if model.onBreak { return model.running ? "End break" : "Start focus" }
        if model.running { return "Pause" }
        if model.paused { return "Resume" }
        return "Start focus"
    }
    private func main() { if !model.main() { fieldFocused = true } }
    private var meta: String {
        var parts: [String] = []
        if let s = model.status { parts.append(s) }
        let tm = model.todayMinutes
        if tm > 0 { parts.append("\(SMTime.mins(tm)) today") }
        let st = model.streak
        if st > 1 { parts.append("\(st)-day streak") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        SMCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        if model.busy || (model.onBreak && model.running) {
                            Text(model.onBreak ? "Break" : model.busyTitle)
                                .font(.system(size: 21, weight: .semibold)).lineLimit(1)
                        } else {
                            TextField("What are you working on?", text: $model.title)
                                .textFieldStyle(.plain)
                                .font(.system(size: 21, weight: .semibold))
                                .focused($fieldFocused)
                                .onSubmit(main)
                                .accessibilityLabel("What are you working on?")
                        }
                        if !meta.isEmpty {
                            Text(meta).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if let s = model.summary, s.until > Date() {
                            HStack(spacing: 10) {
                                Text("\(SMTime.mins(Int((s.seconds / 60).rounded()))) focused")
                                    .font(.system(size: 14, weight: .medium))
                                if let t = model.summaryTask {
                                    Button("Mark “\(t.title)” done") { model.markDone(t) }
                                        .buttonStyle(PillButtonStyle()).lineLimit(1)
                                }
                            }
                            .padding(.top, 4)
                            .accessibilityElement(children: .combine)
                            .transition(.opacity)
                        }
                    }
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 12) {
                        TimelineView(.periodic(from: .now, by: vis.visible ? 1 : 3600)) { ctx in
                            Text(model.clock(at: ctx.date))
                                .font(.system(size: 44, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .accessibilityLabel("Timer \(model.clock(at: ctx.date))")
                        }
                        HStack(spacing: 8) {
                            Button(mainLabel, action: main).buttonStyle(PillButtonStyle(prominent: true))
                            if model.onBreak && !model.running {
                                Button("Break · \(model.breakMin) min") { model.startBreak() }.buttonStyle(PillButtonStyle())
                            }
                            if model.countup && model.busy {
                                Button("Done") { model.done() }.buttonStyle(PillButtonStyle())
                            }
                            moreMenu
                        }
                        .disabled(model.working)
                    }
                }
                if let t = model.music?.track, model.music?.enabled == true {
                    Divider().padding(.top, 18).padding(.bottom, 12)
                    FocusSongRow(model: model, track: t)
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: model.busy)
        .animation(reduceMotion ? nil : .snappy, value: model.onBreak)
        .background {          // ⌘⇧F: the main pill, like the page
            Button("", action: main).keyboardShortcut("f", modifiers: [.command, .shift])
                .opacity(0).accessibilityHidden(true)
        }
    }

    private var moreMenu: some View {
        Menu {
            if model.onBreak {
                Button("Skip break") { model.skipBreak() }
            } else if model.busy {
                Button("Finish session now") { model.done() }
            }
            Button("Reset timer") { model.reset() }
            Divider()
            Button { model.settings(["focus_style": "countup"]) } label: {
                check("Count up (open-ended)", model.focusStyle == "countup")
            }
            ForEach([25, 45, 60], id: \.self) { m in
                Button { model.settings(["focus_style": "countdown", "focus_min": m]) } label: {
                    check("\(m)-minute countdown", model.focusStyle == "countdown" && model.focusMin == m)
                }
            }
            Divider()
            Menu("Break length") {
                ForEach([5, 10, 15, 20], id: \.self) { m in
                    Button { model.settings(["break_min": m]) } label: { check("\(m) minutes", m == model.breakMin) }
                }
            }
        } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Timer options")
    }
    @ViewBuilder private func check(_ label: String, _ on: Bool) -> some View {
        if on { Label(label, systemImage: "checkmark") } else { Text(label) }
    }
}

/// Spotify now playing, inside the hero.
struct FocusSongRow: View {
    @ObservedObject var model: FocusModel
    let track: FocTrack
    private var playing: Bool { track.state == "playing" }
    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: track.art.flatMap(URL.init(string:))) { img in img.resizable().scaledToFill() }
                placeholder: { Color.white.opacity(0.08) }
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
            Text("\(Text(track.name).fontWeight(.medium))\(Text(track.artist.map { "  ·  \($0)" } ?? "").foregroundStyle(.secondary))")
                .font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                icon("backward.fill", "Previous") { model.musicAction("previous") }
                icon(playing ? "pause.fill" : "play.fill", playing ? "Pause" : "Play") { model.musicAction("playpause") }
                icon("forward.fill", "Next") { model.musicAction("next") }
            }
        }
        .contextMenu { Button("Hide Spotify") { model.musicAction("disable") } }
    }
    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 12)).frame(width: 30, height: 30).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.primary).help(label).accessibilityLabel(label)
    }
}

/// Spotify switched off, or on with nothing playing: one quiet line under the cards.
struct FocusMusicPrompt: View {
    @ObservedObject var model: FocusModel
    var body: some View {
        if let m = model.music, m.installed == true, m.track == nil {
            HStack(spacing: 10) {
                if m.enabled == true {
                    Text(m.running == false ? "Spotify isn't open" : "Nothing playing in Spotify")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Hide") { model.musicAction("disable") }.buttonStyle(PillButtonStyle())
                } else {
                    Text("Listening to Spotify?").font(.system(size: 13)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Show it here") { model.musicAction("enable") }.buttonStyle(PillButtonStyle())
                }
            }
            .padding(.horizontal, 22)
        }
    }
}

/// The next exam and the way into its study mode, or Add exam.
struct FocusExamCard: View {
    @ObservedObject var model: FocusModel
    var addExam: () -> Void
    var body: some View {
        SMCard {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    if let up = model.upcoming {
                        Text(up.subject).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        Text("\(FocFormat.day(up.date)) at \(SMTime.clock(SMTime.date(up.date))) · \(up.units_done ?? 0) of \(up.units_total ?? 0) units done")
                            .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    } else {
                        Text("No exam coming up").font(.system(size: 16, weight: .semibold))
                        if let last = model.lastExam {
                            Text("Last: \(last.subject) · \(FocFormat.day(last.date)) · \(SMTime.mins(model.studied(last))) studied")
                                .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 12)
                Button("Add exam", action: addExam).buttonStyle(PillButtonStyle())
                if let up = model.upcoming {
                    Button("Study mode · \(FocFormat.examShort(up)) in \(FocFormat.inShort(up.countdown_seconds ?? 0))") { model.studyMode(up) }
                        .buttonStyle(PillButtonStyle()).disabled(model.working)
                }
            }
        }
    }
}
