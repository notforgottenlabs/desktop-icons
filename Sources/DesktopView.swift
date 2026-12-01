// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 stone30513. Part of Desktop Icons; see LICENSE.

import AppKit
import Quartz

final class ClosureItem: NSMenuItem {
    private var run: (() -> Void)?
    convenience init(_ title: String, key: String = "", mods: NSEvent.ModifierFlags = .command, enabled: Bool = true, _ run: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: key)
        self.keyEquivalentModifierMask = mods
        self.run = run
        self.target = self
        if !enabled { self.action = nil; self.target = nil }
    }
    @objc private func fire() { run?() }
}

/// Draws one screen's Desktop icons and handles the mouse, keyboard, dragging and menus for them.
final class DesktopView: NSView, NSServicesMenuRequestor, NSDraggingSource, NSTextFieldDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    let index: Int
    private let D = Desk.shared

    private var pressed: Item?
    private var pressedWasSelected = false
    private var pressOnLabel = false
    private var pressPoint = CGPoint.zero
    private var bandStart: CGPoint?
    private var bandBase = Set<String>()
    private var band: CGRect?
    private var dropTarget: Item?
    private var renameField: NSTextField?
    private var renaming: Item?
    private var renameTimer: DispatchWorkItem?
    private var typed = ""
    private var typedAt = Date.distantPast
    private var lastContextPoint = CGPoint.zero

    init(index: Int, frame: CGRect) {
        self.index = index
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var undoManager: UndoManager? { D.undo }

    var mine: [Item] { D.items.filter { $0.screen == index } }

    /// After the Desktop is re-read every icon is a new object; point anything held from before at its replacement.
    func remap(_ new: [String: Item]) {
        pressed = pressed.flatMap { new[$0.key] }
        dropTarget = dropTarget.flatMap { new[$0.key] }
        if let r = renaming, let n = new[r.key] { renaming = n }
    }

    // MARK: drawing

    private func labelAttrs(selected: Bool) -> [NSAttributedString.Key: Any] {
        let ps = NSMutableParagraphStyle()
        ps.alignment = .center
        ps.lineBreakMode = .byWordWrapping
        var a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: D.textSize, weight: .medium),
                                                .foregroundColor: NSColor.white, .paragraphStyle: ps]
        if !selected {
            let sh = NSShadow()
            sh.shadowColor = NSColor.black.withAlphaComponent(0.85)
            sh.shadowBlurRadius = 2.5
            sh.shadowOffset = CGSize(width: 0, height: -1)
            a[.shadow] = sh
        }
        return a
    }
    private let drawOpts: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]

    /// The rectangle the name actually occupies (narrower than the cell for a short name).
    func textRect(_ it: Item) -> CGRect {
        let box = D.labelBox(it)
        let b = NSAttributedString(string: it.name, attributes: labelAttrs(selected: true)).boundingRect(with: box.size, options: drawOpts)
        let w = min(box.width, ceil(b.width) + 10), h = min(box.height, ceil(b.height) + 2)
        return CGRect(x: box.midX - w / 2, y: box.minY, width: w, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        for it in mine {
            let ir = D.iconRect(it), sel = D.selection.contains(it.key)
            if !ir.union(D.labelBox(it)).insetBy(dx: -8, dy: -8).intersects(dirtyRect) { continue }
            if sel || it === dropTarget {
                (it === dropTarget ? NSColor.controlAccentColor.withAlphaComponent(0.45) : NSColor.black.withAlphaComponent(0.28)).setFill()
                NSBezierPath(roundedRect: ir.insetBy(dx: -5, dy: -5), xRadius: 7, yRadius: 7).fill()
            }
            if it.isStack {
                // A pile: the newest file on top, up to two more peeking out behind it. An open pile is drawn faint.
                let top = Array(it.members.prefix(3))
                for (i, m) in top.enumerated().reversed() {
                    let k = CGFloat(i)
                    let r = ir.insetBy(dx: k * ir.width * 0.06, dy: k * ir.height * 0.06).offsetBy(dx: 0, dy: -k * ir.height * 0.11 + CGFloat(top.count - 1) * ir.height * 0.05)
                    m.icon.draw(in: r, from: .zero, operation: .sourceOver, fraction: it.expanded ? 0.35 : 1, respectFlipped: true,
                                hints: [.interpolation: NSImageInterpolation.high.rawValue])
                }
                if it.expanded { symbol("chevron.down.circle.fill", .white, CGRect(x: ir.midX - ir.width * 0.22, y: ir.midY - ir.height * 0.22, width: ir.width * 0.44, height: ir.height * 0.44)) }
            } else {
                it.icon.draw(in: ir, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                             hints: [.interpolation: NSImageInterpolation.high.rawValue])
            }
            if it.isAlias {
                // The small arrow Finder puts on an alias, at the bottom left of the icon.
                let s = max(14, ir.width * 0.3), b = CGRect(x: ir.minX, y: ir.maxY - s, width: s, height: s)
                NSColor.white.setFill()
                let path = NSBezierPath(roundedRect: b, xRadius: s * 0.22, yRadius: s * 0.22)
                path.fill()
                NSColor.black.withAlphaComponent(0.35).setStroke(); path.lineWidth = 0.5; path.stroke()
                symbol("arrow.up.right", .black, b.insetBy(dx: s * 0.2, dy: s * 0.2))
            }
            if it === renaming { continue }
            let tr = textRect(it), box = D.labelBox(it)
            if sel {
                NSColor.selectedContentBackgroundColor.setFill()
                NSBezierPath(roundedRect: tr, xRadius: 4, yRadius: 4).fill()
            }
            if it.label > 0 && it.label < Desk.tagColors.count {
                let dot = CGRect(x: max(it.pos.x, tr.minX - 11), y: tr.minY + (ceil(D.textSize * 1.3) - 8) / 2 + 1, width: 8, height: 8)
                Desk.tagColors[it.label].setFill()
                NSBezierPath(ovalIn: dot).fill()
                NSColor.white.withAlphaComponent(0.8).setStroke()
                NSBezierPath(ovalIn: dot).stroke()
            }
            if it.cloud > 0 {
                let side = ceil(D.textSize * 1.2)
                symbol(["icloud.and.arrow.down", "icloud", "icloud.and.arrow.up"][it.cloud - 1], .white,
                       CGRect(x: min(tr.maxX + 2, it.pos.x + D.cellSize.width - side), y: tr.minY + 1, width: side, height: side))
            }
            NSAttributedString(string: it.name, attributes: labelAttrs(selected: sel))
                .draw(with: CGRect(x: box.minX, y: box.minY + 1, width: box.width, height: box.height), options: drawOpts)
        }
        if let b = band {
            NSColor.white.withAlphaComponent(0.16).setFill(); b.fill()
            NSColor.white.withAlphaComponent(0.6).setStroke(); NSBezierPath(rect: b.insetBy(dx: 0.5, dy: 0.5)).stroke()
        }
    }

    /// Draws one of the system's line symbols in a single colour.
    private func symbol(_ name: String, _ color: NSColor, _ r: CGRect) {
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: r.height, weight: .bold).applying(.init(paletteColors: [color]))) else { return }
        let sz = img.size, k = min(r.width / max(sz.width, 1), r.height / max(sz.height, 1))
        let fit = CGRect(x: r.midX - sz.width * k / 2, y: r.midY - sz.height * k / 2, width: sz.width * k, height: sz.height * k)
        img.draw(in: fit, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    func item(at p: CGPoint) -> Item? {
        mine.reversed().first { D.iconRect($0).insetBy(dx: -4, dy: -4).contains(p) || textRect($0).contains(p) }
    }

    // MARK: mouse

    override func mouseDown(with e: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
        commitRename()
        renameTimer?.cancel()
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil)
        let cmd = e.modifierFlags.contains(.command), shift = e.modifierFlags.contains(.shift)
        if let it = item(at: p) {
            let was = D.selection.contains(it.key)
            if cmd { if was { D.selection.remove(it.key) } else { D.selection.insert(it.key) } }
            else if shift { D.selection.insert(it.key) }
            else if !was { D.selection = [it.key] }
            pressed = it; pressedWasSelected = was; pressPoint = p; pressOnLabel = textRect(it).contains(p)
            if e.clickCount == 2 && !cmd && !shift { pressed = nil; if !it.isStack { D.open(D.selectedItems) } }
        } else {
            if !cmd && !shift { D.selection = [] }
            bandStart = p; bandBase = D.selection
        }
        D.redraw()
    }

    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if let it = pressed {
            if hypot(p.x - pressPoint.x, p.y - pressPoint.y) > 4 {
                if !D.selection.contains(it.key) { D.selection.insert(it.key) }
                pressed = nil
                startDrag(e)
            }
        } else if let s = bandStart {
            let r = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
            band = r
            let hit = mine.filter { D.iconRect($0).intersects(r) || textRect($0).intersects(r) }.map(\.key)
            D.selection = bandBase.symmetricDifference(hit)
            D.redraw()
        }
    }

    override func mouseUp(with e: NSEvent) {
        let plain = e.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty
        if let it = pressed, plain, it.isStack, e.clickCount == 1 {
            // One click opens a pile into its files, or closes it again.
            pressed = nil; bandStart = nil; band = nil
            D.selection = [it.key]
            D.toggleStack(it)
            return
        }
        if let it = pressed, plain, pressedWasSelected, e.clickCount == 1 {
            if D.selection.count == 1 && pressOnLabel && !it.isSpecial {
                let work = DispatchWorkItem { [weak self, weak it] in if let it = it { self?.beginRename(it) } }
                renameTimer = work
                DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval + 0.1, execute: work)
            } else { D.selection = [it.key] }
        }
        pressed = nil; bandStart = nil; band = nil
        D.redraw()
    }

    // MARK: dragging out

    private func startDrag(_ e: NSEvent) {
        guard let win = window else { return }
        let sel = D.selectedItems
        D.dragItems = sel
        D.dragOriginScreen = win.convertPoint(toScreen: e.locationInWindow)
        let p = convert(e.locationInWindow, from: nil)
        let drags = sel.map { it -> NSDraggingItem in
            let d = NSDraggingItem(pasteboardWriter: it.url as NSURL)
            let r = it.screen == index ? D.iconRect(it) : CGRect(x: p.x - D.iconSize / 2, y: p.y - D.iconSize / 2, width: D.iconSize, height: D.iconSize)
            d.setDraggingFrame(r, contents: it.icon)
            return d
        }
        let s = beginDraggingSession(with: drags, event: e, source: self)
        s.animatesToStartingPositionsOnCancelOrFail = true
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        if D.dragItems.contains(where: \.isTrash) { return context == .withinApplication ? [.move] : [] }   // the Trash only moves around the Desktop
        if D.dragItems.contains(where: \.isVolume) { return context == .withinApplication ? [.move] : [.link, .generic] }
        return context == .withinApplication ? [.move, .copy, .link, .generic] : [.copy, .move, .link, .generic, .delete]
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation == .delete { D.trash(D.dragItems.filter { !$0.isSpecial }.map(\.url)) }
        D.dragItems = []
        D.scheduleReload()
    }

    // MARK: dropping in

    private func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let ka = (try? a.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        let kb = (try? b.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        return ka != nil && ka == kb
    }
    private func fileOp(_ s: NSDraggingInfo, dest: URL, urls: [URL]) -> NSDragOperation {
        let mask = s.draggingSourceOperationMask
        if mask == .copy { return .copy }
        if mask == .link { return .link }
        let want: NSDragOperation = urls.allSatisfy({ sameVolume($0, dest) }) ? .move : .copy
        if mask.contains(want) { return want }
        if mask.contains(.copy) { return .copy }
        return mask.contains(.generic) ? want : []
    }
    private func dropPlan(_ s: NSDraggingInfo) -> (NSDragOperation, Item?) {
        let p = convert(s.draggingLocation, from: nil)
        let internalDrag = s.draggingSource is DesktopView
        let urls = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if urls.isEmpty { return ([], nil) }
        if internalDrag && D.dragItems.contains(where: \.isTrash) { return (.move, nil) }
        if let t = item(at: p), !(internalDrag && D.dragItems.contains { $0 === t }) {
            if t.isTrash {
                let mask = s.draggingSourceOperationMask
                return (internalDrag || !mask.intersection([.move, .generic, .delete]).isEmpty ? .move : [], t)
            }
            if t.isApp { return (.generic, t) }
            if t.isFolderLike { return (fileOp(s, dest: D.resolved(t.url, mount: false), urls: urls), t) }
        }
        let mask = s.draggingSourceOperationMask
        if internalDrag && mask != .copy && mask != .link { return (.move, nil) }
        return (fileOp(s, dest: D.desktopURL, urls: urls), nil)
    }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { draggingUpdated(s) }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation {
        let (op, t) = dropPlan(s)
        if t !== dropTarget { dropTarget = t; needsDisplay = true }
        return op
    }
    override func draggingExited(_ s: NSDraggingInfo?) { dropTarget = nil; needsDisplay = true }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        let (op, target) = dropPlan(s)
        dropTarget = nil; needsDisplay = true
        guard !op.isEmpty, let win = window else { return false }
        let urls = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if let t = target, t.isTrash {
            // Dropped on the Trash: files go to the Trash, a disk is ejected, as in Finder.
            if s.draggingSource is DesktopView {
                D.eject(D.dragItems.filter(\.isVolume))
                D.trash(D.dragItems.filter { !$0.isSpecial }.map(\.url))
            } else { D.trash(urls) }
            return true
        }
        if let t = target {
            if t.isApp { D.open(urls, with: t.url) } else { D.transfer(urls, to: D.resolved(t.url), op: op) }
            return true
        }
        if s.draggingSource is DesktopView && op == .move {
            D.reposition(to: self, dropScreenPoint: win.convertPoint(toScreen: s.draggingLocation))
            return true
        }
        D.transfer(urls, to: D.desktopURL, op: op, dropAt: (index, convert(s.draggingLocation, from: nil)))
        return true
    }

    // MARK: keyboard

    override func keyDown(with e: NSEvent) {
        let cmd = e.modifierFlags.contains(.command)
        switch e.keyCode {
        case 36, 76: if !cmd, D.selection.count == 1, let it = mine.first(where: { D.selection.contains($0.key) }) { beginRename(it) }
        case 49: toggleQuickLook()
        case 53: D.selection = []; D.redraw()
        case 48: stepAlphabetical(e.modifierFlags.contains(.shift) ? -1 : 1)
        case 123: arrow(-1, 0, extend: e.modifierFlags.contains(.shift))
        case 124: arrow(1, 0, extend: e.modifierFlags.contains(.shift))
        case 125: arrow(0, 1, extend: e.modifierFlags.contains(.shift))
        case 126: arrow(0, -1, extend: e.modifierFlags.contains(.shift))
        default:
            guard !cmd, let chars = e.characters, !chars.isEmpty, chars.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 }) else { return }
            if Date().timeIntervalSince(typedAt) > 1.0 { typed = "" }
            typed += chars.lowercased(); typedAt = Date()
            let list = D.sorted(mine, by: .name)
            if let hit = list.first(where: { $0.name.lowercased().hasPrefix(typed) }) ?? list.first(where: { $0.name.lowercased() >= typed }) {
                D.selection = [hit.key]; D.redraw()
            }
        }
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.isKeyWindow == true, renameField == nil, e.modifierFlags.contains(.command) else { return false }
        let shift = e.modifierFlags.contains(.shift), opt = e.modifierFlags.contains(.option)
        let sel = D.selectedItems
        switch e.keyCode {
        case 51: D.trash(sel.filter { !$0.isSpecial }.map(\.url)); return true          // ⌘⌫
        case 125: D.open(sel); return true                                              // ⌘↓
        default: break
        }
        switch (e.charactersIgnoringModifiers ?? "").lowercased() {
        case "o": D.open(sel)
        case "a": D.selection = Set(mine.map(\.key)); D.redraw()
        case "c": D.copyToClipboard(sel)
        case "v": D.paste(move: opt)
        case "d": D.duplicate(sel)
        case "z": if shift { if D.undo.canRedo { D.undo.redo() } } else if D.undo.canUndo { D.undo.undo() }
        case "i": InfoPanel.show(sel.isEmpty ? nil : sel)
        case "n": if shift { makeFolder(at: nil) } else { return false }
        case "e": D.eject(sel)
        case "y": toggleQuickLook()
        case "j": ViewOptions.shared.show()
        case "r": D.revealInBrowser(sel)
        default: return false
        }
        return true
    }

    private func arrow(_ dx: CGFloat, _ dy: CGFloat, extend: Bool) {
        let list = mine
        guard let cur = list.last(where: { D.selection.contains($0.key) }) else {
            if let first = D.sorted(list, by: .name).first { D.selection = [first.key]; D.redraw() }
            return
        }
        var best: Item?, bestScore = CGFloat.greatestFiniteMagnitude
        for it in list where it !== cur {
            let vx = it.pos.x - cur.pos.x, vy = it.pos.y - cur.pos.y
            let along = vx * dx + vy * dy, across = abs(vx * dy) + abs(vy * dx)
            if along <= 1 { continue }
            let score = along + across * 2.5
            if score < bestScore { bestScore = score; best = it }
        }
        if let b = best { if extend { D.selection.insert(b.key) } else { D.selection = [b.key] }; D.redraw() }
    }
    private func stepAlphabetical(_ step: Int) {
        let list = D.sorted(mine, by: .name)
        guard !list.isEmpty else { return }
        let i = list.firstIndex { D.selection.contains($0.key) }
        let n = i.map { ($0 + step + list.count) % list.count } ?? 0
        D.selection = [list[n].key]; D.redraw()
    }

    // Edit-menu commands, so Copy, Paste and Select All in the top menu act on the icons.
    @objc func copy(_ sender: Any?) { D.copyToClipboard(D.selectedItems) }
    @objc func paste(_ sender: Any?) { D.paste(move: false) }
    override func selectAll(_ sender: Any?) { D.selection = Set(mine.map(\.key)); D.redraw() }

    // MARK: rename

    func beginRename(_ it: Item) {
        guard !it.isSpecial, renameField == nil else { return }
        renaming = it
        let box = D.labelBox(it)
        let f = NSTextField(frame: CGRect(x: box.minX - 4, y: box.minY - 1, width: box.width + 8, height: box.height + 4))
        f.stringValue = it.url.lastPathComponent
        f.font = .systemFont(ofSize: D.textSize)
        f.alignment = .center
        f.isBordered = true
        f.focusRingType = .exterior
        f.delegate = self
        f.cell?.wraps = true
        f.cell?.isScrollable = false
        addSubview(f)
        renameField = f
        window?.makeFirstResponder(f)
        let stem = (it.url.lastPathComponent as NSString).deletingPathExtension
        f.currentEditor()?.selectedRange = NSRange(location: 0, length: (it.isDir && !it.isPackage ? it.url.lastPathComponent : stem).utf16.count)
        needsDisplay = true
    }
    func commitRename(cancel: Bool = false) {
        guard let f = renameField, let it = renaming else { return }
        let text = f.stringValue
        renameField = nil; renaming = nil
        f.delegate = nil
        f.removeFromSuperview()
        window?.makeFirstResponder(self)
        if !cancel { D.rename(it, to: text) }
        needsDisplay = true
    }
    func controlTextDidEndEditing(_ obj: Notification) { commitRename() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) { commitRename(cancel: true); return true }
        if sel == #selector(NSResponder.insertNewline(_:)) { commitRename(); return true }
        return false
    }

    // MARK: Quick Look

    func toggleQuickLook() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists() && panel.isVisible { panel.orderOut(nil) }
        else if !D.selection.isEmpty { panel.makeKeyAndOrderFront(nil) }
    }
    func selectionChanged() {
        if QLPreviewPanel.sharedPreviewPanelExists(), let p = QLPreviewPanel.shared(), p.isVisible, p.dataSource === self { p.reloadData() }
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = self; panel.delegate = self }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil; panel.delegate = nil }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { D.selectedItems.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt i: Int) -> QLPreviewItem! {
        let s = D.selectedItems
        return i < s.count ? s[i].url as NSURL : nil
    }
    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        guard let u = item.previewItemURL, let it = mine.first(where: { $0.url == u }), let win = window else { return .zero }
        return win.convertToScreen(convert(D.iconRect(it), to: nil))
    }
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        if event.type == .keyDown { keyDown(with: event); return true }
        return false
    }

    // MARK: Services

    // These two let macOS offer other apps' Services (for example "New Terminal at Folder") for the selected icons.
    private var serviceURLs: [URL] { D.selectedItems.filter { !$0.isTrash }.map(\.url) }
    private static let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        if returnType == nil, let t = sendType, [.fileURL, .string, DesktopView.filenamesType].contains(t), !serviceURLs.isEmpty { return self }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }
    func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let urls = serviceURLs
        guard !urls.isEmpty else { return false }
        pboard.clearContents()
        guard pboard.writeObjects(urls as [NSURL]) else { return false }
        pboard.addTypes([DesktopView.filenamesType, .string], owner: nil)
        pboard.setPropertyList(urls.map(\.path), forType: DesktopView.filenamesType)
        pboard.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
        return true
    }

    // MARK: menus

    private func makeFolder(at p: CGPoint?) {
        if let u = D.newFolder(at: p.map { (index, CGPoint(x: $0.x - D.cellSize.width / 2, y: $0.y - D.iconSize / 2)) }) {
            DispatchQueue.main.async { [weak self] in
                if let it = self?.D.items.first(where: { $0.url.path == u.path }) { self?.beginRename(it) }
            }
        }
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
        commitRename()
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil)
        lastContextPoint = p
        if let it = item(at: p) {
            if !D.selection.contains(it.key) { D.selection = [it.key] }
            D.redraw()
            return itemMenu(D.selectedItems, clicked: it)
        }
        D.selection = []; D.redraw()
        return backgroundMenu(at: p)
    }

    private func itemMenu(_ sel: [Item], clicked: Item) -> NSMenu {
        let m = NSMenu()
        if clicked.isTrash && sel.count == 1 {
            m.addItem(ClosureItem("Open") { self.D.open(sel) })
            m.addItem(.separator())
            m.addItem(ClosureItem("Empty Trash…", enabled: D.trashFull) { self.D.emptyTrash() })
            return m
        }
        let files = sel.filter { !$0.isSpecial }
        let urls = files.map(\.url)
        let stack = clicked.isStack ? clicked : nil
        let clicked = clicked.isStack ? clicked.members[0] : clicked   // a pile's menu acts on its files
        if let s = stack {
            m.addItem(ClosureItem(s.expanded ? "Collapse Stack" : "Expand Stack") { self.D.toggleStack(s) })
            m.addItem(.separator())
        }
        m.addItem(ClosureItem("Open") { self.D.open(sel) })
        if !files.isEmpty, files.allSatisfy({ !$0.isFolderLike }) {
            let ow = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let apps = NSWorkspace.shared.urlsForApplications(toOpen: clicked.url)
            let def = NSWorkspace.shared.urlForApplication(toOpen: clicked.url)
            for (i, app) in ([def].compactMap { $0 } + apps.filter { $0 != def }).prefix(20).enumerated() {
                let title = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "") + (i == 0 && def != nil ? " (default)" : "")
                let mi = ClosureItem(title) { self.D.open(urls, with: app) }
                let img = NSWorkspace.shared.icon(forFile: app.path); img.size = CGSize(width: 16, height: 16); mi.image = img
                sub.addItem(mi)
                if i == 0 && def != nil { sub.addItem(.separator()) }
            }
            if !sub.items.isEmpty { sub.addItem(.separator()) }
            sub.addItem(ClosureItem("Other…") {
                let op = NSOpenPanel()
                op.directoryURL = URL(fileURLWithPath: "/Applications")
                op.allowedContentTypes = [.application]
                NSApp.activate(ignoringOtherApps: true)
                if op.runModal() == .OK, let app = op.url { self.D.open(urls, with: app) }
            })
            ow.submenu = sub
            m.addItem(ow)
        }
        m.addItem(ClosureItem("Show in \(D.fileBrowserName)") { self.D.revealInBrowser(sel) })
        m.addItem(.separator())
        if sel.contains(where: \.isVolume) { m.addItem(ClosureItem("Eject") { self.D.eject(sel) }) }
        if !files.isEmpty {
            m.addItem(ClosureItem("Move to Trash") { self.D.trash(urls) })
            m.addItem(.separator())
        }
        m.addItem(ClosureItem("Get Info") { InfoPanel.show(sel) })
        if files.count == 1, sel.count == 1, stack == nil { m.addItem(ClosureItem("Rename") { self.beginRename(clicked) }) }
        if !files.isEmpty {
            m.addItem(ClosureItem(files.count == 1 ? "Compress “\(files[0].name)”" : "Compress \(files.count) Items") { self.D.compress(files) })
            m.addItem(ClosureItem("Duplicate") { self.D.duplicate(files) })
            m.addItem(ClosureItem("Make Alias") { self.D.makeAlias(files) })
        }
        m.addItem(ClosureItem("Quick Look") { self.toggleQuickLook() })
        m.addItem(.separator())
        m.addItem(ClosureItem("Copy") { self.D.copyToClipboard(sel) })
        if !files.isEmpty {
            m.addItem(ClosureItem("Share…") {
                let picker = NSSharingServicePicker(items: urls)
                picker.show(relativeTo: self.D.iconRect(stack ?? clicked), of: self, preferredEdge: .minY)
            })
            m.addItem(.separator())
            let tags = NSMenuItem(title: "Tags", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for n in [6, 7, 5, 2, 4, 3, 1] {
                let mi = ClosureItem(Desk.tagNames[n]) { self.D.setTag(n, on: files) }
                let img = NSImage(size: CGSize(width: 12, height: 12), flipped: false) { r in
                    Desk.tagColors[n].setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill(); return true
                }
                mi.image = img
                mi.state = files.allSatisfy({ $0.label == n }) ? .on : .off
                sub.addItem(mi)
            }
            sub.addItem(.separator())
            sub.addItem(ClosureItem("Remove Tag") { self.D.setTag(0, on: files) })
            tags.submenu = sub
            m.addItem(tags)
        }
        if !D.stacksOn {
            m.addItem(.separator())
            m.addItem(ClosureItem("Clean Up Selection") { self.D.cleanUp(sel) })
        }
        return m
    }

    private func backgroundMenu(at p: CGPoint) -> NSMenu {
        let m = NSMenu()
        m.addItem(ClosureItem("New Folder") { self.makeFolder(at: p) })
        m.addItem(ClosureItem("Paste", enabled: !D.clipboardFiles.isEmpty) { self.D.paste(move: false) })
        m.addItem(.separator())
        m.addItem(ClosureItem("Get Info") { InfoPanel.show(nil) })
        m.addItem(ClosureItem("Open Desktop in \(D.fileBrowserName)") {
            if let b = self.D.fileBrowserURL { self.D.open([self.D.desktopURL], with: b) }
        })
        m.addItem(ClosureItem("Change Wallpaper…") {
            if let u = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") { NSWorkspace.shared.open(u) }
        })
        m.addItem(.separator())
        let stacks = ClosureItem("Use Stacks") {
            self.D.defaults.set(!self.D.stacksOn, forKey: "useStacks")
            self.D.reload(); ViewOptions.shared.sync()
        }
        stacks.state = D.stacksOn ? .on : .off
        m.addItem(stacks)
        if D.stacksOn {
            let by = NSMenuItem(title: "Group Stacks By", action: nil, keyEquivalent: "")
            let bs = NSMenu()
            for mode in StackMode.allCases {
                let mi = ClosureItem(mode.title) {
                    self.D.defaults.set(mode.rawValue, forKey: "stackBy"); self.D.expandedStacks = []
                    self.D.reload()
                }
                mi.state = D.stackBy == mode ? .on : .off
                bs.addItem(mi)
            }
            by.submenu = bs
            m.addItem(by)
        }
        let sort = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: "")
        let ss = NSMenu()
        for mode in SortMode.allCases {
            let mi = ClosureItem(mode.title) {
                self.D.defaults.set(mode.rawValue, forKey: "sortBy")
                if mode != .none { self.D.arrange(mode) }
                ViewOptions.shared.sync()
            }
            mi.state = D.sortBy == mode ? .on : .off
            ss.addItem(mi)
            if mode == .none { ss.addItem(.separator()) }
        }
        sort.submenu = ss
        m.addItem(sort)
        m.addItem(ClosureItem("Clean Up") { self.D.cleanUp() })
        let cub = NSMenuItem(title: "Clean Up By", action: nil, keyEquivalent: "")
        let cs = NSMenu()
        for mode in SortMode.allCases where mode != .none {
            cs.addItem(ClosureItem(mode.title) {
                let before = self.D.snapshot()
                self.D.arrange(mode)
                self.D.registerPositionUndo(before, name: "Clean Up")
            })
        }
        cub.submenu = cs
        m.addItem(cub)
        m.addItem(ClosureItem("Show View Options") { ViewOptions.shared.show() })
        m.addItem(.separator())
        if D.undo.canUndo { m.addItem(ClosureItem("Undo \(D.undo.undoActionName)") { self.D.undo.undo() }) }
        if D.undo.canRedo { m.addItem(ClosureItem("Redo \(D.undo.redoActionName)") { self.D.undo.redo() }) }
        let app = NSMenuItem(title: "Desktop Icons", action: nil, keyEquivalent: "")
        let asub = NSMenu()
        let login = ClosureItem("Start at Login") { LoginItem.toggle() }
        login.state = LoginItem.isOn ? .on : .off
        asub.addItem(login)
        asub.addItem(ClosureItem("Refresh") { self.D.reload() })
        asub.addItem(.separator())
        asub.addItem(ClosureItem("Quit Desktop Icons") { NSApp.terminate(nil) })
        app.submenu = asub
        m.addItem(app)
        return m
    }
}
