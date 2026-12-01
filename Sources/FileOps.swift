// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 stone30513. Part of Desktop Icons; see LICENSE.

import AppKit

/// File actions. Every one that changes the disk registers its reverse with the undo manager.
extension Desk {

    /// Reports a failure. Failures that arrive together (a 300-file copy that cannot write) are shown in one alert.
    func fail(_ what: String, _ error: Error) { fail(what, error.localizedDescription) }
    func fail(_ what: String, _ detail: String) {
        DispatchQueue.main.async {
            self.pendingErrors.append((what, detail))
            if self.pendingErrors.count == 1 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.showErrors() } }
        }
    }
    private func showErrors() {
        let list = pendingErrors
        pendingErrors = []
        guard !list.isEmpty else { return }
        alertsShown += 1
        if quietErrors != nil { quietErrors?.append(contentsOf: list.map { "\($0.0): \($0.1)" }); return }
        let a = NSAlert()
        if list.count == 1 { a.messageText = list[0].0; a.informativeText = list[0].1 }
        else {
            a.messageText = "\(list.count) items could not be handled"
            a.informativeText = list.prefix(6).map { "\($0.0): \($0.1)" }.joined(separator: "\n") + (list.count > 6 ? "\n…and \(list.count - 6) more." : "")
        }
        a.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    /// A name in `dir` that is not taken: "Report.pdf", then "Report 2.pdf", "Report 3.pdf".
    /// A folder's name has no extension: "v1.2" becomes "v1.2 copy", never "v1 copy.2".
    func freeURL(in dir: URL, name: String, suffix: String = "", isFolder: Bool = false) -> URL {
        let ext = isFolder ? "" : (name as NSString).pathExtension
        let base = (isFolder ? name : (name as NSString).deletingPathExtension) + suffix
        func make(_ n: Int) -> URL {
            let stem = n == 1 ? base : "\(base) \(n)"
            return dir.appendingPathComponent(ext.isEmpty ? stem : stem + "." + ext)
        }
        var n = 1
        while fm.fileExists(atPath: make(n).path) || (try? make(n).checkResourceIsReachable()) == true { n += 1 }
        return make(n)
    }

    // MARK: open

    func open(_ list: [Item]) {
        let cfg = NSWorkspace.OpenConfiguration()
        let folders = list.filter(\.isFolderLike).map { resolved($0.url) }
        if !folders.isEmpty {
            if let browser = fileBrowserURL {
                NSWorkspace.shared.open(folders, withApplicationAt: browser, configuration: cfg) { _, err in
                    if let err = err { self.fail("Could not open the folder in \(self.fileBrowserName)", err) }
                }
            } else { folders.forEach { NSWorkspace.shared.open($0) } }
        }
        for it in list where !it.isFolderLike { NSWorkspace.shared.open(it.url) }
    }
    /// `mount: false` is for looking only (hovering during a drag): it never connects to a server or asks for a disk.
    func resolved(_ url: URL, mount: Bool = true) -> URL {
        if (try? url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true,
           let t = try? URL(resolvingAliasFileAt: url, options: mount ? [] : [.withoutUI, .withoutMounting]) { return t }
        return url
    }
    func open(_ urls: [URL], with app: URL) {
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, err in
            if let err = err { self.fail("Could not open with that app", err) }
        }
    }
    /// Shows the item's containing folder in the file browser.
    func revealInBrowser(_ list: [Item]) {
        guard let browser = fileBrowserURL else { return }
        let parents = Array(Set(list.map { $0.isVolume || $0.isTrash ? $0.url : resolved($0.url).deletingLastPathComponent() }))
        open(parents, with: browser)
    }

    // MARK: moves with undo

    /// Moves each pair's first URL to its second and registers the reverse.
    func move(_ pairs: [(URL, URL)], name: String) {
        var done: [(URL, URL)] = []
        for (from, to) in pairs {
            do {
                try fm.moveItem(at: from, to: to)
                done.append((to, from))
                if from.deletingLastPathComponent().path == desktopURL.path && to.deletingLastPathComponent().path == desktopURL.path {
                    renamePosition(from: from.lastPathComponent, to: to.lastPathComponent)
                    if selection.remove(from.lastPathComponent) != nil { selection.insert(to.lastPathComponent) }
                }
            } catch { fail("Could not move “\(from.lastPathComponent)”", error) }
        }
        if !done.isEmpty {
            undo.registerUndo(withTarget: self) { $0.move(done, name: name) }
            undo.setActionName(name)
        }
        scheduleReload()
    }

    func trash(_ urls: [URL]) {
        var back: [(URL, URL)] = []
        for u in urls {
            var out: NSURL?
            do {
                try fm.trashItem(at: u, resultingItemURL: &out)
                if let o = out as URL? { back.append((o, u)) }
            } catch { fail("Could not move “\(u.lastPathComponent)” to the Trash", error) }
        }
        if !back.isEmpty {
            undo.registerUndo(withTarget: self) { $0.move(back, name: "Move to Trash") }
            undo.setActionName("Move to Trash")
        }
        scheduleReload()
    }

    /// Registers "trash what was just created" as the undo for a create, copy, duplicate, alias or archive.
    func registerCreated(_ made: [URL], name: String) {
        guard !made.isEmpty else { return }
        undo.registerUndo(withTarget: self) { $0.trash(made) }
        undo.setActionName(name)
    }

    func rename(_ item: Item, to newName: String) {
        let typed = newName.replacingOccurrences(of: "/", with: ":").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, typed != item.url.lastPathComponent, !item.isSpecial else { return }
        let clean = extensionChecked(item, typed)
        guard clean != item.url.lastPathComponent else { return }
        if clean.hasPrefix(".") && !item.url.lastPathComponent.hasPrefix(".") {
            fail("The name “\(clean)” cannot be used", "Names that begin with a dot are hidden files, so the icon would disappear.")
            return
        }
        let dest = item.url.deletingLastPathComponent().appendingPathComponent(clean)
        if fm.fileExists(atPath: dest.path) && dest.path.lowercased() != item.url.path.lowercased() {
            fail("The name “\(clean)” is already taken", NSError(domain: NSCocoaErrorDomain, code: NSFileWriteFileExistsError))
            return
        }
        move([(item.url, dest)], name: "Rename")
    }

    /// A file's extension decides which app opens it, so changing one is confirmed first, as Finder does.
    /// Returns the name to use: the typed one, or the typed name with the old extension put back.
    func extensionChecked(_ item: Item, _ typed: String) -> String {
        if isPlainFolder(item.url) { return typed }
        func ext(_ n: String) -> String {
            let e = (n as NSString).pathExtension
            return e.contains(" ") || e.count > 12 ? "" : e   // "v1.2 final" has no extension
        }
        let old = ext(item.url.lastPathComponent), new = ext(typed)
        if old.lowercased() == new.lowercased() { return typed }
        let stem = new.isEmpty ? typed : (typed as NSString).deletingPathExtension
        let kept = old.isEmpty ? item.url.lastPathComponent : stem + "." + old   // "Don't Add" leaves the name alone
        if let answer = extensionAnswer { return answer(old, new) ? typed : kept }
        if quietErrors != nil { return typed }
        let a = NSAlert()
        if old.isEmpty {
            a.messageText = "Are you sure you want to add the extension “.\(new)” to the end of the name?"
            a.addButton(withTitle: "Don’t Add"); a.addButton(withTitle: "Add")
        } else if new.isEmpty {
            a.messageText = "Are you sure you want to remove the extension “.\(old)”?"
            a.addButton(withTitle: "Keep .\(old)"); a.addButton(withTitle: "Remove")
        } else {
            a.messageText = "Are you sure you want to change the extension from “.\(old)” to “.\(new)”?"
            a.addButton(withTitle: "Keep .\(old)"); a.addButton(withTitle: "Use .\(new)")
        }
        a.informativeText = "If you make this change, your file may open in a different application."
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertSecondButtonReturn ? typed : kept
    }

    // MARK: copy, move in, alias

    /// Brings files into `dest` (the Desktop or a folder on it). `op` is move, copy or link (alias).
    func transfer(_ urls: [URL], to dest: URL, op: NSDragOperation, dropAt: (screen: Int, point: CGPoint)? = nil) {
        let sources = urls.filter { !(op == .move && $0.deletingLastPathComponent().standardizedFileURL.path == dest.standardizedFileURL.path) }
            .filter { !dest.standardizedFileURL.path.hasPrefix($0.standardizedFileURL.path + "/") && $0.standardizedFileURL.path != dest.standardizedFileURL.path }
        guard !sources.isEmpty else { return }
        var plan: [(URL, URL)] = []
        var reserved = Set<String>()
        for (i, s) in sources.enumerated() {
            let folder = isPlainFolder(s)
            var d = freeURL(in: dest, name: s.lastPathComponent, suffix: op == .link ? " alias" : "", isFolder: folder)
            while reserved.contains(d.path) { d = freeURL(in: dest, name: "copy " + d.lastPathComponent, isFolder: folder) }
            reserved.insert(d.path)
            plan.append((s, d))
            if let at = dropAt, dest.path == desktopURL.path {
                presetPosition(key: d.lastPathComponent, screen: at.screen,
                               pos: CGPoint(x: at.point.x - cellSize.width / 2 - CGFloat(i) * 14, y: at.point.y - iconSize / 2 + CGFloat(i) * 14))
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var moved: [(URL, URL)] = [], made: [URL] = []
            for (s, d) in plan {
                do {
                    if op == .move { try self.fm.moveItem(at: s, to: d); moved.append((d, s)) }
                    else if op == .link {
                        let data = try s.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
                        try URL.writeBookmarkData(data, to: d); made.append(d)
                    } else { try self.fm.copyItem(at: s, to: d); made.append(d) }
                } catch { self.fail("Could not \(op == .move ? "move" : op == .link ? "make an alias of" : "copy") “\(s.lastPathComponent)”", error) }
            }
            DispatchQueue.main.async {
                if !moved.isEmpty {
                    self.undo.registerUndo(withTarget: self) { $0.move(moved, name: "Move") }
                    self.undo.setActionName("Move")
                }
                self.registerCreated(made, name: op == .link ? "Make Alias" : "Copy")
                self.scheduleReload()
            }
        }
    }

    /// True for a real folder (not an app or other package, whose name does end in an extension).
    func isPlainFolder(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage != true
    }

    func duplicate(_ list: [Item]) {
        var made: [URL] = []
        for it in list where !it.isSpecial {
            let d = freeURL(in: desktopURL, name: it.url.lastPathComponent, suffix: " copy", isFolder: isPlainFolder(it.url))
            do { try fm.copyItem(at: it.url, to: d); made.append(d) } catch { fail("Could not duplicate “\(it.name)”", error) }
        }
        registerCreated(made, name: "Duplicate")
        scheduleReload()
    }

    func makeAlias(_ list: [Item]) {
        transfer(list.filter { !$0.isSpecial }.map(\.url), to: desktopURL, op: .link)
    }

    @discardableResult
    func newFolder(at: (screen: Int, point: CGPoint)? = nil) -> URL? {
        let d = freeURL(in: desktopURL, name: "untitled folder", isFolder: true)
        do {
            try fm.createDirectory(at: d, withIntermediateDirectories: false)
            if let at = at { presetPosition(key: d.lastPathComponent, screen: at.screen, pos: at.point) }
            registerCreated([d], name: "New Folder")
            selection = [d.lastPathComponent]
            reload()
            return d
        } catch { fail("Could not create a folder", error); return nil }
    }

    func compress(_ list: [Item]) {
        let srcs = list.filter { !$0.isSpecial }.map(\.url)
        guard !srcs.isEmpty else { return }
        let out = freeURL(in: desktopURL, name: srcs.count == 1 ? srcs[0].deletingPathExtension().lastPathComponent + ".zip" : "Archive.zip")
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            if srcs.count == 1 {
                p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                p.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", srcs[0].path, out.path]
            } else {
                p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                p.currentDirectoryURL = self.desktopURL
                // "./" in front of each name, so a file called "-T" is read as a file and never as one of zip's options.
                p.arguments = ["-r", "-q", "-y", out.path] + srcs.map { "./" + $0.lastPathComponent }
            }
            do {
                try p.run(); p.waitUntilExit()
                DispatchQueue.main.async {
                    if p.terminationStatus == 0 { self.registerCreated([out], name: "Compress") }
                    else { self.fail("Could not compress", "The archive tool stopped with status \(p.terminationStatus).") }
                    self.scheduleReload()
                }
            } catch { self.fail("Could not compress", error) }
        }
    }

    // MARK: clipboard

    func copyToClipboard(_ list: [Item]) {
        let list = list.filter { !$0.isTrash }
        guard !list.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(list.map { $0.url as NSURL })
    }
    var clipboardFiles: [URL] {
        NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
    func paste(move: Bool) {
        let urls = clipboardFiles
        guard !urls.isEmpty else { return }
        if move { transfer(urls, to: desktopURL, op: .move) }
        else {
            // Copying a Desktop file onto the Desktop makes "name copy", as Finder does.
            let here = urls.filter { $0.deletingLastPathComponent().standardizedFileURL.path == desktopURL.standardizedFileURL.path }
            let elsewhere = urls.filter { !here.contains($0) }
            if !here.isEmpty { duplicate(files.filter { it in here.contains { $0.path == it.url.path } }) }
            if !elsewhere.isEmpty { transfer(elsewhere, to: desktopURL, op: .copy) }
        }
    }

    // MARK: tags, eject

    static let tagNames = ["", "Gray", "Green", "Purple", "Blue", "Yellow", "Red", "Orange"]
    static let tagColors: [NSColor] = [.clear, .systemGray, .systemGreen, .systemPurple, .systemBlue, .systemYellow, .systemRed, .systemOrange]

    func setTag(_ label: Int, on list: [Item]) {
        // Only the colour changes. Any other tags on the file ("Project X") are kept.
        let colours = Set(Desk.tagNames.dropFirst())
        for it in list where !it.isSpecial {
            let fresh = URL(fileURLWithPath: it.url.path)
            var tags = ((try? fresh.resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []).filter { !colours.contains($0) }
            if label != 0 { tags.append(Desk.tagNames[label]) }
            do { try (fresh as NSURL).setResourceValue(tags, forKey: .tagNamesKey) }
            catch { fail("Could not tag “\(it.name)”", error) }
        }
        reload()
    }

    func eject(_ list: [Item]) {
        for it in list where it.isVolume {
            DispatchQueue.global().async {
                do { try NSWorkspace.shared.unmountAndEjectDevice(at: it.url) }
                catch { self.fail("Could not eject “\(it.name)”", error) }
            }
        }
    }
}
