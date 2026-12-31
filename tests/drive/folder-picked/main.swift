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
    print("✓ folder-picked: rows drop in once (\(shown(first))), and the projects build right away")
    exit(0)
}
app.run()
