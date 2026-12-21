import SwiftUI
import AppKit

// A focus ring is for the keyboard. With Full Keyboard Access on, AppKit focused the popup's first
// control as it opened, ring and all. The menu bar's panel is a titled window that keeps its views
// between opens, so this one is too. It never becomes key or takes the keyboard: a drive stays
// out of the way of whoever is at the Mac.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    let store = ProjectStore(storeURL: dir.appendingPathComponent("projects.json"),
                             defaults: UserDefaults(suiteName: "resign-popup-focus-\(UUID())")!)
    let w = NSWindow(contentRect: NSRect(x: -8000, y: 100, width: 360, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
    // No scheduler is started, so nothing builds.
    w.contentView = NSHostingView(rootView: MenuBarView(scheduler: Scheduler()).environment(store).environment(BuildLogStore()))
    func focus() -> String { w.firstResponder.map { $0 === w ? "nothing" : "a control" } ?? "nothing" }
    w.orderBack(nil)
    try? await Task.sleep(for: .seconds(0.8))
    let opened = focus()
    // The step a key window takes on Tab; the drive's window can't become key, so a real Tab can't be sent.
    w.selectNextKeyView(nil)
    let tabbed = focus()
    w.orderOut(nil)
    try? await Task.sleep(for: .seconds(0.5))
    w.orderBack(nil)
    try? await Task.sleep(for: .seconds(0.8))
    let reopened = focus()
    if opened == "nothing", tabbed == "a control", reopened == "nothing" {
        print("✓ popup-focus: the popup opens with no focus ring each time, and Tab still reaches a control")
        exit(0)
    }
    print("✗ popup-focus: the popup should open with nothing focused, each time, and Tab should still reach a control (opened: \(opened), Tab: \(tabbed), reopened: \(reopened)).")
    print("  MenuBarView's root keeps .nothingFocusedOnOpen(); never .focusEffectDisabled(), which hides the ring from Tab too.")
    exit(1)
}
app.run()
