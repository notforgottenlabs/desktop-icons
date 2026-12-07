// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 stone30513. Part of Desktop Icons; see LICENSE.

import AppKit
import ServiceManagement

/// Start at Login is a small settings file that macOS reads at login (a "launch agent"). Besides starting the app,
/// it tells macOS to start it again if it ever crashes. Quitting from the menu is respected: no restart.
enum LoginItem {
    static let label = "io.github.notforgottenlabs.nf-desktop"
    static var file: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist") }
    static var isOn: Bool { FileManager.default.fileExists(atPath: file.path) || SMAppService.mainApp.status == .enabled }
    /// The build folder is wiped by every rebuild, so only a copy in an Applications folder may be started at login.
    static func isInstalled(_ bundlePath: String) -> Bool { bundlePath.contains("/Applications/") }
    static func agent(program: String) -> [String: Any] {
        ["Label": label, "ProgramArguments": [program], "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false],
         "ProcessType": "Interactive", "LimitLoadToSessionType": "Aqua", "ThrottleInterval": 10]
    }
    static func toggle() {
        let D = Desk.shared
        do {
            if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }   // the older method
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file); return }
            guard isInstalled(Bundle.main.bundlePath), let program = Bundle.main.executablePath else {
                D.fail("Start at Login needs the installed copy",
                       "This copy runs from the build folder, which every rebuild replaces. Run “build.sh install”, open NF Desktop from the Applications folder in your home folder, and turn this on there.")
                return
            }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: agent(program: program), format: .xml, options: 0).write(to: file)
        } catch { D.fail("Could not change the Start at Login setting", error) }
    }
}

