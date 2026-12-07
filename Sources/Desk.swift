// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 stone30513. Part of Desktop Icons; see LICENSE.

import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// One icon on the Desktop: a file or folder in ~/Desktop, or a mounted disk.
final class Item {
    let url: URL
    let isVolume: Bool
    var name: String
    var isDir = false
    var isPackage = false
    var isApp = false
    var label = 0
    var kind = ""
    var size: Int64 = 0
    var modified = Date.distantPast
    var created = Date.distantPast
    var screen = 0
    var pos = CGPoint.zero        // top-left of the item's cell, in view coordinates
    var placed = false
    var icon: NSImage
    var thumbStamp: Date?
    var thumbSide: CGFloat = 0
    var isTrash = false           // the Trash icon
    var isAlias = false           // drawn with the small arrow
    var cloud = 0                 // iCloud: 0 nothing to show, 1 not downloaded, 2 downloading, 3 uploading
    var type: UTType?
    var tags: [String] = []
    var isStack = false           // a pile of files (Stacks); `members` are the files in it
    var members: [Item] = []
    var expanded = false

    var key: String { isStack ? "stack:" + name : isTrash ? "trash:" : isVolume ? "vol:" + url.path : url.lastPathComponent }
    /// True when double-clicking should hand the item to the file browser.
    var isFolderLike: Bool { isVolume || isTrash || (isDir && !isPackage) }
    /// A disk, the Trash or a stack: not a file, so it is never renamed, copied, trashed or tagged.
    var isSpecial: Bool { isVolume || isTrash || isStack }

    /// A stack. It stands for its files and has no file of its own.
    init(stack title: String, members: [Item]) {
        url = members[0].url
        isVolume = false
        name = title
        icon = members[0].icon
        isStack = true
        self.members = members
    }

    init(url: URL, isVolume: Bool) {
        self.url = url
        self.isVolume = isVolume
        let fm = FileManager.default
        name = fm.displayName(atPath: url.path)
        icon = NSWorkspace.shared.icon(forFile: url.path)
        var d: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &d) { isDir = d.boolValue }
        let keys: Set<URLResourceKey> = [.isPackageKey, .isApplicationKey, .labelNumberKey, .localizedTypeDescriptionKey,
                                         .fileSizeKey, .contentModificationDateKey, .creationDateKey, .isAliasFileKey, .contentTypeKey, .tagNamesKey]
        if let v = try? url.resourceValues(forKeys: keys) {
            isPackage = v.isPackage ?? false
            isApp = v.isApplication ?? false
            label = v.labelNumber ?? 0
            kind = v.localizedTypeDescription ?? ""
            size = Int64(v.fileSize ?? 0)
            modified = v.contentModificationDate ?? .distantPast
            created = v.creationDate ?? .distantPast
            type = v.contentType
            tags = v.tagNames ?? []
            // A colour tag stored by name only still gets its dot.
            if label == 0, let n = tags.compactMap({ Desk.tagNames.firstIndex(of: $0) }).last, n > 0 { label = n }
            isAlias = v.isAliasFile == true && !isVolume
            // Asked for on its own: asking for the iCloud state together with the tags returns no tags.
            if let c = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsDownloadingKey, .ubiquitousItemIsUploadingKey]),
               c.isUbiquitousItem == true {
                cloud = c.ubiquitousItemIsUploading == true ? 3 : c.ubiquitousItemIsDownloading == true ? 2
                    : c.ubiquitousItemDownloadingStatus == .notDownloaded ? 1 : 0
            }
            // Never connects to a server or asks for a disk just to draw an icon.
            if v.isAliasFile == true, let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]) {
                var td: ObjCBool = false
                if fm.fileExists(atPath: target.path, isDirectory: &td), td.boolValue {
                    isDir = true
                    isPackage = (try? target.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
                    isApp = target.pathExtension == "app"
                }
            }
        }
    }
}

enum StackMode: String, CaseIterable {
    case kind, modified, created, tags
    var title: String {
        switch self {
        case .kind: return "Kind"
        case .modified: return "Date Modified"
        case .created: return "Date Created"
        case .tags: return "Tags"
        }
    }
}

enum SortMode: String, CaseIterable {
    case none, name, kind, modified, created, size, tags
    var title: String {
        switch self {
        case .none: return "None"
        case .name: return "Name"
        case .kind: return "Kind"
        case .modified: return "Date Modified"
        case .created: return "Date Created"
        case .size: return "Size"
        case .tags: return "Tags"
        }
    }
}

