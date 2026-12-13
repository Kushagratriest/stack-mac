import SwiftUI

/// Settings. Same settings and same saving as the page's Settings view:
/// sorter/clean-up values go to `settings` {values: {...}}, the Focus shortcuts to `focus` {op: "settings"}.
struct SettingsScreen: View {
    static let isReady = true
    @StateObject private var model = SettingsModel()
    var body: some View {
        SettingsContent(model: model)
            .task { await model.load() }
    }
}

/// The sorter settings exactly as `state` returns them.
struct SorterSettings: Decodable, Equatable {
    var paused: Bool
    var ask: Bool
    var identical_copies: Bool
    var installer_days: Int
    var extracted_archive_days: Int
    var college: Bool
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published var sorter: SorterSettings?
    @Published var shortcutOn = ""
    @Published var shortcutOff = ""
    @Published var loadError: String?
    @Published var saveError: String?
    @Published var notice: String?
    private var savedShortcuts: [String: String] = [:]
    private var noticeTask: Task<Void, Never>?

    /// `sorterOnly` reloads just the sorter values (after saving one), leaving the shortcut fields alone.
    func load(sorterOnly: Bool = false) async {
        do {
            let state = try await StackAPI.shared.call("state")
            guard let raw = state["settings"] else { throw StackAPI.Failure(errorDescription: "Stack's engine sent no settings.") }
            sorter = try JSONDecoder().decode(SorterSettings.self, from: JSONSerialization.data(withJSONObject: raw))
            loadError = nil
            if sorterOnly { return }
            let focus = try await StackAPI.shared.call("focus", ["op": "state"])
            let fs = focus["settings"] as? [String: Any] ?? [:]
            shortcutOn = fs["shortcut_on"] as? String ?? ""
            shortcutOff = fs["shortcut_off"] as? String ?? ""
            savedShortcuts = ["shortcut_on": shortcutOn, "shortcut_off": shortcutOff]
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Saves one sorter/clean-up value the way the page does: `settings` {values: {key: value}}.
    func set(_ key: String, _ value: Any, edit: (inout SorterSettings) -> Void, notice: String? = nil) {
        guard var s = sorter else { return }
        let before = s
        edit(&s)
        sorter = s
        Task {
            do {
                let r = try await StackAPI.shared.call("settings", ["values": [key: value]])
                let msg = r["message"] as? String ?? ""
                if msg != "Saved." { throw StackAPI.Failure(errorDescription: msg.isEmpty ? "Couldn't save that setting." : msg) }
                saveError = nil
                StackAPI.shared.changed()
                if let notice { show(notice) }
                await load(sorterOnly: true)
            } catch {
                sorter = before
                saveError = error.localizedDescription
            }
        }
    }

    /// Saves a Focus shortcut name (trimmed), only when it changed: `focus` {op: "settings", args: {key: name}}.
    func saveShortcut(_ key: String) {
        let value = (key == "shortcut_on" ? shortcutOn : shortcutOff).trimmingCharacters(in: .whitespacesAndNewlines)
        guard savedShortcuts[key] != value else { return }
        Task {
            do {
                let r = try await StackAPI.shared.call("focus", ["op": "settings", "args": [key: value]])
                let msg = r["message"] as? String ?? ""
                if !msg.isEmpty { throw StackAPI.Failure(errorDescription: msg) }
                let fs = r["settings"] as? [String: Any] ?? [:]
                let saved = fs[key] as? String ?? value
                savedShortcuts[key] = saved
                if key == "shortcut_on" { shortcutOn = saved } else { shortcutOff = saved }
                saveError = nil
                StackAPI.shared.changed()
                show("Saved")
            } catch {
                saveError = error.localizedDescription
            }
        }
    }

    func openRulesFile() {
        Task {
            do { _ = try await StackAPI.shared.call("open_config") } catch { saveError = error.localizedDescription }
        }
    }

    private func show(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(3.2))
            if !Task.isCancelled { notice = nil }
        }
    }
}