/// A borderless, see-through window that sits where Finder draws its Desktop icons: behind every app window.
final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The menu-bar icon: the main Desktop settings in one menu, rebuilt each time it opens so the ticks are current.
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let D = Desk.shared

    override init() {
        super.init()
        let img = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "NF Desktop")
        img?.isTemplate = true
        item.button?.image = img
        if img == nil { item.button?.title = "▦" }
        item.autosaveName = "DesktopIconsStatus"
        item.isVisible = true
        let m = NSMenu()
        m.delegate = self
        item.menu = m
    }

    /// Changes a size setting while keeping every icon in its grid cell.
    private func setSize(_ key: String, _ value: Double) {
        let cells = D.items.map { ($0, D.nearestCell($0.pos, $0.screen)) }
        D.defaults.set(value, forKey: key)
        for (it, c) in cells {
            let g = D.gridCounts(it.screen)
            it.pos = D.cellOrigin(min(c.0, g.cols - 1), min(c.1, g.rows - 1), it.screen)
        }
        if D.stacksOn { D.layout() }
        D.savePositions(); D.loadThumbnails(); D.redraw()
        ViewOptions.shared.sync()
    }
    private func toggle(_ key: String, then: (() -> Void)? = nil) -> () -> Void {
        return { [D] in
            D.defaults.set(!D.defaults.bool(forKey: key), forKey: key)
            ViewOptions.shared.sync()
            if let then = then { then() } else { D.reload() }
        }
    }
    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let s = NSMenu()
        items.forEach { s.addItem($0) }
        mi.submenu = s
        return mi
    }
    private func ticked(_ title: String, _ on: Bool, _ run: @escaping () -> Void) -> NSMenuItem {
        let mi = ClosureItem(title, run)
        mi.state = on ? .on : .off
        return mi
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let d = D.defaults
        m.addItem(submenu("Icon Size", [("Small", 48.0), ("Medium", 64.0), ("Large", 96.0), ("Extra Large", 128.0)].map { name, v in
            ticked(name, D.iconSize == CGFloat(v)) { self.setSize("iconSize", v) }
        }))
        m.addItem(submenu("Text Size", [10.0, 11, 12, 13, 14, 16].map { v in
            ticked("\(Int(v))", D.textSize == CGFloat(v)) { self.setSize("textSize", v) }
        }))
        m.addItem(submenu("Grid Spacing", [("Tight", 0.85), ("Normal", 1.0), ("Wide", 1.3)].map { name, v in
            ticked(name, abs(D.gridSpacing - CGFloat(v)) < 0.01) { self.setSize("gridSpacing", v) }
        }))
        m.addItem(.separator())
        m.addItem(submenu("Sort By", SortMode.allCases.map { mode in
            ticked(mode.title, D.sortBy == mode) {
                d.set(mode.rawValue, forKey: "sortBy")
                if mode != .none { self.D.arrange(mode) }
                ViewOptions.shared.sync()
            }
        }))
        m.addItem(ticked("Snap to Grid", D.snapToGrid, toggle("snapToGrid") { if self.D.snapToGrid { self.D.cleanUp() } }))
        m.addItem(ClosureItem("Clean Up") { self.D.cleanUp() })
        m.addItem(.separator())
        m.addItem(ticked("Use Stacks", D.stacksOn, toggle("useStacks")))
        m.addItem(submenu("Group Stacks By", StackMode.allCases.map { mode in
            ticked(mode.title, D.stackBy == mode) { d.set(mode.rawValue, forKey: "stackBy"); self.D.expandedStacks = []; self.D.reload(); ViewOptions.shared.sync() }
        }))
        m.addItem(.separator())
        m.addItem(ticked("Show Trash", d.bool(forKey: "showTrash"), toggle("showTrash")))
        m.addItem(ticked("Show Icon Previews", d.bool(forKey: "showPreviews"), toggle("showPreviews")))
        m.addItem(submenu("Show Disks", [
            ticked("Hard Disks", d.bool(forKey: "showHardDisks"), toggle("showHardDisks")),
            ticked("External Disks", d.bool(forKey: "showExternalDisks"), toggle("showExternalDisks")),
            ticked("Connected Servers", d.bool(forKey: "showServers"), toggle("showServers")),
        ]))
        m.addItem(ticked("Let Clicks Through Empty Desktop", D.passClicks, toggle("passClicks") {
            (NSApp.delegate as? AppDelegate)?.buildWindows(force: true)
        }))
        m.addItem(.separator())
        m.addItem(ClosureItem("All View Options…") { ViewOptions.shared.show() })
        m.addItem(ClosureItem("Open Desktop in \(D.fileBrowserName)") {
            if let b = self.D.fileBrowserURL { self.D.open([self.D.desktopURL], with: b) }
        })
        m.addItem(.separator())
        m.addItem(ticked("Show on Every Desktop (appears late after a swipe)", d.bool(forKey: "allDesktops"), toggle("allDesktops") {
            (NSApp.delegate as? AppDelegate)?.buildWindows()
        }))
        m.addItem(ticked("Show in Dock (adds top-left menus)", d.bool(forKey: "showInDock")) {
            let on = !d.bool(forKey: "showInDock")
            d.set(on, forKey: "showInDock")
            NSApp.setActivationPolicy(on ? .regular : .accessory)
            (NSApp.delegate as? AppDelegate)?.buildMainMenu()
            if on { NSApp.activate(ignoringOtherApps: true) }
        })
        m.addItem(ticked("Start at Login", LoginItem.isOn) { LoginItem.toggle() })
        m.addItem(ClosureItem("About NF Desktop") {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.orderFrontStandardAboutPanel(options: [.credits: NSAttributedString(
                string: "NF Desktop: Desktop icons whose names wrap onto several lines.\n\nA fork of Desktop Icons by stone30513 (https://github.com/stone30513/desktop-icons).\n\nThis program comes with no warranty. You may share and change it under the GNU General Public License, version 3.\n\nSource: https://github.com/notforgottenlabs/desktop-icons",
                attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor])])
        })
        m.addItem(ClosureItem("Quit NF Desktop") { NSApp.terminate(nil) })
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var windows: [DesktopWindow] = []
    var statusMenu: StatusMenu?
    let D = Desk.shared

    func applicationDidFinishLaunching(_ note: Notification) {
        statusMenu = StatusMenu()
        // Lets the Services other apps offer for files appear on the right-click menu of an icon.
        NSApp.registerServicesMenuSendTypes([.fileURL, .string, NSPasteboard.PasteboardType("NSFilenamesPboardType")], returnTypes: [])
        buildMainMenu()
        buildWindows()
        D.startWatching()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.buildWindows()
        }
        // Brings forward only a window already on the Space just shown. Ordering front a window that lives on
        // another Space makes macOS switch to that Space, so a window attached to a full-screen app's Space
        // would pull every switch to the Desktop back to that app.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.windows.filter { $0.isOnActiveSpace }.forEach { $0.orderFront(nil) }
        }
    }

    /// One window per screen. Rebuilt when a display is added, removed or resized, or when click handling changes.
    /// When only a screen's size changed (Dock resized, display woke), the existing windows are resized in place:
    /// a new window would attach to whatever is in front, which may be a full-screen app.
    func buildWindows(force: Bool = false) {
        let behavior: NSWindow.CollectionBehavior = D.defaults.bool(forKey: "allDesktops")
            ? [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            : [.stationary, .ignoresCycle, .fullScreenNone]
        let screens = NSScreen.screens
        if !force, !windows.isEmpty {
            // A monitor was unplugged: drop its window. One was plugged in: add a window for it alone.
            // The windows of the screens that stayed are never re-made.
            while windows.count > screens.count { windows.removeLast().orderOut(nil); D.views.removeLast() }
            for (w, s) in zip(windows, screens) {
                if w.collectionBehavior != behavior { w.collectionBehavior = behavior }
                if w.frame != s.frame { w.setFrame(s.frame, display: true) }
            }
        } else {
            windows.forEach { $0.orderOut(nil) }
            windows = []
            D.views = []
        }
        for (i, screen) in screens.enumerated() where i >= windows.count {
            let w = DesktopWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)))
            // fullScreenAuxiliary keeps the window present on full-screen Spaces too (hidden behind the full-screen app),
            // so macOS has nothing to bring back after a swipe to the Desktop.
            // A window that joins every desktop is held back by macOS until a swipe finishes (about a second).
            // Left on the one desktop it was opened on, it is part of that desktop and slides in with it.
            w.collectionBehavior = behavior
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.isReleasedWhenClosed = false
            w.isExcludedFromWindowsMenu = true
            w.animationBehavior = .none
            // Set explicitly, a see-through window takes clicks everywhere (needed to drag-select and to right-click
            // the bare Desktop). Left alone, clicks on empty areas fall through to whatever is underneath.
            if !D.passClicks { w.ignoresMouseEvents = false }
            let v = DesktopView(index: i, frame: CGRect(origin: .zero, size: screen.frame.size))
            v.autoresizingMask = [.width, .height]
            w.contentView = v
            w.setFrame(screen.frame, display: false)
            w.orderFront(nil)
            windows.append(w)
            D.views.append(v)
        }
        D.reload()
    }

    /// The top-left menus shown when the Desktop is clicked, as Finder shows its own.
    func buildMainMenu() {
        let main = NSMenu()
        func top(_ title: String, _ menu: NSMenu) { let mi = NSMenuItem(title: title, action: nil, keyEquivalent: ""); mi.submenu = menu; main.addItem(mi) }
        func sel() -> [Item] { Desk.shared.selectedItems }

        let appMenu = NSMenu(title: "NF Desktop")
        appMenu.addItem(ClosureItem("Settings…", key: ",") { ViewOptions.shared.show() })
        appMenu.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        services.submenu = NSMenu(title: "Services")
        NSApp.servicesMenu = services.submenu
        appMenu.addItem(services)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: ""))
        appMenu.addItem(NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        // In background mode the top-left menus belong to another app, so Command-Q must not quit this one.
        // Quit is on the menu-bar icon; the shortcut works only in Dock mode, where this menu is on screen.
        appMenu.addItem(NSMenuItem(title: "Quit NF Desktop", action: #selector(NSApplication.terminate(_:)),
                                   keyEquivalent: D.defaults.bool(forKey: "showInDock") ? "q" : ""))
        top("NF Desktop", appMenu)

        let file = NSMenu(title: "File")
        file.addItem(ClosureItem("New Folder") { Desk.shared.newFolder() })
        file.addItem(ClosureItem("Open") { Desk.shared.open(sel()) })
        file.addItem(ClosureItem("Show in \(D.fileBrowserName)") { Desk.shared.revealInBrowser(sel()) })
        file.addItem(.separator())
        file.addItem(ClosureItem("Get Info") { InfoPanel.show(sel().isEmpty ? nil : sel()) })
        file.addItem(ClosureItem("Duplicate") { Desk.shared.duplicate(sel()) })
        file.addItem(ClosureItem("Make Alias") { Desk.shared.makeAlias(sel().filter { !$0.isSpecial }) })
        file.addItem(ClosureItem("Compress") { Desk.shared.compress(sel()) })
        file.addItem(.separator())
        file.addItem(ClosureItem("Move to Trash") { Desk.shared.trash(sel().filter { !$0.isSpecial }.map(\.url)) })
        file.addItem(ClosureItem("Eject") { Desk.shared.eject(sel()) })
        top("File", file)

        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        top("Edit", edit)

        // The View menu is the same list as the menu-bar icon's, filled in each time it opens.
        let view = NSMenu(title: "View")
        view.delegate = statusMenu
        top("View", view)
        NSApp.mainMenu = main
    }

    /// Clicking the Dock icon opens the settings panel, since the app has no ordinary window to show.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        ViewOptions.shared.show()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