/// The shared state behind every Desktop window: the items, the selection, the settings and the layout.
final class Desk {
    static let shared = Desk()
    let fm = FileManager.default
    let defaults = UserDefaults.standard
    /// The real Desktop, unless the stress test points the app at a scratch folder.
    let desktopURL = ProcessInfo.processInfo.environment["DESKTOP_ICONS_DIR"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    /// Set by the stress test: errors are collected here instead of shown as alerts.
    var quietErrors: [String]?
    var pendingErrors: [(String, String)] = []
    var alertsShown = 0
    /// False in the self-test, so a check run never writes icon positions.
    var persist = true
    let undo = UndoManager()

    /// Every file, folder and disk found. `items` is what is drawn: the same list, or with Stacks on, the piles.
    var files: [Item] = []
    var items: [Item] = []
    var expandedStacks = Set<String>()
    var trashFull = false
    /// The Trash folder. The stress run gets a scratch one beside its scratch Desktop, never the real Trash.
    let trashURL = ProcessInfo.processInfo.environment["DESKTOP_ICONS_DIR"].map { URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("trash") }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
    /// Set by the stress run to answer the "change the extension?" question without a window.
    var extensionAnswer: ((String, String) -> Bool)?
    var selection = Set<String>()
    var views: [DesktopView] = []
    var dragItems: [Item] = []
    var dragOriginScreen = CGPoint.zero

    private var watcher: DispatchSourceFileSystemObject?
    private var trashWatcher: DispatchSourceFileSystemObject?
    private var stream: FSEventStreamRef?
    fileprivate var watchRoot = ""
    private var volumeItems: [(Item, String)] = []
    private var volumesBusy = false, volumesStale = false
    private let volumeQueue = DispatchQueue(label: "io.github.notforgottenlabs.nf-desktop.volumes", qos: .userInitiated)
    /// How the disks are read. Replaced in the stress run by one that stalls, to prove the icons keep working.
    lazy var volumeLister: () -> [(Item, String)] = { [unowned self] in self.listVolumes() }
    /// True in the self-test only: read the disks on the spot instead of in the background.
    var volumesInline = false
    /// For the stress run: whether macOS accepted the second watch, and how many reports it has sent.
    var streamStarted = false, streamEvents = 0
    private var listedOK = false
    private var pruned = false
    private var reloadPending = false
    private var thumbCache: [String: (Date, CGFloat, NSImage)] = [:]   // one preview per file

    // MARK: settings

    private init() {
        let finder = UserDefaults(suiteName: "com.apple.finder")
        defaults.register(defaults: [
            "iconSize": 64.0, "gridSpacing": 1.0, "textSize": 12.0, "snapToGrid": false,
            "sortBy": SortMode.none.rawValue, "passClicks": false, "showPreviews": true,
            "showTrash": true, "useStacks": false, "stackBy": StackMode.kind.rawValue,
            "showHardDisks": finder?.object(forKey: "ShowHardDrivesOnDesktop") as? Bool ?? false,
            "showExternalDisks": finder?.object(forKey: "ShowExternalHardDrivesOnDesktop") as? Bool ?? true,
            "showServers": finder?.object(forKey: "ShowMountedServersOnDesktop") as? Bool ?? true,
        ])
    }

    var iconSize: CGFloat { CGFloat(defaults.double(forKey: "iconSize")) }
    var gridSpacing: CGFloat { CGFloat(defaults.double(forKey: "gridSpacing")) }
    var textSize: CGFloat { CGFloat(defaults.double(forKey: "textSize")) }
    var snapToGrid: Bool { defaults.bool(forKey: "snapToGrid") }
    var passClicks: Bool { defaults.bool(forKey: "passClicks") }
    var stacksOn: Bool { defaults.bool(forKey: "useStacks") }
    var stackBy: StackMode { StackMode(rawValue: defaults.string(forKey: "stackBy") ?? "") ?? .kind }
    var sortBy: SortMode { SortMode(rawValue: defaults.string(forKey: "sortBy") ?? "") ?? .none }

    /// The app that opens folders: the Mac's chosen file viewer (the NSFileViewer setting), with Finder as the fallback.
    var fileBrowserURL: URL? {
        let id = defaults.string(forKey: "fileBrowser") ?? defaults.string(forKey: "NSFileViewer") ?? "com.apple.finder"
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
    }
    var fileBrowserName: String {
        guard let u = fileBrowserURL else { return "File Browser" }
        return fm.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: geometry

    /// How many lines an icon name may wrap onto before it is cut off with an ellipsis.
    let labelLines = 4
    var labelHeight: CGFloat { ceil(textSize * 1.3) * CGFloat(labelLines) + 4 }
    var cellSize: CGSize {
        CGSize(width: ((max(iconSize, 56) + 48) * gridSpacing).rounded(),
               height: ((iconSize + labelHeight + 16) * gridSpacing).rounded())
    }
    func iconRect(_ it: Item) -> CGRect {
        CGRect(x: it.pos.x + (cellSize.width - iconSize) / 2, y: it.pos.y + 6, width: iconSize, height: iconSize)
    }
    func labelBox(_ it: Item) -> CGRect {
        CGRect(x: it.pos.x + 3, y: it.pos.y + 6 + iconSize + 5, width: cellSize.width - 6, height: labelHeight)
    }

    /// The usable part of a screen (below the menu bar, clear of the Dock) in that screen's flipped view coordinates.
    var areaOverride: CGRect?
    func area(_ screen: Int) -> CGRect {
        if let a = areaOverride { return a }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return CGRect(x: 0, y: 0, width: 1440, height: 900) }
        let s = screens[min(screen, screens.count - 1)]
        let f = s.frame, v = s.visibleFrame
        return CGRect(x: v.minX - f.minX, y: f.maxY - v.maxY, width: v.width, height: v.height).insetBy(dx: 8, dy: 8)
    }
    /// Height of an icon and `lines` lines of its name, from the top of its cell.
    func contentHeight(lines: Int) -> CGFloat { 6 + iconSize + 5 + ceil(textSize * 1.3) * CGFloat(lines) + 2 }
    /// Distance from the first row's top to the last row's top. The last row keeps two lines of name above the Dock; a third or
    /// fourth line of a very long name may run under it, which keeps icons from stopping far above the Dock.
    func rowSpan(_ screen: Int) -> CGFloat { max(0, area(screen).height - contentHeight(lines: min(2, labelLines))) }
    func gridCounts(_ screen: Int) -> (cols: Int, rows: Int) {
        let a = area(screen)
        return (max(1, Int(a.width / cellSize.width)), rowCount(screen))
    }
    /// Whole rows that fill the usable height, rounded rather than cut off, so the last row sits at the Dock instead of leaving a gap.
    func rowCount(_ screen: Int) -> Int {
        max(1, Int((rowSpan(screen) / cellSize.height).rounded()) + 1)
    }
    /// Row spacing: the nominal cell height, stretched or squeezed a little so the rows fill the screen exactly.
    func rowPitch(_ screen: Int) -> CGFloat {
        let n = rowCount(screen)
        return n > 1 ? rowSpan(screen) / CGFloat(n - 1) : cellSize.height
    }
    /// Cell 0,0 is the top-right corner; columns run leftward, the way Finder fills a Desktop.
    func cellOrigin(_ c: Int, _ r: Int, _ screen: Int) -> CGPoint {
        let a = area(screen)
        return CGPoint(x: a.maxX - CGFloat(c + 1) * cellSize.width, y: a.minY + CGFloat(r) * rowPitch(screen))
    }
    func nearestCell(_ p: CGPoint, _ screen: Int) -> (Int, Int) {
        let a = area(screen), g = gridCounts(screen)
        let c = Int(((a.maxX - p.x - cellSize.width) / cellSize.width).rounded())
        let r = Int(((p.y - a.minY) / rowPitch(screen)).rounded())
        return (min(max(c, 0), g.cols - 1), min(max(r, 0), g.rows - 1))
    }
    func clamp(_ p: CGPoint, _ screen: Int) -> CGPoint {
        let a = area(screen)
        return CGPoint(x: min(max(p.x, a.minX), max(a.minX, a.maxX - cellSize.width)),
                       y: min(max(p.y, a.minY), max(a.minY, a.minY + rowSpan(screen))))
    }

    // MARK: saved positions (kept as distance from the top-right corner, so a resolution change does not scatter them)

    private var saved: [String: [Double]] {
        get { defaults.dictionary(forKey: "positions") as? [String: [Double]] ?? [:] }
        set { if persist { defaults.set(newValue, forKey: "positions") } }
    }
    func savePositions() {
        if stacksOn { return }   // Stacks arranges the icons itself; the hand-placed layout is kept for when it is turned off
        var s = saved
        for it in items where it.placed {
            let a = area(it.screen)
            s[it.key] = [Double(it.screen), Double(a.maxX - it.pos.x - cellSize.width), Double(it.pos.y - a.minY)]
        }
        saved = s
    }
    func presetPosition(key: String, screen: Int, pos: CGPoint) {
        var s = saved
        let a = area(screen), p = clamp(pos, screen)
        s[key] = [Double(screen), Double(a.maxX - p.x - cellSize.width), Double(p.y - a.minY)]
        saved = s
    }
    /// Drops the saved positions of files that are no longer on the Desktop. Disks keep theirs, since they come and go.
    func pruneSaved() {
        var s = saved
        let live = Set(files.map(\.key)), n = s.count
        for k in s.keys where !k.hasPrefix("vol:") && k != "trash:" && !live.contains(k) { s[k] = nil }
        if s.count != n { saved = s }
    }
    func renamePosition(from: String, to: String) { var s = saved; if let v = s[from] { s[to] = v; s[from] = nil; saved = s } }

    // MARK: loading

    func listDesktop() -> [Item] {
        var out: [Item] = []
        let showHidden = UserDefaults(suiteName: "com.apple.finder")?.bool(forKey: "AppleShowAllFiles") ?? false
        let listing = try? fm.contentsOfDirectory(at: desktopURL, includingPropertiesForKeys: [.isHiddenKey], options: [])
        listedOK = listing != nil
        let urls = listing ?? []
        for u in urls {
            let n = u.lastPathComponent
            if n == ".DS_Store" || n == ".localized" { continue }
            let hidden = n.hasPrefix(".") || ((try? u.resourceValues(forKeys: [.isHiddenKey]))?.isHidden ?? false)
            if hidden && !showHidden { continue }
            out.append(Item(url: u, isVolume: false))
        }
        // Disks come from a list kept up to date off the main thread, so a server that has stopped answering
        // can never freeze the icons. Which kinds are shown is decided here, from the current settings.
        if volumesInline { volumeItems = volumeLister() }
        for (it, setting) in volumeItems where defaults.bool(forKey: setting) { out.append(it) }
        if let inside = trashEntries(trashURL) { trashFull = !inside.isEmpty }
        else {
            // macOS will not let the app look inside the Trash without Full Disk Access; the Dock's own record of
            // "full or empty" is readable, so the icon follows that instead.
            trashFull = ProcessInfo.processInfo.environment["DESKTOP_ICONS_DIR"] == nil
                && (UserDefaults.standard.persistentDomain(forName: "com.apple.dock")?["trash-full"] as? Bool ?? false)
        }
        if defaults.bool(forKey: "showTrash") {
            let t = Item(url: trashURL, isVolume: false)
            t.isTrash = true; t.isDir = true; t.isPackage = false; t.isAlias = false; t.label = 0
            t.name = "Trash"; t.kind = "Trash"
            if let img = NSImage(named: trashFull ? "NSTrashFull" : "NSTrashEmpty") { t.icon = img }
            out.append(t)
        }
        return out
    }

    // MARK: Trash

    /// What is in a Trash folder, or nil when macOS will not let the app look.
    func trashEntries(_ dir: URL) -> [URL]? {
        (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: []))?.filter { $0.lastPathComponent != ".DS_Store" }
    }
    /// The main Trash plus the separate Trash folder each external disk keeps for this user.
    var trashDirs: [URL] {
        if ProcessInfo.processInfo.environment["DESKTOP_ICONS_DIR"] != nil { return [trashURL] }
        return [trashURL] + volumeItems.map { $0.0.url }.filter { $0.path != "/" }.map { $0.appendingPathComponent(".Trashes/\(getuid())") }
    }
    /// Erases everything in the Trash for good, after asking. Nothing can bring the files back.
    func emptyTrash() {
        guard trashEntries(trashURL) != nil else {
            fail("Could not read the Trash", "macOS guards the Trash folder. Give NF Desktop Full Disk Access in System Settings → Privacy & Security, then try again.")
            return
        }
        let dirs = trashDirs
        let count = dirs.reduce(0) { $0 + (trashEntries($1)?.count ?? 0) }
        guard count > 0 else { return }
        if quietErrors == nil {
            let a = NSAlert()
            a.messageText = count == 1 ? "Permanently erase the item in the Trash?" : "Permanently erase the \(count) items in the Trash?"
            a.informativeText = "You can’t undo this action."
            a.alertStyle = .critical
            a.addButton(withTitle: "Cancel")
            a.addButton(withTitle: "Empty Trash")
            NSApp.activate(ignoringOtherApps: true)
            if a.runModal() != .alertSecondButtonReturn { return }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            for d in dirs {
                for u in self.trashEntries(d) ?? [] {
                    do { try FileManager.default.removeItem(at: u) } catch { self.fail("Could not erase “\(u.lastPathComponent)”", error) }
                }
            }
            DispatchQueue.main.async { self.reload() }
        }
    }

