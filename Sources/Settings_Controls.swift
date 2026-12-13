import SwiftUI

// Building blocks for the Settings screen, laid out like macOS System Settings:
// a section title, then a card of rows; each row is a label, one short line of help, and a control.

/// A black-and-white switch (no system blue): white track with a black knob when on.
struct SettingsSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? Color.white : Color.white.opacity(0.16))
                Circle().fill(configuration.isOn ? Color.black : Color.white)
                    .padding(2.5)
            }
            .frame(width: 38, height: 22)
            .animation(.snappy(duration: 0.18), value: configuration.isOn)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(Text(configuration.isOn ? "On" : "Off"))
    }
}

/// Section: a small title above a card of rows separated by hairlines.
struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.03)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
        }
    }
}

/// Hairline between two rows of a section.
struct SettingsDivider: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1).padding(.leading, 16)
    }
}

/// One row: label and help on the left, the control on the right; optional wide content below.
struct SettingsRow<Control: View, Below: View>: View {
    let label: String
    let help: String
    @ViewBuilder var control: Control
    @ViewBuilder var below: Below

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    Text(help).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                control
            }
            below
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }
}

extension SettingsRow where Below == EmptyView {
    init(label: String, help: String, @ViewBuilder control: () -> Control) {
        self.label = label; self.help = help; self.control = control(); self.below = EmptyView()
    }
}

/// Days stepper with the page's fixed steps (0 = Never).
struct SettingsDaysStepper: View {
    let value: Int
    let label: String
    var onChange: (Int) -> Void
    static let steps = [0, 3, 7, 14, 30, 60, 90]

    /// Same rule as the page: snap to the nearest step, then move one step.
    static func next(from cur: Int, by delta: Int) -> Int {
        var i = 0
        for (j, s) in steps.enumerated() where abs(s - cur) < abs(steps[i] - cur) { i = j }
        return steps[max(0, min(steps.count - 1, i + delta))]
    }

    var body: some View {
        HStack(spacing: 0) {
            stepButton("minus", delta: -1, enabled: value > Self.steps.first!)
            Text(value > 0 ? "\(value) days" : "Never")
                .font(.system(size: 12, weight: .medium)).monospacedDigit()
                .frame(width: 64)
            stepButton("plus", delta: 1, enabled: value < Self.steps.last!)
        }
        .frame(height: 28)
        .background(Capsule().fill(Color.white.opacity(0.1)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(value > 0 ? "\(value) days" : "Never"))
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: onChange(Self.next(from: value, by: 1))
            case .decrement: onChange(Self.next(from: value, by: -1))
            @unknown default: break
            }
        }
    }

    private func stepButton(_ symbol: String, delta: Int, enabled: Bool) -> some View {
        Button { onChange(Self.next(from: value, by: delta)) } label: {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(enabled ? 0.9 : 0.25))
        .disabled(!enabled)
    }
}

/// A plain monochrome text field that saves when you press Return or leave it (like the page's "change").
struct SettingsTextField: View {
    let placeholder: String
    @Binding var text: String
    var onCommit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.white.opacity(0.35)))
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($focused)
            .onSubmit(onCommit)
            .onChange(of: focused) { _, now in if !now { onCommit() } }
            .padding(.horizontal, 12).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(focused ? 0.45 : 0.1)))
            .accessibilityLabel(Text(placeholder))
    }
}
