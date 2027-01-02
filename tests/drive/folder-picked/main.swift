import SwiftUI
import AppKit

// Picking a folder in Settings: its projects build right away, and drop into the list one after
// another the first time it shows, then never again. The folder picker itself is by hand.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
    let dir = URL(fileURLWithPath: CommandLine.arguments[1]), scan = dir.appendingPathComponent("scan")
    func fail(_ why: String) -> Never { print("✗ folder-picked: \(why)"); exit(1) }

    // The drop needs rows that hold still, so it has a store with no scheduler running.
    let suite = "resign-folder-picked-\(UUID())", defaults = UserDefaults(suiteName: suite)!
    let store = ProjectStore(storeURL: dir.appendingPathComponent("look.json"), defaults: defaults)
    store.setScanFolder(scan)
    guard store.projects.count == 3 else { fail("the 3 scratch projects weren't found (\(store.projects.count))") }

    /// Opens the popup and says when each row was half drawn, in seconds.
    @MainActor func rowTimes() async -> [Double?] {
        let w = NSWindow(contentRect: NSRect(x: -8000, y: 100, width: 300, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: MenuBarView(scheduler: Scheduler()).environment(store).environment(BuildLogStore()).environment(\.colorScheme, .dark))
        w.appearance = NSAppearance(named: .darkAqua); w.contentView = view; w.orderBack(nil)
        @MainActor func ink() -> [Double] {
            let r = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: r)
            let s = Double(r.pixelsWide) / 300
            return (0..<3).map { row in   // the project's name: the strip right of the dot
                var sum = 0.0
                for x in 30..<120 { for y in (49 + row * 46)..<(65 + row * 46) { sum += Double(r.colorAt(x: Int(Double(x) * s), y: Int(Double(y) * s))?.alphaComponent ?? 0) } }
                return sum
            }
        }
        let start = Date.now
        var seen: [(Double, [Double])] = []
        while Date.now.timeIntervalSince(start) < 2 { seen.append((Date.now.timeIntervalSince(start), ink())); try? await Task.sleep(for: .milliseconds(15)) }
        w.orderOut(nil)
        let full = seen.last!.1
        guard full.allSatisfy({ $0 > 5 }) else { fail("a row's name isn't where the drive looks for it (\(full)); update the strip it reads") }
        return (0..<3).map { row in seen.first { $0.1[row] > full[row] / 2 }?.0 }
    }
    let first = (await rowTimes()).map { $0 ?? 99 }, again = (await rowTimes()).map { $0 ?? 99 }
    defaults.removePersistentDomain(forName: suite)
    let shown = { (t: [Double]) in t.map { String(format: "%.2fs", $0) }.joined(separator: ", ") }
    guard first[1] - first[0] > 0.1, first[2] - first[1] > 0.1, first[2] < 1.4 else { fail("the rows should drop in one after another within about a second; they showed at \(shown(first)). See DropIn in MenuBarView.swift") }
    guard again[2] - again[0] < 0.05 else { fail("the rows dropped in again on the second open (\(shown(again))); the list has to call store.folderSeen()") }

    let suite2 = "resign-folder-picked-\(UUID())", defaults2 = UserDefaults(suiteName: suite2)!
    let live = ProjectStore(storeURL: dir.appendingPathComponent("build.json"), defaults: defaults2)
    let scheduler = Scheduler(), notifications = NotificationManager(), logs = BuildLogStore()
    scheduler.start(store: live, notifications: notifications, logStore: logs)
    try? await Task.sleep(for: .seconds(2))   // the launch check ends with nothing to build
    scheduler.setScanFolder(scan)
    let end = Date.now + 15
    while !live.projects.allSatisfy({ $0.lastBuiltAt != nil }), Date.now < end { try? await Task.sleep(for: .milliseconds(100)) }
    defaults2.removePersistentDomain(forName: suite2)
    guard live.projects.count == 3, live.projects.allSatisfy({ $0.lastBuiltAt != nil }) else {
        fail("15s after a folder was picked its projects hadn't built (\(live.projects.map { $0.lastError ?? "waiting" })). Scheduler.setScanFolder has to start a check")
    }

    // Five new projects: it asks, and builds nothing until the answer.
    let suite3 = "resign-folder-picked-\(UUID())", defaults3 = UserDefaults(suiteName: suite3)!
    let manyURL = dir.appendingPathComponent("many.json"), many = ProjectStore(storeURL: manyURL, defaults: defaults3)
    let asking = Scheduler()
    asking.start(store: many, notifications: notifications, logStore: logs)
    try? await Task.sleep(for: .seconds(1))
    asking.setScanFolder(dir.appendingPathComponent("many"), paidAccount: false)
    let w = NSWindow(contentRect: NSRect(x: -8000, y: 100, width: 300, height: 340), styleMask: [.titled], backing: .buffered, defer: false)
    let view = NSHostingView(rootView: VStack(spacing: 0) { MenuBarView(scheduler: asking); Spacer(minLength: 0) }.environment(many).environment(logs).environment(\.colorScheme, .dark))
    w.appearance = NSAppearance(named: .darkAqua); w.contentView = view; w.orderBack(nil)
    try? await Task.sleep(for: .seconds(4))
    func shot(_ name: String) {
        guard let out = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        let r = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    }
    func click(_ x: Double, _ fromTop: Double) async {
        let p = NSPoint(x: x, y: view.bounds.height - fromTop)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            w.sendEvent(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        try? await Task.sleep(for: .milliseconds(400))
    }
    shot("ask")
    guard many.awaitingChoice.count == 5, many.projects.allSatisfy({ !$0.isBuilding && $0.lastBuiltAt == nil && $0.lastError == nil }) else {
        fail("5 new projects should wait for a choice, and something was built (\(many.awaitingChoice.count) waiting). See ProjectStore.setScanFolder and isWatched")
    }
    guard ProjectStore(storeURL: manyURL, defaults: defaults3).awaitingChoice.count == 5 else { fail("the question is lost on relaunch, so all 5 would build") }
    let names = many.awaitingChoice.map(\.name)
    await click(60, 128); await click(60, 184)   // the first and third rows
    shot("chosen")
    await click(150, 272)
    shot("after")
    let picked = Set([names[0], names[2]]), limit = Date.now + 15
    while many.projects.filter({ $0.lastBuiltAt != nil }).count < 2, Date.now < limit { try? await Task.sleep(for: .milliseconds(100)) }
    try? await Task.sleep(for: .seconds(1))
    defaults3.removePersistentDomain(forName: suite3)
    guard many.awaitingChoice.isEmpty else { fail("clicking two apps and the button didn't answer the question; if the chooser's layout changed, update where the drive clicks") }
    let built = Set(many.projects.filter { $0.lastBuiltAt != nil }.map(\.name)), ignored = many.projects.filter(\.isHidden).count
    guard built == picked, ignored == 3 else { fail("chose \(picked.sorted()), but built \(built.sorted()) and ignored \(ignored)") }

    // A paid account has no 3-app limit, so there is nothing to choose.
    let suite5 = "resign-folder-picked-\(UUID())", defaults5 = UserDefaults(suiteName: suite5)!
    let paid = ProjectStore(storeURL: dir.appendingPathComponent("paid.json"), defaults: defaults5)
    paid.setScanFolder(dir.appendingPathComponent("many"), paidAccount: true)
    defaults5.removePersistentDomain(forName: suite5)
    guard paid.projects.filter(\.isWatched).count == 5 else { fail("a paid account should watch all 5 apps without asking") }
    // Shaped like Xcode 27.1's IDEProvisioningTeamByIdentifier, read with a free account.
    func teams(_ free: Any...) -> [String: Any] { ["account": free.map { ["teamType": "x", "isFreeProvisioningTeam": $0] }] }
    guard SigningStatus.allPaid(teamsByAccount: teams(false)), !SigningStatus.allPaid(teamsByAccount: teams(true)),
          !SigningStatus.allPaid(teamsByAccount: teams(false, true)), !SigningStatus.allPaid(teamsByAccount: nil),
          !SigningStatus.allPaid(teamsByAccount: ["account": [["teamType": "x"]]]) else { fail("SigningStatus.allPaid misreads a team list; a free, mixed or unknown one has to ask") }

    // A projects.json from before the question existed has no awaitsChoice key.
    var old = try! JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("build.json"))) as! [[String: Any]]
    for i in old.indices { old[i]["awaitsChoice"] = nil }
    let oldURL = dir.appendingPathComponent("old.json"); try! JSONSerialization.data(withJSONObject: old).write(to: oldURL)
    let suite4 = "resign-folder-picked-\(UUID())", defaults4 = UserDefaults(suiteName: suite4)!
    defaults4.set(scan.path, forKey: "scanPath")
    let upgraded = ProjectStore(storeURL: oldURL, defaults: defaults4)
    defaults4.removePersistentDomain(forName: suite4)
    guard upgraded.projects.count == 3, upgraded.projects.allSatisfy({ $0.lastBuiltAt != nil }) else { fail("a projects.json without awaitsChoice lost its build history; the field has to stay optional") }

    print("✓ folder-picked: rows drop in once (\(shown(first))), the projects build right away, and five new ones wait for a choice")
    exit(0)
}
app.run()