struct SettingsContent: View {
    @ObservedObject var model: SettingsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Text("Settings").font(.system(size: 26, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    if let err = model.saveError { errorLine(err) { model.saveError = nil } }
                    if let s = model.sorter {
                        sections(s)
                    } else if let err = model.loadError {
                        errorLine(err, action: "Try again") { Task { await model.load() } }
                    } else {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 28).padding(.top, 56).padding(.bottom, 40)
            }
            if let n = model.notice {
                Text(n).font(.system(size: 13, weight: .medium)).foregroundStyle(.black)
                    .padding(.horizontal, 16).frame(height: 32)
                    .background(Capsule().fill(Color.white))
                    .padding(.bottom, 24)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: model.notice)
    }

    @ViewBuilder private func sections(_ s: SorterSettings) -> some View {
        SettingsSection(title: "Focus") {
            SettingsRow(label: "Quiet macOS while focusing",
                        help: "Two Shortcuts with “Set Focus”, one on and one off. iPhone follows if sharing is on.") {
                EmptyView()
            } below: {
                HStack(spacing: 8) {
                    SettingsTextField(placeholder: "Shortcut that turns Focus on", text: $model.shortcutOn) { model.saveShortcut("shortcut_on") }
                    SettingsTextField(placeholder: "…and off", text: $model.shortcutOff) { model.saveShortcut("shortcut_off") }
                }
            }
        }

        SettingsSection(title: "Sorter") {
            SettingsRow(label: "Sort automatically", help: "Files are sorted as soon as they finish downloading.") {
                toggle("Sort automatically", !s.paused) { on in
                    model.set("paused", !on, edit: { $0.paused = !on },
                              notice: on ? "Automatic sorting is on" : "Paused — nothing will be moved")
                }
            }
            SettingsDivider()
            SettingsRow(label: "Learn college subjects", help: "File new documents into their subject folder in ~/Clg.") {
                toggle("Learn college subjects", s.college) { on in model.set("college", on, edit: { $0.college = on }) }
            }
            SettingsDivider()
            SettingsRow(label: "Rules file", help: "Project rules, college keywords and filename patterns.") {
                Button("Open") { model.openRulesFile() }.buttonStyle(PillButtonStyle())
                    .accessibilityLabel(Text("Open rules file"))
            }
        }

        SettingsSection(title: "Clean-up suggestions") {
            SettingsRow(label: "Ask me once a day", help: "A small dialog when something could go. Nothing is removed without you.") {
                toggle("Ask me once a day", s.ask) { on in model.set("ask", on, edit: { $0.ask = on }) }
            }
            SettingsDivider()
            SettingsRow(label: "Suggest exact duplicates", help: "Only identical contents; the same name alone never counts.") {
                toggle("Suggest exact duplicates", s.identical_copies) { on in
                    model.set("identical_copies", on, edit: { $0.identical_copies = on })
                }
            }
            SettingsDivider()
            SettingsRow(label: "Old installers", help: ".dmg and .pkg files you haven't touched for this long.") {
                SettingsDaysStepper(value: s.installer_days, label: "Old installers") { v in
                    model.set("installer_days", v, edit: { $0.installer_days = v })
                }
            }
            SettingsDivider()
            SettingsRow(label: "Unzipped archives", help: "Zips whose folder is already extracted, after this long.") {
                SettingsDaysStepper(value: s.extracted_archive_days, label: "Unzipped archives") { v in
                    model.set("extracted_archive_days", v, edit: { $0.extracted_archive_days = v })
                }
            }
        }
    }

    private func toggle(_ label: String, _ isOn: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(label, isOn: Binding(get: { isOn }, set: set))
            .toggleStyle(SettingsSwitchStyle())
            .labelsHidden()
            .accessibilityLabel(Text(label))
    }

    private func errorLine(_ text: String, action: String = "Dismiss", _ run: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 13))
            Text(text).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
            Button(action, action: run).buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.25)))
    }
}