// MARK: start

if CommandLine.arguments.contains("--stress") { runStress() }

if CommandLine.arguments.contains("--selftest") {
    // Checks the parts that need no screen: listing the Desktop, the grid, and finding the file browser.
    let D = Desk.shared
    D.areaOverride = CGRect(x: 8, y: 33, width: 1424, height: 780)
    D.persist = false
    D.volumesInline = true
    D.files = D.listDesktop()
    D.rebuild()
    let g = D.gridCounts(0)
    print("desktop folder: \(D.desktopURL.path)")
    print("items listed: \(D.items.count) (\(D.items.filter(\.isVolume).count) disks, \(D.items.filter { $0.isFolderLike && !$0.isSpecial }.count) folders, Trash icon \(D.items.contains(where: \.isTrash) ? (D.trashFull ? "full" : "empty") : "off"))")
    print("grid: \(g.cols) columns x \(g.rows) rows, cell \(Int(D.cellSize.width))x\(Int(D.cellSize.height))")
    let cells = Set(D.items.map { let c = D.nearestCell($0.pos, 0); return "\(c.0):\(c.1)" })
    print("distinct cells used: \(cells.count) of \(D.items.count) items")
    print("first cell origin: \(D.cellOrigin(0, 0, 0)), nearest cell to it: \(D.nearestCell(D.cellOrigin(0, 0, 0), 0))")
    print("round trip cell 3,2: \(D.nearestCell(D.cellOrigin(3, 2, 0), 0))")
    print("folders open in: \(D.fileBrowserURL?.path ?? "NOT FOUND") (\(D.fileBrowserName))")
    print("free name for 'untitled folder': \(D.freeURL(in: D.desktopURL, name: "untitled folder").lastPathComponent)")
    for it in D.sorted(D.items, by: .name).prefix(8) { print("  \(it.isFolderLike ? "[folder]" : "[file]  ") \(it.name)  kind=\(it.kind) pos=\(Int(it.pos.x)),\(Int(it.pos.y))") }
    exit(0)
}

if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
       // Only the later of two copies gives way, so two started at the same instant cannot both quit.
       let me = ProcessInfo.processInfo.processIdentifier
       return $0.processIdentifier != me && $0.processIdentifier < me
   }) {
    exit(0)   // already running
}

// A plain "stop" request (pkill, log out) is treated as an ordinary Quit, so macOS does not take it for a crash and restart the app.
signal(SIGTERM, SIG_IGN)
let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termSource.setEventHandler { NSApp.terminate(nil) }
termSource.resume()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Background by default: no Dock icon and not counted as an open app. The Dock mode is a setting.
app.setActivationPolicy(UserDefaults.standard.bool(forKey: "showInDock") ? .regular : .accessory)
app.run()
