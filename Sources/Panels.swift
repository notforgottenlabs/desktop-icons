// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 stone30513. Part of Desktop Icons; see LICENSE.

import AppKit

/// The app's own Get Info window (Finder's can only be opened by Finder).
enum InfoPanel {
    private static var open: [NSPanel] = []

    static func show(_ items: [Item]?) {
        let D = Desk.shared
        let targets: [(URL, String, NSImage)] = items.map { $0.map { ($0.url, $0.name, $0.icon) } }
            ?? [(D.desktopURL, "Desktop", NSWorkspace.shared.icon(forFile: D.desktopURL.path))]
        for (n, t) in targets.prefix(10).enumerated() { showOne(t.0, t.1, t.2, offset: CGFloat(n) * 24) }
    }

    private static func showOne(_ url: URL, _ name: String, _ icon: NSImage, offset: CGFloat) {
        let keys: Set<URLResourceKey> = [.localizedTypeDescriptionKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey,
                                         .tagNamesKey, .isDirectoryKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .isVolumeKey]
        let v = try? url.resourceValues(forKeys: keys)
        let df = DateFormatter(); df.dateStyle = .long; df.timeStyle = .short
        let bf = ByteCountFormatter(); bf.countStyle = .file

        let p = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 340, height: 250), styleMask: [.titled, .closable, .utilityWindow],
                        backing: .buffered, defer: false)
        p.title = "\(name) Info"
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.level = .floating

        let sizeValue = NSTextField(labelWithString: "Calculating…")
        var rows: [(String, NSView)] = []
        func row(_ k: String, _ s: String) { let l = NSTextField(wrappingLabelWithString: s); l.isSelectable = true; rows.append((k, l)) }
        row("Kind", v?.localizedTypeDescription ?? "—")
        rows.append(("Size", sizeValue))
        row("Where", url.deletingLastPathComponent().path)
        if let c = v?.creationDate { row("Created", df.string(from: c)) }
        if let m = v?.contentModificationDate { row("Modified", df.string(from: m)) }
        if let t = v?.tagNames, !t.isEmpty { row("Tags", t.joined(separator: ", ")) }
        if v?.isVolume == true, let total = v?.volumeTotalCapacity, let free = v?.volumeAvailableCapacity {
            row("Capacity", bf.string(fromByteCount: Int64(total)))
            row("Available", bf.string(fromByteCount: Int64(free)))
        }

        let img = NSImageView(image: icon)
        img.imageScaling = .scaleProportionallyUpOrDown
        img.widthAnchor.constraint(equalToConstant: 48).isActive = true
        img.heightAnchor.constraint(equalToConstant: 48).isActive = true
        let title = NSTextField(wrappingLabelWithString: url.lastPathComponent)
        title.font = .boldSystemFont(ofSize: 13)
        title.isSelectable = true
        let head = NSStackView(views: [img, title]); head.spacing = 10

        let grid = NSGridView(views: rows.map { k, view in
            let l = NSTextField(labelWithString: k + ":"); l.textColor = .secondaryLabelColor; l.alignment = .right
            return [l, view]
        })
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 5
        grid.column(at: 1).width = 230

        let stack = NSStackView(views: [head, grid])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        p.contentView = stack
        p.setContentSize(stack.fittingSize)
        p.center()
        p.setFrameOrigin(CGPoint(x: p.frame.minX + offset, y: p.frame.minY - offset))
        open.append(p)
        open = open.filter { $0.isVisible || $0 === p }
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)

        // Sizes of folders are added up off the main thread so a large folder does not stall the Desktop.
        // Closing the window stops the count.
        final class Flag { var stop = false; var token: NSObjectProtocol? }
        let flag = Flag()
        flag.token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: p, queue: .main) { _ in
            flag.stop = true
            if let t = flag.token { NotificationCenter.default.removeObserver(t); flag.token = nil }
        }
        DispatchQueue.global(qos: .utility).async {
            var total: Int64 = 0, count = 0
            if v?.isDirectory == true, v?.isVolume != true {
                if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]) {
                    for case let f as URL in e {
                        if flag.stop { return }
                        let r = try? f.resourceValues(forKeys: [.fileSizeKey])
                        total += Int64(r?.fileSize ?? 0); count += 1
                    }
                }
            } else { total = Int64(v?.fileSize ?? 0) }
            DispatchQueue.main.async {
                if v?.isVolume == true { sizeValue.stringValue = "—" }
                else { sizeValue.stringValue = bf.string(fromByteCount: total) + (v?.isDirectory == true ? " for \(count) items" : "") }
            }
        }
    }
}

/// Icon size, spacing, text size, sorting and which disks appear: Finder's "Show View Options" for the Desktop.
final class ViewOptions: NSObject {
    static let shared = ViewOptions()
    private var panel: NSPanel?
    private var controls: [String: NSControl] = [:]
    private let D = Desk.shared

