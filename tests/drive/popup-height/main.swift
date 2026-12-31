import SwiftUI
import AppKit

// A row measures 44 or 45pt depending on its text. The list was capped at three times the shortest
// one, so a build that changed a row left it 3pt short, and a scrollbar covered part of every row.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
    let dir = URL(fileURLWithPath: CommandLine.arguments[1]), scan = dir.appendingPathComponent("scan")
    for name in ["Ansa", "Somnya", "Timekeep"] {
        let project = scan.appendingPathComponent("\(name)/\(name).xcodeproj")
        try! FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try! "SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 17.0; TARGETED_DEVICE_FAMILY = \"1\";"
            .write(to: project.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)
    }
    let suite = "resign-popup-height-\(UUID())", defaults = UserDefaults(suiteName: suite)!
    defaults.set(scan.path, forKey: "scanPath")
    let store = ProjectStore(storeURL: dir.appendingPathComponent("projects.json"), defaults: defaults)
    defaults.removePersistentDomain(forName: suite)
    for project in store.projects { store.markBuildSucceeded(id: project.id, profileExpiresAt: .now + 3 * 86400) }
    let id = store.projects[0].id

    let w = NSWindow(contentRect: NSRect(x: -8000, y: 100, width: 300, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    let view = NSHostingView(rootView: MenuBarView(scheduler: Scheduler()).environment(store).environment(BuildLogStore()))
    w.contentView = view
    w.orderBack(nil)

    func scroll(_ v: NSView) -> NSScrollView? { v as? NSScrollView ?? v.subviews.lazy.compactMap(scroll).first }
    var bad: [String] = [], first: CGFloat?
    func look(_ state: String) async {
        try? await Task.sleep(for: .seconds(0.7))
        guard let s = scroll(view), let list = s.documentView else { bad.append("\(state): no list found"); return }
        let height = view.bounds.height
        if first == nil { first = height }
        if height != first { bad.append("\(state): \(height)pt tall, was \(first!)") }
        if list.bounds.height > s.bounds.height { bad.append("\(state): the list is \(list.bounds.height)pt in a \(s.bounds.height)pt space, so it scrolls") }
    }
    await look("before")
    store.markBuildStarted(id: id); await look("building")
    store.markBuildFailed(id: id, error: "Your iPhone is locked. Unlock it, and ReSign rebuilds the app on its own."); await look("failed")
    store.markBuildSucceeded(id: id, profileExpiresAt: .now + 7 * 86400); await look("built")
    if bad.isEmpty { print("✓ popup-height: three apps fit without scrolling, at one height, through a build"); exit(0) }
    print("✗ popup-height: with three apps the popup should keep its height and never scroll:")
    bad.forEach { print("    \($0)") }
    print("  MenuBarView.viewportCap has to come from the tallest collapsed row.")
    exit(1)
}
app.run()