    // MARK: Stacks

    /// The pile a file belongs to, and where that pile sorts.
    func stackGroup(_ it: Item) -> (order: Int, title: String) {
        switch stackBy {
        case .kind:
            let t = it.type, n = it.url.lastPathComponent
            func isA(_ u: UTType) -> Bool { t?.conforms(to: u) ?? false }
            let title: String
            if it.isApp || isA(.application) { title = "Applications" }
            else if isA(.image) { title = n.hasPrefix("Screenshot") || n.hasPrefix("Screen Shot") ? "Screenshots" : "Images" }
            else if isA(.pdf) { title = "PDF Documents" }
            else if isA(.movie) || isA(.video) { title = "Movies" }
            else if isA(.audio) { title = "Music" }
            else if isA(.spreadsheet) { title = "Spreadsheets" }
            else if isA(.presentation) { title = "Presentations" }
            else if isA(.archive) || isA(.diskImage) { title = "Archives" }
            else if isA(.sourceCode) || isA(.script) || isA(.json) || isA(.xml) || isA(.propertyList) { title = "Developer" }
            else if isA(.text) || isA(.content) || isA(.compositeContent) { title = "Documents" }
            else { title = "Other" }
            return (title == "Other" ? 1 : 0, title)
        case .modified, .created:
            let d = stackBy == .modified ? it.modified : it.created
            let cal = Calendar.current, days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day ?? 0
            if days <= 0 { return (0, "Today") }
            if days <= 7 { return (1, "Previous 7 Days") }
            if days <= 30 { return (2, "Previous 30 Days") }
            let y = cal.component(.year, from: d)
            return (10_000 - y, String(y))
        case .tags:
            return it.tags.first.map { (0, $0) } ?? (1, "No Tags")   // by the file's first tag, colour or not
        }
    }