    func show() {
        if panel == nil { build() }
        sync()
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    private func slider(_ key: String, _ lo: Double, _ hi: Double) -> NSSlider {
        let s = NSSlider(value: D.defaults.double(forKey: key), minValue: lo, maxValue: hi, target: self, action: #selector(changed(_:)))
        s.identifier = NSUserInterfaceItemIdentifier(key)
        s.isContinuous = true
        s.widthAnchor.constraint(equalToConstant: 180).isActive = true
        controls[key] = s
        return s
    }
    private func check(_ key: String, _ title: String) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: self, action: #selector(changed(_:)))
        b.identifier = NSUserInterfaceItemIdentifier(key)
        controls[key] = b
        return b
    }

    private func build() {
        let p = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 320, height: 380), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        p.title = "Desktop View Options"
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.level = .floating

        let sort = NSPopUpButton(frame: .zero, pullsDown: false)
        sort.addItems(withTitles: SortMode.allCases.map(\.title))
        sort.target = self; sort.action = #selector(changed(_:))
        sort.identifier = NSUserInterfaceItemIdentifier("sortBy")
        controls["sortBy"] = sort

        func label(_ s: String) -> NSTextField { let l = NSTextField(labelWithString: s); l.alignment = .right; return l }
        let grid = NSGridView(views: [
            [label("Sort by:"), sort],
            [label("Icon size:"), slider("iconSize", 16, 128)],
            [label("Grid spacing:"), slider("gridSpacing", 0.75, 1.8)],
            [label("Text size:"), slider("textSize", 10, 16)],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 10

        let note = NSTextField(wrappingLabelWithString: "With this on, Desktop widgets and “click wallpaper to show Desktop” work, but you cannot drag-select or right-click the bare Desktop.")
        note.font = .systemFont(ofSize: 10); note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 280

        let stack = NSStackView(views: [
            grid,
            check("snapToGrid", "Snap to grid"),
            check("showPreviews", "Show icon previews"),
            check("useStacks", "Use Stacks (piles by kind; folders stay separate)"),
            NSBox.separator(),
            NSTextField(labelWithString: "Show these on the Desktop:"),
            check("showHardDisks", "Hard disks"),
            check("showExternalDisks", "External disks"),
            check("showServers", "Connected servers"),
            check("showTrash", "Trash"),
            NSBox.separator(),
            check("passClicks", "Let clicks through the empty Desktop"),
            note,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        p.contentView = stack
        p.setContentSize(stack.fittingSize)
        p.center()
        panel = p
    }

    func sync() {
        for (key, c) in controls {
            if let s = c as? NSSlider { s.doubleValue = D.defaults.double(forKey: key) }
            else if let pop = c as? NSPopUpButton { pop.selectItem(at: SortMode.allCases.firstIndex(of: D.sortBy) ?? 0) }
            else if let b = c as? NSButton { b.state = D.defaults.bool(forKey: key) ? .on : .off }
        }
    }

    @objc private func changed(_ sender: NSControl) {
        guard let key = sender.identifier?.rawValue else { return }
        // Each icon's grid cell is noted at the old cell size first, so resizing keeps every icon's place.
        let cells = D.items.map { ($0, D.nearestCell($0.pos, $0.screen)) }
        if let s = sender as? NSSlider {
            D.defaults.set(key == "iconSize" ? (s.doubleValue / 4).rounded() * 4 : key == "textSize" ? s.doubleValue.rounded() : s.doubleValue, forKey: key)
        } else if let pop = sender as? NSPopUpButton {
            D.defaults.set(SortMode.allCases[pop.indexOfSelectedItem].rawValue, forKey: key)
        } else if let b = sender as? NSButton {
            D.defaults.set(b.state == .on, forKey: key)
        }
        if key == "passClicks" { (NSApp.delegate as? AppDelegate)?.buildWindows(force: true); return }
        if key == "snapToGrid" && D.snapToGrid { D.cleanUp(); return }
        if key == "sortBy" && D.sortBy != .none { D.arrange(D.sortBy); return }
        if key == "iconSize" || key == "gridSpacing" || key == "textSize" {
            // Keep each icon in the same grid cell as the cells grow or shrink.
            for (it, c) in cells {
                let g = D.gridCounts(it.screen)
                it.pos = D.cellOrigin(min(c.0, g.cols - 1), min(c.1, g.rows - 1), it.screen)
            }
            if D.stacksOn { D.layout() }
            D.savePositions()
            D.loadThumbnails()
            D.redraw()
            return
        }
        D.reload()
    }
}

extension NSBox {
    static func separator() -> NSBox { let b = NSBox(); b.boxType = .separator; return b }
}
