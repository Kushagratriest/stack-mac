import Cocoa
import SwiftUI
import UserNotifications
import Carbon
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate,
                         @preconcurrency UNUserNotificationCenterDelegate {
    private var window: NSWindow!
    private var server: Process?
    private var buffer = ""
    private let miniTimer = MiniTimer()
    private var chatCount: AnyCancellable?
    private var captureKey: HotKey?

    private let sidebarInset: CGFloat = 0
    private let sidebarWidth: CGFloat = 220
    private var sidebar: Sidebar!
    private let studyStore = StudyStore()
    private let nav = RouteModel()
    private var studyHost: NSHostingView<NativeRoot>!
    private var route: String { nav.route }
    private let titleHeight: CGFloat = 48
    private var chromeWatch: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Stack"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.minSize = NSSize(width: 820, height: 500)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("DownloadsSorterMain")

        let container = NSView(frame: window.contentLayoutRect)
        container.autoresizesSubviews = true
        window.contentView = container
        let bounds = container.bounds

        // 1. The whole window: a blur of whatever is behind it
        let backdrop = NSVisualEffectView(frame: bounds)
        backdrop.material = .underWindowBackground
        backdrop.blendingMode = .behindWindow
        backdrop.state = .followsWindowActiveState
        backdrop.autoresizingMask = [.width, .height]
        container.addSubview(backdrop)

        // 2. Native floating Liquid Glass sidebar (macOS 26 style: inset, rounded, window buttons inside it)
        let inset: CGFloat = 8
        sidebar = Sidebar(frame: NSRect(x: inset, y: inset, width: sidebarWidth, height: bounds.height - inset * 2))
        sidebar.view.autoresizingMask = [.height]
        sidebar.onSelect = { [weak self] id in self?.show(id) }
        container.addSubview(sidebar.view)

        // 3. The screens (SwiftUI, Router.swift)
        let pageX = sidebarWidth + 16
        studyHost = NSHostingView(rootView: NativeRoot(nav: nav, study: studyStore))
        studyHost.frame = bounds          // full width, under the sidebar; screens start at StackLayout.pageX (never resized: that relaid out everything)
        studyHost.autoresizingMask = [.width, .height]
        studyHost.appearance = NSAppearance(named: .darkAqua)
        container.addSubview(studyHost, positioned: .below, relativeTo: sidebar.view)
        studyStore.send = { op, args in AppCore.shared.studyAction(op, args) }

        // 4. Draggable title area on top (screens keep this strip free of controls)
        let strip = DragStrip(frame: NSRect(x: 0, y: bounds.height - titleHeight,
                                            width: bounds.width, height: titleHeight))
        strip.autoresizingMask = [.width, .minYMargin]
        container.addSubview(strip)

        // `--quiet-start` (reinstalls): start in the background, island only; the Dock icon brings the window.
        if !ProcessInfo.processInfo.arguments.contains("--quiet-start") {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            WindowVisibility.shared.visible = false          // never shown: no occlusion change will say so
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let v = self.window.occlusionState.contains(.visible)
                if WindowVisibility.shared.visible != v { WindowVisibility.shared.visible = v }
            }
        }
        UNUserNotificationCenter.current().delegate = self
        wireIsland()
        wireCore()
        chromeWatch = Chrome.shared.$immersive.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] on in
            MainActor.assumeIsolated { self?.setImmersive(on) }
        }
        startServer()
    }

    private func startServer() {
        let p = Process()
        guard let python = Self.python3() else {
            showError("Stack needs Python 3. Install it from python.org or with Homebrew, then open Stack again.")
            return
        }
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = ["-I", NSHomeDirectory() + "/.local/bin/sorter_app.py"]
        var env = ProcessInfo.processInfo.environment
        env["DS_NATIVE"] = "1"
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            let chunk = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async {
                guard let self else { return }
                self.buffer += chunk
                guard let line = self.buffer.split(separator: "\n").first(where: { $0.hasPrefix("http://127.0.0.1:") }),
                      let url = URL(string: String(line)) else { return }
                handle.readabilityHandler = nil
                StackAPI.shared.configure(from: url)
                StackAPI.shared.onGo = { [weak self] route in self?.show(route) }
                // other local tools (Claude, scripts) can open a page: post "com.user.stack.go" with the page id
                DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.user.stack.go"), object: nil, queue: .main) { n in
                    if let route = n.object as? String { StackAPI.shared.go(route) }
                }
                StackAPI.shared.onChange = { AppCore.shared.refreshNow() }
                AppCore.shared.start()
                self.show(self.nav.route)
            }
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self, self.server === proc else { return }
                self.showError("The sorter's helper stopped (exit code \(proc.terminationStatus)).")
            }
        }
        do {
            try p.run()
            server = p
        } catch {
            showError("Couldn't start the sorter: \(error.localizedDescription)")
        }
    }

    /// Python 3, wherever it's installed: $STACK_PYTHON first, then Homebrew (Apple silicon, Intel),
    /// python.org, and the system one.
    private static func python3() -> String? {
        let env = ProcessInfo.processInfo.environment["STACK_PYTHON"].map { [$0] } ?? []
        let known = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3",
                     "/Library/Frameworks/Python.framework/Versions/Current/bin/python3", "/usr/bin/python3"]
        return (env + known).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Stack"
        alert.informativeText = message
        alert.runModal()
        NSApp.terminate(nil)
    }

    // Closing the window keeps Stack running (so the menu bar timer and reminders keep going);
    // clicking the Dock icon brings the window back. ⌘Q quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { window.makeKeyAndOrderFront(nil) }
        return true
    }

    // MARK: Pages, island and the app's loop (AppCore)

    /// Shows a page: the sidebar highlight and the screen.
    private func show(_ route: String) {
        let r = route.isEmpty ? "study" : route
        nav.go(r)
        sidebar?.select(r, notify: false)
    }

    /// The main sidebar fades and slides out while a screen is immersive (the open Claude chat puts its own
    /// list in that spot). Only the sidebar's layer animates; the screens don't move or resize.
    private func setImmersive(_ on: Bool) {
        guard let side = sidebar?.view else { return }
        let inset: CGFloat = 8
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !on { side.isHidden = false }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = reduce ? 0.12 : 0.24
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            var g = side.frame
            g.origin.x = on && !reduce ? inset - 30 : inset
            side.animator().frame = g
            side.animator().alphaValue = on ? 0 : 1
        }, completionHandler: {
            MainActor.assumeIsolated { if Chrome.shared.immersive { side.isHidden = true } }
        })
    }

    private func bringToFront() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func wireIsland() {
        miniTimer.onFinish = { AppCore.shared.finishTimer() }
        miniTimer.onParse = { text, done in done(AppCore.shared.captureChips(text)) }
        miniTimer.onAdd = { text, done in done(AppCore.shared.captureAdd(text)) }
        miniTimer.onToggle = { AppCore.shared.toggleTimer() }
        miniTimer.onOpen = { [weak self] in self?.bringToFront(); self?.show("study") }
        miniTimer.onOpenChat = { [weak self] id in                       // a Claude chat from the island: open it in Stack
            self?.bringToFront(); self?.show("claude")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.user.stack.chat"), object: "id:\(id)",
                                                                             userInfo: nil, deliverImmediately: true)
            }
        }
        // Chats: start syncing, show new messages in the island, keep the sidebar's unread count current
        let chats = ChatStore.shared
        chats.onIncoming = { [weak self] room, m in
            self?.miniTimer.showChat(from: m.author, room: room.id, roomTitle: room.isDirect ? nil : room.title(me: chats.me),
                                     text: m.body.isEmpty ? "📎 \(m.file_name ?? "a file")" : m.body)
        }
        miniTimer.onOpenTeamChat = { [weak self] room in
            self?.bringToFront(); self?.show("chats"); chats.openRoom = room; chats.markRead(room)
        }
        chatCount = chats.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { let n = chats.totalUnread; self?.sidebar?.setCount("chats", n > 0 ? "\(n)" : "") }
        }
        chats.start()
        miniTimer.onMusic = { action in Task { await AppCore.shared.loadMusic(action) } }
        miniTimer.onSongChanged = { Task { await AppCore.shared.loadMusic() } }
        // ⌥Space: quick capture from anywhere
        captureKey = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)) { [weak self] in
            self?.miniTimer.openCapture()
        }
        if captureKey == nil { NSLog("Stack: ⌥Space is taken by another app; quick capture is off") }
    }

    private func wireCore() {
        let core = AppCore.shared
        core.study = studyStore
        core.onTimer = { [weak self] t in
            guard let self else { return }
            self.miniTimer.countUpStart = t.countUpStart
            self.miniTimer.update(running: t.running, remaining: t.remaining, length: t.length, finished: t.finished,
                                  mode: t.mode, title: t.title, next: t.next, meta: t.meta)
        }
        core.onCounts = { [weak self] counts, foot, footOn in
            self?.sidebar?.update(counts: counts, foot: foot, footOn: footOn, route: self?.nav.route)
        }
        core.onStudyMode = { [weak self] on, title, detail, announce in
            self?.sidebar?.setStudyMode(on)
            if announce { self?.miniTimer.showBanner(on ? "Study mode · \(title)" : "Study mode off", detail, kind: "info") }
        }
        core.onBanner = { [weak self] title, body, kind in self?.miniTimer.showBanner(title, body, kind: kind) }
        core.onClaude = { [weak self] working in self?.miniTimer.updateClaude(working) }
        core.onClaudeAlert = { [weak self] name, said, needsYou, chat in self?.miniTimer.showClaude(name, said, needsYou: needsYou, chat: chat) }
        core.onMusic = { [weak self] name, artist, playing, art, position, duration in
            self?.miniTimer.updateMusic(name: name, artist: artist, playing: playing, art: art, position: position, duration: duration)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        let s = server
        server = nil          // so the termination handler doesn't show an error
        s?.terminate()
    }

    // MARK: Dock menu (right-click the Dock icon)

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        for (title, action) in [("Organizer", "organizer"), ("Focus", "study"), ("To-do", "todo"),
                                ("Start Focus…", "focusStart"), ("Sort Downloads Now", "sort")] {
            let item = NSMenuItem(title: title, action: #selector(dockItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let downloads = NSMenuItem(title: "Open Downloads Folder", action: #selector(dockItem(_:)), keyEquivalent: "")
        downloads.target = self
        downloads.representedObject = "downloads"
        menu.addItem(downloads)
        return menu
    }

    @objc private func dockItem(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? String else { return }
        bringToFront()
        switch action {
        case "focusStart": show("study"); AppCore.shared.startFocus()
        case "sort": AppCore.shared.sortNow()
        case "downloads": Task { _ = try? await StackAPI.shared.call("open_downloads") }
        default: show(action)
        }
    }

    // MARK: Notifications (AppCore schedules them; macOS shows them even when Stack is in the background)

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async {
            self.bringToFront()
            self.show("study")
        }
        completionHandler()
    }

    // MARK: Menus

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Stack",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Stack", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Stack", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let viewItem = NSMenuItem()
        let view = NSMenu(title: "View")
        for (title, key, action) in [("Organizer", "1", "organizer"), ("Focus", "2", "study"),
                                     ("To-do", "3", "todo"), ("Activity", "4", "activity")] {
            let item = NSMenuItem(title: title, action: #selector(dockItem(_:)), keyEquivalent: key)
            item.target = self
            item.representedObject = action
            view.addItem(item)
        }
        view.addItem(.separator())
        view.addItem(withTitle: "Reload", action: #selector(reload), keyEquivalent: "r")
        viewItem.submenu = view
        main.addItem(viewItem)

        let winItem = NSMenuItem()
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let ft = NSMenuItem(title: "Floating Timer", action: #selector(toggleFloating), keyEquivalent: "t")
        ft.keyEquivalentModifierMask = [.command, .shift]
        ft.target = self
        win.addItem(ft)
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = win
        main.addItem(winItem)
        NSApp.windowsMenu = win

        NSApp.mainMenu = main
    }

    @objc private func reload() { AppCore.shared.refreshNow(); StackAPI.shared.changed() }

    @objc private func toggleFloating() {
        miniTimer.enabled.toggle()
    }
}