    /// What is drawn with Stacks on: disks, then one pile per group (a group of one stays a plain file),
    /// each open pile followed by its files, then folders, then the Trash. Folders are never piled, as in Finder.
    func stackedDisplay() -> [Item] {
        let byName: (Item, Item) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        var out = files.filter(\.isVolume).sorted(by: byName)
        let folders = files.filter { !$0.isSpecial && $0.isDir && !$0.isPackage }.sorted(by: byName)
        let loose = files.filter { !$0.isSpecial && !($0.isDir && !$0.isPackage) }
        var groups: [String: (Int, [Item])] = [:]
        for it in loose { let g = stackGroup(it); groups[g.title, default: (g.order, [])].1.append(it) }
        let old = Dictionary(items.filter(\.isStack).map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        for (title, g) in groups.sorted(by: { ($0.value.0, $0.key) < ($1.value.0, $1.key) }) {
            let members = g.1.sorted { $0.modified == $1.modified ? byName($0, $1) : $0.modified > $1.modified }
            if members.count == 1 { out.append(members[0]); continue }
            let s = Item(stack: title, members: members)
            s.expanded = expandedStacks.contains(s.key)
            if let o = old[s.key] { s.pos = o.pos; s.screen = o.screen }
            out.append(s)
            if s.expanded { out.append(contentsOf: members) }
        }
        return out + folders + files.filter(\.isTrash)
    }
    func toggleStack(_ s: Item) {
        if expandedStacks.contains(s.key) { expandedStacks.remove(s.key) } else { expandedStacks.insert(s.key) }
        rebuild(); redraw()
    }

    /// Works out what is drawn from what was found, and lays it out.
    func rebuild() {
        items = stacksOn ? stackedDisplay() : files
        // Anything holding an icon from before the refresh (a drag in progress, a rename) is pointed at the new one.
        let all = Dictionary((files + items.filter(\.isStack)).map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        dragItems = dragItems.compactMap { all[$0.key] }
        views.forEach { $0.remap(all) }
        selection = selection.intersection(items.map(\.key))
        layout()
    }
    private func layoutStacks() {
        let g = gridCounts(0), cap = g.cols * g.rows
        // The Trash keeps the bottom-right corner; everything else fills from the top right around it.
        let hasTrash = items.contains(where: \.isTrash) && cap > 1
        var i = 0
        for it in items where !it.isTrash {
            if hasTrash && i == g.rows - 1 { i += 1 }
            it.screen = 0; it.pos = slot(i, 0); it.placed = true
            i += 1
        }
        for it in items where it.isTrash { it.screen = 0; it.pos = hasTrash ? cellOrigin(0, g.rows - 1, 0) : slot(i, 0); it.placed = true }
        for s in items where s.isStack && !s.expanded { for m in s.members { m.screen = 0; m.pos = s.pos; m.placed = true } }
    }

    /// Every mounted disk with the setting that decides whether it is shown. Asking a dead server can take
    /// minutes, which is why this never runs on the main thread in the app.
    func listVolumes() -> [(Item, String)] {
        var out: [(Item, String)] = []
        let vkeys: [URLResourceKey] = [.volumeIsInternalKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey, .volumeIsBrowsableKey]
        for v in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: vkeys, options: [.skipHiddenVolumes]) ?? [] {
            guard let r = try? v.resourceValues(forKeys: Set(vkeys)), r.volumeIsBrowsable ?? true else { continue }
            let setting = !(r.volumeIsLocal ?? true) ? "showServers" : (r.volumeIsInternal ?? false) ? "showHardDisks" : "showExternalDisks"
            out.append((Item(url: v, isVolume: true), setting))
        }
        return out
    }
    /// Re-reads the disks in the background and refreshes the Desktop when the answer arrives.
    /// While one read is still waiting (a stalled server), a second is not started; it runs once the first returns.
    func refreshVolumes() {
        if volumesBusy { volumesStale = true; return }
        volumesBusy = true
        let lister = volumeLister
        volumeQueue.async {
            let v = lister()
            DispatchQueue.main.async {
                self.volumesBusy = false
                self.volumeItems = v
                self.reload()
                if self.volumesStale { self.volumesStale = false; self.refreshVolumes() }
            }
        }
    }

    func reload() {
        let old = Dictionary(files.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        files = listDesktop()
        for it in files {
            if let o = old[it.key], o.modified == it.modified, o.thumbStamp != nil { it.icon = o.icon; it.thumbStamp = o.thumbStamp; it.thumbSide = o.thumbSide }
        }
        let paths = Set(files.map(\.url.path))
        thumbCache = thumbCache.filter { paths.contains($0.key) }
        // Once per launch, and only when the Desktop was really read, forget positions of files that are gone.
        if !pruned && listedOK { pruned = true; pruneSaved() }
        rebuild()
        loadThumbnails()
        redraw()
    }

    func layout() {
        if stacksOn { layoutStacks(); return }
        let s = saved
        let screenCount = max(1, NSScreen.screens.count)
        for it in items {
            if let v = s[it.key], v.count == 3 {
                it.screen = min(Int(v[0]), screenCount - 1)
                let a = area(it.screen)
                it.pos = clamp(CGPoint(x: a.maxX - CGFloat(v[1]) - cellSize.width, y: a.minY + CGFloat(v[2])), it.screen)
                it.placed = true
            } else { it.placed = false; it.screen = 0 }
        }
        if sortBy != .none { arrange(sortBy, save: false) }
        var taken = Set<String>()
        for it in items where it.placed { let c = nearestCell(it.pos, it.screen); taken.insert("\(it.screen):\(c.0):\(c.1)") }
        let fresh = items.filter { !$0.placed }.sorted { ($0.isVolume ? 0 : 1, $0.created) < ($1.isVolume ? 0 : 1, $1.created) }
        // A Trash icon with no saved place starts in the bottom-right corner, if that cell is free.
        if let t = fresh.first(where: \.isTrash) {
            let g = gridCounts(0)
            if !taken.contains("0:0:\(g.rows - 1)") { t.pos = cellOrigin(0, g.rows - 1, 0); t.placed = true; taken.insert("0:0:\(g.rows - 1)") }
        }
        let g0 = gridCounts(0)
        var over = max(0, items.filter { $0.placed && $0.screen == 0 }.count - g0.cols * g0.rows)
        for it in fresh where !it.placed {
            let g = g0
            var done = false
            outer: for c in 0..<g.cols { for r in 0..<g.rows where !taken.contains("0:\(c):\(r)") {
                it.pos = cellOrigin(c, r, 0); taken.insert("0:\(c):\(r)"); done = true; break outer
            } }
            if !done { it.pos = slot(g.cols * g.rows + over, 0); over += 1 }
            it.placed = true
        }
        if !fresh.isEmpty { savePositions() }
    }

    func sorted(_ list: [Item], by mode: SortMode) -> [Item] {
        let byName: (Item, Item) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return list.sorted { a, b in
            if a.isVolume != b.isVolume { return a.isVolume }
            if a.isTrash != b.isTrash { return b.isTrash }
            switch mode {
            case .none, .name: return byName(a, b)
            case .kind: return a.kind == b.kind ? byName(a, b) : a.kind.localizedStandardCompare(b.kind) == .orderedAscending
            case .modified: return a.modified == b.modified ? byName(a, b) : a.modified > b.modified
            case .created: return a.created == b.created ? byName(a, b) : a.created > b.created
            case .size: return a.size == b.size ? byName(a, b) : a.size > b.size
            case .tags: return a.label == b.label ? byName(a, b) : (a.label == 0 ? 99 : a.label) < (b.label == 0 ? 99 : b.label)
            }
        }
    }

    /// Where the i-th icon goes in grid order. Past a full grid, icons start a new layer shifted down-left,
    /// so each one stays visible instead of sitting exactly under another.
    func slot(_ i: Int, _ screen: Int) -> CGPoint {
        let g = gridCounts(screen), cap = g.cols * g.rows, layer = i / cap, j = i % cap
        let o = cellOrigin(j / g.rows, j % g.rows, screen)
        return layer == 0 ? o : clamp(CGPoint(x: o.x - CGFloat(layer) * 14, y: o.y + CGFloat(layer) * 14), screen)
    }

    /// Puts every item on each screen into grid order by the given key (Finder's Sort By and Clean Up By).
    func arrange(_ mode: SortMode, save: Bool = true) {
        if stacksOn { return }
        for screen in Set(items.map(\.screen)) {
            for (i, it) in sorted(items.filter { $0.screen == screen }, by: mode).enumerated() {
                it.pos = slot(i, screen)
                it.placed = true
            }
        }
        if save { savePositions(); redraw() }
    }

    /// Finder's Clean Up: each icon moves to the nearest free grid cell.
    func cleanUp(_ list: [Item]? = nil) {
        if stacksOn { return }
        let before = snapshot()
        settle(list ?? items)
        registerPositionUndo(before, name: "Clean Up")
        savePositions(); redraw()
    }
    /// Moves each of `moving` to the nearest grid cell no other icon holds.
    func settle(_ moving: [Item]) {
        var taken = Set<String>(), over: [Int: Int] = [:]
        let ids = Set(moving.map { ObjectIdentifier($0) })
        for it in items where !ids.contains(ObjectIdentifier(it)) {
            let c = nearestCell(it.pos, it.screen); taken.insert("\(it.screen):\(c.0):\(c.1)")
        }
        for it in moving {
            let g = gridCounts(it.screen), want = nearestCell(it.pos, it.screen)
            var best = want, bestD = Int.max
            for c in 0..<g.cols { for r in 0..<g.rows where !taken.contains("\(it.screen):\(c):\(r)") {
                let d = (c - want.0) * (c - want.0) + (r - want.1) * (r - want.1)
                if d < bestD { bestD = d; best = (c, r) }
            } }
            if bestD == Int.max {   // every cell is taken
                it.pos = slot(g.cols * g.rows + over[it.screen, default: 0], it.screen); over[it.screen, default: 0] += 1
                continue
            }
            taken.insert("\(it.screen):\(best.0):\(best.1)")
            it.pos = cellOrigin(best.0, best.1, it.screen)
        }
    }

    func snapshot() -> [String: (Int, CGPoint)] { Dictionary(items.map { ($0.key, ($0.screen, $0.pos)) }, uniquingKeysWith: { a, _ in a }) }
    func registerPositionUndo(_ before: [String: (Int, CGPoint)], name: String) {
        undo.registerUndo(withTarget: self) { me in
            let now = me.snapshot()
            for it in me.items { if let b = before[it.key] { it.screen = b.0; it.pos = b.1 } }
            me.registerPositionUndo(now, name: name)
            me.savePositions(); me.redraw()
        }
        undo.setActionName(name)
    }

    /// Called when a drag that started on a Desktop window ends on one: moves the dragged icons by the drag distance.
    func reposition(to view: DesktopView, dropScreenPoint: CGPoint) {
        guard let win = view.window else { return }
        if stacksOn { redraw(); return }   // with Stacks on the icons stay in order, as in Finder
        let before = snapshot()
        let dx = dropScreenPoint.x - dragOriginScreen.x, dy = dropScreenPoint.y - dragOriginScreen.y
        let dropLocal = view.convert(win.convertPoint(fromScreen: dropScreenPoint), from: nil)
        for it in dragItems {
            if it.screen == view.index {
                it.pos = clamp(CGPoint(x: it.pos.x + dx, y: it.pos.y - dy), it.screen)
            } else {
                it.screen = view.index
                it.pos = clamp(CGPoint(x: dropLocal.x - cellSize.width / 2, y: dropLocal.y - iconSize / 2), it.screen)
            }
        }
        if snapToGrid || sortBy != .none { defaults.set(SortMode.none.rawValue, forKey: "sortBy"); settle(dragItems) }
        registerPositionUndo(before, name: "Move")
        savePositions(); redraw()
    }

    // MARK: thumbnails

    /// True when the file carries its own icon (Finder's custom-icon flag). Finder shows that icon, never a preview, so neither do we.
    func hasCustomIcon(_ url: URL) -> Bool {
        var info = [UInt8](repeating: 0, count: 32)
        let n = getxattr(url.path, "com.apple.FinderInfo", &info, 32, 0, XATTR_NOFOLLOW)
        return n == 32 && info[8] & 0x04 != 0
    }

    func loadThumbnails() {
        guard defaults.bool(forKey: "showPreviews") else { return }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let side = iconSize
        // A preview is re-made when the file changes or the icon size does.
        for it in files where !it.isSpecial && !it.isDir && !hasCustomIcon(it.url) && (it.thumbStamp != it.modified || it.thumbSide != side) {
            let key = it.url.path
            if let c = thumbCache[key], c.0 == it.modified, c.1 == side { it.icon = c.2; it.thumbStamp = it.modified; it.thumbSide = side; continue }
            let req = QLThumbnailGenerator.Request(fileAt: it.url, size: CGSize(width: side, height: side), scale: scale, representationTypes: .thumbnail)
            let stamp = it.modified
            QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self, weak it] rep, _ in
                guard let rep = rep else { return }
                DispatchQueue.main.async {
                    guard let self = self, let it = it, side == self.iconSize else { return }   // size changed again meanwhile
                    it.icon = rep.nsImage; it.thumbStamp = stamp; it.thumbSide = side
                    self.thumbCache[key] = (stamp, side, rep.nsImage)
                    self.redraw()
                }
            }
        }
    }

