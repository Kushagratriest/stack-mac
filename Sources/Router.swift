import SwiftUI

/// Which page the sidebar is on (study, todo, claude, organizer, ...), and which way the move went:
/// a page further down the sidebar comes up from below, one further up comes down from above.
final class RouteModel: ObservableObject {
    static let order = ["study", "todo", "claude", "chats", "organizer", "overview", "review", "tidy", "activity", "try", "settings"]
    @Published private(set) var route = "study"
    private(set) var direction: CGFloat = 1
    func go(_ r: String) {
        guard r != route else { return }
        let a = Self.order.firstIndex(of: route) ?? 0, b = Self.order.firstIndex(of: r) ?? 0
        direction = b >= a ? 1 : -1
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if Chrome.shared.immersive { Chrome.shared.immersive = false }
        withAnimation(reduce ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.86)) { route = r }
    }
}

/// Where screens start: right of the 220pt sidebar (inset 8) plus a gap. The hosting view itself is full width.
enum StackLayout { static let pageX: CGFloat = 236 }

/// Immersive: a screen (the open Claude chat) asks for the main sidebar to step aside so its own list
/// can take that place. AppDelegate slides the sidebar out and widens the screens; any page switch ends it.
final class Chrome: ObservableObject {
    static let shared = Chrome()
    @Published var immersive = false
}

/// Is the window on screen? Clocks and running lights stop when nobody can see them (battery).
final class WindowVisibility: ObservableObject {
    static let shared = WindowVisibility()
    @Published var visible = true
}

/// The native screens. A page moves from the web page to SwiftUI by filling in its Screen_*.swift
/// file and setting its `isReady` to true; nothing else needs to change. Until then the web page shows it.
enum NativeScreens {
    static func isNative(_ route: String, study: StudyStore) -> Bool {
        switch route {
        case "study": return study.exam != nil || FocusScreen.isReady
        case "todo": return TodoScreen.isReady
        case "claude": return ClaudeScreen.isReady
        case "chats": return ChatsScreen.isReady
        case "organizer": return OrganizerScreen.isReady
        case "overview": return SummaryScreen.isReady
        case "review": return ReviewScreen.isReady
        case "tidy": return TidyScreen.isReady
        case "activity": return ActivityScreen.isReady
        case "try": return TryNameScreen.isReady
        case "settings": return SettingsScreen.isReady
        default: return false
        }
    }
}

struct NativeRoot: View {
    @ObservedObject var nav: RouteModel
    @ObservedObject var study: StudyStore

    var body: some View {
        let d = nav.direction
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let move: AnyTransition = reduce ? .opacity : .asymmetric(
            insertion: .offset(y: 36 * d).combined(with: .scale(scale: 0.985, anchor: d > 0 ? .bottom : .top)).combined(with: .opacity),
            removal: .offset(y: -18 * d).combined(with: .opacity).animation(.easeOut(duration: 0.12)))   // old page clears first
        ZStack {
            Group {
            switch nav.route {
            case "study": if study.exam != nil { StudyModeView(store: study) } else { FocusScreen() }
            case "todo": TodoScreen()
            case "claude": ClaudeScreen()
            case "chats": ChatsScreen()
            case "organizer": OrganizerScreen()
            case "overview": SummaryScreen()
            case "review": ReviewScreen()
            case "tidy": TidyScreen()
            case "activity": ActivityScreen()
            case "try": TryNameScreen()
            case "settings": SettingsScreen()
            default: EmptyView()
            }
            }
            .id(nav.route)
            .transition(move)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.55).ignoresSafeArea())   // one backdrop for every native page
        .padding(.leading, StackLayout.pageX)                      // the sidebar sits over the first 236pt
        .tint(.white)                                             // carets, focus rings: no system blue
        .preferredColorScheme(.dark)
    }
}
