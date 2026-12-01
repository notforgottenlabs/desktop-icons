// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 stone30513. Part of Desktop Icons; see LICENSE.

import AppKit

/// Stress test. Runs only against a scratch folder (DESKTOP_ICONS_DIR) and only from a copy of the program
/// outside the app bundle, so it can touch neither the real Desktop nor the real app's saved settings.
func runStress() -> Never {
    let D = Desk.shared
    guard ProcessInfo.processInfo.environment["DESKTOP_ICONS_DIR"] != nil, Bundle.main.bundleIdentifier == nil else {
        print("refused: needs DESKTOP_ICONS_DIR and must run outside the app bundle"); exit(2)
    }
    let fm = FileManager.default, dir = D.desktopURL
    D.quietErrors = []
    D.areaOverride = CGRect(x: 8, y: 33, width: 1424, height: 780)
    D.defaults.removeObject(forKey: "positions")
    D.defaults.set(false, forKey: "showPreviews")
    D.defaults.set(false, forKey: "showTrash")     // off until test 15, so the counts in tests 1 to 14 are files only
    D.defaults.set(false, forKey: "useStacks")
    D.defaults.set("kind", forKey: "stackBy")
    func mk(_ path: String, _ d: Data? = nil) { let fd = Darwin.open(path, O_CREAT | O_WRONLY, 0o644); if fd < 0 { print("  CREATE FAILED \(path) errno \(errno)"); return }; if let d = d { d.withUnsafeBytes { _ = Darwin.write(fd, $0.baseAddress, d.count) } }; close(fd) }
    func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func timed(_ label: String, _ f: () -> Void) { let t = Date(); f(); print(String(format: "  %-44@ %7.0f ms", label as NSString, Date().timeIntervalSince(t) * 1000)) }
    func distinctSpots() -> Int { Set(D.items.map { "\($0.screen):\(Int($0.pos.x)):\(Int($0.pos.y))" }).count }
    var alertsSeen = 0
    func errs(_ label: String) { pump(0.7); print("  errors after \(label): \(D.quietErrors!.count) in \(D.alertsShown - alertsSeen) alert(s)\(D.quietErrors!.first.map { " e.g. " + $0 } ?? "")"); D.quietErrors = []; alertsSeen = D.alertsShown }
    func savedCount() -> Int { (D.defaults.dictionary(forKey: "positions") ?? [:]).count }
    let g = D.gridCounts(0)
    print("grid holds \(g.cols * g.rows) icons (\(g.cols) x \(g.rows))")

    print("1. volume")
    for n in [60, 300, 3000] {
        for i in 0..<n { mk(dir.appendingPathComponent(String(format: "file-%04d.txt", i)).path, Data("x".utf8)) }
        timed("load \(n) files") { D.reload() }
        print("     items \(D.items.count), distinct icon spots \(distinctSpots()), hidden under another icon \(D.items.count - distinctSpots())")
    }
    timed("second load of 3000 (positions saved)") { D.reload() }
    for m in SortMode.allCases where m != .none { timed("sort 3000 by \(m.rawValue)") { D.arrange(m) } }
    timed("clean up 3000") { D.cleanUp() }
    print("     saved positions: \(savedCount())")

    print("2. shrink back to 40 files")
    for i in 40..<3000 { try? fm.removeItem(at: dir.appendingPathComponent(String(format: "file-%04d.txt", i))) }
    D.reload(); D.pruneSaved(); D.cleanUp()
    print("     items \(D.items.count), distinct spots \(distinctSpots()), saved positions held (want 40): \(savedCount())")

    print("2b. snap to grid: drop one icon on another (40 icons, 72 cells)")
    D.defaults.set(true, forKey: "snapToGrid")
    let two = Array(D.items.prefix(2))
    two[0].pos = CGPoint(x: two[1].pos.x + 10, y: two[1].pos.y + 10)
    D.dragItems = [two[0]]
    let spotsBefore = distinctSpots()
    D.settle([two[0]])   // the same snap the drop performs (Desk.reposition -> settle)
    print("     same spot as the other icon: \(two[0].pos == two[1].pos) (distinct spots \(spotsBefore) -> \(distinctSpots()))")
    D.defaults.set(false, forKey: "snapToGrid")
    print("3. odd names")
    let odd = ["-T", "-TT touch PWNED", "emoji 🎉📁", "line\nbreak", "vol:x", String(repeating: "L", count: 250), "  spaces  ", "a:b", "ünïcödé", "tab\there"]
    for n in odd { mk(dir.appendingPathComponent(n).path, Data("x".utf8)) }
    D.reload()
    print("     created \(odd.count), listed \(odd.filter { n in D.items.contains { $0.url.lastPathComponent == n } }.count)")

    print("4. file actions")
    let folder = D.newFolder()!
    print("     new folder: \(folder.lastPathComponent)")
    D.newFolder(); D.reload()
    print("     second new folder: \(D.items.filter { $0.name.hasPrefix("untitled folder") }.map(\.name).sorted())")
    if let it = D.items.first(where: { $0.url.lastPathComponent == "file-0001.txt" }) {
        D.rename(it, to: "renamed.txt"); D.reload()
        print("     rename: \(fm.fileExists(atPath: dir.appendingPathComponent("renamed.txt").path))")
        D.undo.undo(); D.reload()
        print("     undo rename: \(fm.fileExists(atPath: dir.appendingPathComponent("file-0001.txt").path))")
        D.undo.redo(); D.reload()
        print("     redo rename: \(fm.fileExists(atPath: dir.appendingPathComponent("renamed.txt").path))")
    }
    if let it = D.items.first(where: { $0.url.lastPathComponent == "file-0002.txt" }) { D.rename(it, to: "file-0003.txt") }
    errs("rename onto a taken name (1 expected)")
    if let it = D.items.first(where: { $0.url.lastPathComponent == "file-0002.txt" }) { D.rename(it, to: ".gone"); D.reload()
        print("     rename to a dot name refused, file kept its name: \(fm.fileExists(atPath: dir.appendingPathComponent("file-0002.txt").path) && !fm.fileExists(atPath: dir.appendingPathComponent(".gone").path))") }
    errs("dot rename (1 expected)")
    try? fm.createDirectory(at: dir.appendingPathComponent("v1.2"), withIntermediateDirectories: false)
    D.reload()
    D.duplicate(D.items.filter { ["v1.2", "file-0005.txt"].contains($0.url.lastPathComponent) }); D.reload()
    print("     duplicates named: \(D.items.map(\.url.lastPathComponent).filter { $0.contains(" copy") }.sorted())")

    print("5. tags")
    let tagged = dir.appendingPathComponent("file-0006.txt")
    try? (tagged as NSURL).setResourceValue(["Project X", "Red"], forKey: .tagNamesKey)
    D.reload()
    if let it = D.items.first(where: { $0.url.lastPathComponent == "file-0006.txt" }) { D.setTag(4, on: [it]) } else { print("     item not found") }
    print("     had [Project X, Red], after choosing Blue: \((try? URL(fileURLWithPath: tagged.path).resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? [])")

    print("6. copy 300 files in, then undo")
    let src = dir.deletingLastPathComponent().appendingPathComponent("stress-src")
    try? fm.createDirectory(at: src, withIntermediateDirectories: true)
    var urls: [URL] = []
    for i in 0..<300 { let u = src.appendingPathComponent("in-\(i).dat"); mk(u.path, Data(count: 4096)); urls.append(u) }
    let before = D.items.count
    timed("copy 300 files") { D.transfer(urls, to: dir, op: .copy); var n = 0; while n < 200 { pump(0.05); n += 1; if (try? fm.contentsOfDirectory(atPath: dir.path))?.filter({ $0.hasPrefix("in-") }).count == 300 { break } } }
    pump(0.4); D.reload()
    print("     items before \(before), after \(D.items.count)")
    D.transfer(urls, to: dir, op: .copy); pump(1.5); D.reload()
    print("     same copy again: \(D.items.count) items, e.g. \(D.items.map(\.url.lastPathComponent).filter { $0.hasPrefix("in-0") }.sorted())")
    D.undo.undo(); pump(0.5); D.reload()
    print("     after undo: \(D.items.count) items")
    errs("undo copy (moves copies to the Trash)")

    print("7. move 300 files in and undo")
    D.transfer(urls, to: dir, op: .move); pump(1.5); D.reload()
    print("     source folder left with \((try? fm.contentsOfDirectory(atPath: src.path))?.count ?? -1) files")
    D.undo.undo(); pump(0.5)
    print("     after undo source has \((try? fm.contentsOfDirectory(atPath: src.path))?.count ?? -1) files")
    errs("move and undo")

    print("8. compress several, including the odd names")
    D.reload()
    D.compress(D.items.filter { odd.contains($0.url.lastPathComponent) || $0.url.lastPathComponent == "file-0007.txt" })
    pump(3)
    print("     Archive.zip made: \(fm.fileExists(atPath: dir.appendingPathComponent("Archive.zip").path)); PWNED file appeared: \(fm.fileExists(atPath: dir.appendingPathComponent("PWNED").path))")
    let zi = Process(), pipe = Pipe()
    zi.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo"); zi.arguments = ["-1", dir.appendingPathComponent("Archive.zip").path]; zi.standardOutput = pipe
    try? zi.run(); let listed = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); zi.waitUntilExit()
    let inZip = listed.split(separator: "\n").count
    print("     files inside the archive: \(inZip) of \(odd.count + 1); holds -T: \(listed.contains("-T\n")), holds '-TT touch PWNED': \(listed.contains("-TT touch PWNED"))")
    errs("compress")

    print("9. churn: 10 rounds of add, reload, delete, reload")
    timed("churn") { for i in 0..<10 { let u = dir.appendingPathComponent("churn-\(i)"); mk(u.path, nil); D.reload(); try? fm.removeItem(at: u); D.reload() } }
    print("     saved positions now: \(savedCount()) for \(D.items.count) items")

    print("10. reload while a drag is in progress")
    if let it = D.items.first(where: { $0.url.lastPathComponent == "file-0010.txt" }) {
        let start = it.pos
        D.dragItems = [it]; D.reload()
        D.dragItems[0].pos = CGPoint(x: start.x - 300, y: start.y)   // what the drop does to the dragged icon
        D.savePositions(); D.reload()
        let now = D.items.first { $0.url.lastPathComponent == "file-0010.txt" }!.pos
        print("     icon moved by the drop: \(now != start)")
    }
    print("11. tags, read back with a fresh look at the file")
    let t2 = dir.appendingPathComponent("file-0008.txt")
    try? (URL(fileURLWithPath: t2.path) as NSURL).setResourceValue(["Project X", "Red"], forKey: .tagNamesKey)
    D.reload()
    if let it = D.items.first(where: { $0.url.lastPathComponent == "file-0008.txt" }) { D.setTag(4, on: [it]) } else { print("     item not found") }
    print("     had [Project X, Red], after choosing Blue: \((try? URL(fileURLWithPath: t2.path).resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? [])")

    print("12. does the Desktop watcher notice changes")
    D.startWatching(); pump(0.5)
    func sizeShown() -> Int64 { D.items.first { $0.url.lastPathComponent == "file-0009.txt" }?.size ?? -1 }
    let s0 = sizeShown()
    if let h = FileHandle(forWritingAtPath: dir.appendingPathComponent("file-0009.txt").path) { h.seekToEndOfFile(); h.write(Data(count: 5000)); h.closeFile() }
    pump(2.0)
    print("     file grew in place: size shown before \(s0), after \(sizeShown()) (real size 5001)")
    let c0 = D.items.count
    mk(dir.appendingPathComponent("watched-new.txt").path, nil); pump(1.0)
    print("     new file added: items \(c0) -> \(D.items.count)")
    print("     second watch accepted by macOS: \(D.streamStarted), reports received: \(D.streamEvents)")

    print("13. a server that stops answering")
    D.volumeLister = { Thread.sleep(forTimeInterval: 3); return [] }
    D.refreshVolumes(); D.refreshVolumes()
    timed("refresh while the disk read is stalled") { D.reload() }
    let n13 = D.items.count
    mk(dir.appendingPathComponent("during-stall.txt").path, nil); pump(1.0)
    print("     new file shown while stalled: \(D.items.count == n13 + 1)")
    pump(7.0)
    print("     icons intact after both stalled reads returned: \(D.items.count == n13 + 1)")

    print("14. Start at Login file")
    let agent = dir.deletingLastPathComponent().appendingPathComponent("agent.plist")
    try? PropertyListSerialization.data(fromPropertyList: LoginItem.agent(program: "/Users/x/Applications/Desktop Icons.app/Contents/MacOS/Desktop Icons"), format: .xml, options: 0).write(to: agent)
    let lint = Process(); lint.executableURL = URL(fileURLWithPath: "/usr/bin/plutil"); lint.arguments = ["-lint", agent.path]
    try? lint.run(); lint.waitUntilExit()
    print("     file is valid: \(lint.terminationStatus == 0); refused from the build folder: \(!LoginItem.isInstalled("/Users/x/workspace/desktop-icons/build/Desktop Icons.app")); allowed from Applications: \(LoginItem.isInstalled("/Users/x/Applications/Desktop Icons.app"))")

    print("15. Trash icon (a scratch Trash folder, never the real one)")
    let trashDir = D.trashURL
    print("     scratch Trash in use: \(trashDir.path.hasSuffix("desk-stress/trash"))")
    guard trashDir.path.hasSuffix("desk-stress/trash") else { print("stopped: not the scratch Trash"); exit(3) }
    try? fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
    let n15 = D.items.count
    D.defaults.set(true, forKey: "showTrash"); D.reload()
    let tr = { D.items.first(where: \.isTrash) }
    print("     icon added: \(D.items.count == n15 + 1), named \(tr()?.name ?? "-"), shows full: \(D.trashFull), own spot: \(distinctSpots() == D.items.count)")
    mk(trashDir.appendingPathComponent("old-1.txt").path, Data("x".utf8)); mk(trashDir.appendingPathComponent("old-2.txt").path, Data("x".utf8)); mk(trashDir.appendingPathComponent(".DS_Store").path, nil)
    D.reload()
    print("     after two files land in it, shows full: \(D.trashFull)")
    if let t = tr() {
        D.rename(t, to: "Bin"); D.duplicate([t]); D.makeAlias([t]); D.setTag(4, on: [t]); D.compress([t]); pump(1.5); D.reload()
        print("     rename, duplicate, alias, tag and compress on the Trash icon did nothing: \(fm.fileExists(atPath: trashDir.path) && D.items.count == n15 + 1 && tr()?.name == "Trash" && tr()?.label == 0)")
    }
    D.emptyTrash(); pump(1.0)
    print("     Empty Trash: files left \(D.trashEntries(trashDir)?.count ?? -1), shows full: \(D.trashFull), Desktop items untouched: \(D.items.count == n15 + 1)")
    errs("trash")

    print("16. changing a file's extension asks first")
    mk(dir.appendingPathComponent("notes.txt").path, Data("x".utf8)); D.reload()
    var asked = 0
    func has(_ n: String) -> Bool { fm.fileExists(atPath: dir.appendingPathComponent(n).path) }
    func ren(_ from: String, _ to: String) { if let it = D.items.first(where: { $0.url.lastPathComponent == from }) { D.rename(it, to: to) } else { print("     \(from) not found") }; D.reload() }
    D.extensionAnswer = { _, _ in asked += 1; return false }
    ren("notes.txt", "todo.md")
    print("     answered Keep: became todo.txt: \(has("todo.txt") && !has("todo.md")), asked \(asked) time(s)")
    D.extensionAnswer = { _, _ in asked += 1; return true }
    ren("todo.txt", "todo.md")
    print("     answered Use: became todo.md: \(has("todo.md")), asked \(asked) time(s)")
    asked = 0
    ren("todo.md", "plan.md"); ren("plan.md", "plan.MD"); ren("v1.2", "v1.3"); ren("plan.MD", "plan v2.1 final.MD")
    print("     same extension, capitals only, and a folder with a dot: asked \(asked) time(s) (want 0); renamed: \(has("plan v2.1 final.MD") && has("v1.3"))")
    D.extensionAnswer = { _, _ in asked += 1; return false }
    ren("plan v2.1 final.MD", "plan"); 
    print("     removing the extension, answered Keep: \(has("plan.MD")), asked \(asked) time(s) (want 1)")
    D.extensionAnswer = nil
    errs("extension")

    print("17. Stacks")
    for n in ["Screenshot 1.png", "Screenshot 2.png", "Screenshot 3.png", "photo.jpg", "a.pdf", "b.pdf", "song.mp3"] { mk(dir.appendingPathComponent(n).path, Data("x".utf8)) }
    D.reload()
    let savedBefore = (D.defaults.dictionary(forKey: "positions") ?? [:]) as NSDictionary
    let looseBefore = D.items.count, foldersBefore = D.items.filter { $0.isDir && !$0.isPackage && !$0.isSpecial }.count
    D.defaults.set(true, forKey: "useStacks"); timed("turn Stacks on") { D.reload() }
    let piles = D.items.filter(\.isStack)
    print("     \(looseBefore) icons became \(D.items.count): piles \(piles.map { "\($0.name) \($0.members.count)" })")
    print("     every file is in a pile or loose, none lost: \(piles.reduce(0) { $0 + $1.members.count } + D.items.filter { !$0.isStack }.count == D.files.count)")
    print("     folders left loose: \(D.items.filter { $0.isDir && !$0.isPackage && !$0.isSpecial }.count) of \(foldersBefore); single photo and song left loose: \(D.items.contains { $0.name == "photo.jpg" } && D.items.contains { $0.name == "song.mp3" })")
    print("     each icon has its own spot: \(distinctSpots() == D.items.count); Trash in the bottom-right corner: \(tr()?.pos == D.cellOrigin(0, D.gridCounts(0).rows - 1, 0))")
    if let pdf = piles.first(where: { $0.name == "PDF Documents" }) {
        let c = D.items.count
        D.selection = [pdf.key]
        print("     a selected pile stands for its files: \(D.selectedItems.map(\.name).sorted())")
        D.toggleStack(pdf)
        print("     opened the PDF pile: icons \(c) -> \(D.items.count), own spots: \(distinctSpots() == D.items.count)")
        D.reload()
        print("     still open after a refresh: \(D.items.first { $0.key == pdf.key }?.expanded == true)")
        if let again = D.items.first(where: { $0.key == pdf.key }) { D.toggleStack(again) }
        print("     closed again: icons \(D.items.count)")
    } else { print("     PDF pile missing") }
    D.cleanUp(); D.arrange(.name); D.savePositions()
    for mode in StackMode.allCases { D.defaults.set(mode.rawValue, forKey: "stackBy"); D.reload(); print("     grouped by \(mode.title): \(D.items.filter(\.isStack).map { "\($0.name) \($0.members.count)" })") }
    D.defaults.set("kind", forKey: "stackBy")
    D.defaults.set(false, forKey: "useStacks"); D.reload()
    print("     Stacks off: \(D.items.count) icons back (want \(looseBefore)); hand-placed layout unchanged: \(savedBefore.isEqual(D.defaults.dictionary(forKey: "positions") ?? [:]))")
    errs("stacks")

    print("18. alias arrow")
    if let it = D.items.first(where: { $0.url.lastPathComponent == "a.pdf" }) { D.makeAlias([it]) }
    pump(1.0); D.reload()
    print("     icons marked as an alias: \(D.items.filter(\.isAlias).map(\.name)); the original is not: \(D.items.first { $0.url.lastPathComponent == "a.pdf" }?.isAlias == false)")
    errs("alias")

    print("19. Services")
    let view = DesktopView(index: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
    D.selection = []
    let none = view.validRequestor(forSendType: .fileURL, returnType: nil) == nil
    D.selection = Set(D.items.filter { ["a.pdf", "b.pdf"].contains($0.url.lastPathComponent) }.map(\.key))
    let offered = view.validRequestor(forSendType: .fileURL, returnType: nil) != nil
    let pb = NSPasteboard(name: NSPasteboard.Name("desk-stress-services"))
    let wrote = view.writeSelection(to: pb, types: [.fileURL])
    let got = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.lastPathComponent).sorted()
    print("     nothing selected, not offered: \(none); two files selected, offered: \(offered); handed over: \(wrote) \(got) (the sandbox this run uses refuses every clipboard, so false here is expected)")
    pb.releaseGlobally()
    print("done")
    exit(0)
}