    // MARK: watching

    func startWatching() {
        refreshVolumes()
        let fd = Darwin.open(desktopURL.path, O_EVTONLY)
        if fd >= 0 {
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .attrib, .extend, .link], queue: .main)
            src.setEventHandler { [weak self] in self?.scheduleReload() }
            src.setCancelHandler { close(fd) }
            src.resume()
            watcher = src
        }
        // The Trash icon shows full or empty, so the Trash folder is watched too (when macOS allows it).
        let tfd = Darwin.open(trashURL.path, O_EVTONLY)
        if tfd >= 0 {
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: tfd, eventMask: [.write, .rename, .delete, .link], queue: .main)
            src.setEventHandler { [weak self] in self?.scheduleReload() }
            src.setCancelHandler { close(tfd) }
            src.resume()
            trashWatcher = src
        }
        // The folder watch above sees files added, removed and renamed. This second watch also sees a file
        // changed in place, and keeps working if the Desktop folder itself is replaced.
        var real = [CChar](repeating: 0, count: Int(PATH_MAX))
        watchRoot = realpath(desktopURL.path, &real) != nil ? String(cString: real) : desktopURL.path
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        if let s = FSEventStreamCreate(nil, deskEventCallback, &ctx, [watchRoot] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2, flags) {
            FSEventStreamSetDispatchQueue(s, .main)
            streamStarted = FSEventStreamStart(s)
            stream = s
        }
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.refreshVolumes() }
        }
    }
    func scheduleReload() {
        if reloadPending { return }
        reloadPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.reloadPending = false; self?.reload() }
    }

    func redraw() {
        for v in views { v.needsDisplay = true; v.selectionChanged() }
    }
    /// The selected files. A selected stack stands for the files in it.
    var selectedItems: [Item] {
        var seen = Set<String>()
        return items.filter { selection.contains($0.key) }.flatMap { $0.isStack ? $0.members : [$0] }.filter { seen.insert($0.key).inserted }
    }
}

/// Called by macOS with the paths that changed under the Desktop. Only the Desktop's own entries matter;
/// changes deep inside a folder on it do not alter any icon.
private func deskEventCallback(_ ref: ConstFSEventStreamRef, _ info: UnsafeMutableRawPointer?, _ count: Int, _ paths: UnsafeMutableRawPointer,
                               _ flags: UnsafePointer<FSEventStreamEventFlags>, _ ids: UnsafePointer<FSEventStreamEventId>) {
    guard let info = info else { return }
    let me = Unmanaged<Desk>.fromOpaque(info).takeUnretainedValue()
    me.streamEvents += 1
    let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
    let root = me.watchRoot
    func trim(_ p: String) -> String { p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p }
    if list.contains(where: { let p = trim($0); return p == root || (p as NSString).deletingLastPathComponent == root }) { me.scheduleReload() }
}
