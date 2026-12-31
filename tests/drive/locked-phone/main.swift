import AppKit

// The phone answers but is locked, so the install is refused. Unlocking a phone that never left
// Wi-Fi announces nothing, so ReSign has to ask it.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
    let dir = URL(fileURLWithPath: CommandLine.arguments[1]), phone = dir.appendingPathComponent("phone")
    func count(_ file: String) -> Int { (try? String(contentsOf: phone.appendingPathComponent(file), encoding: .utf8))?.split(separator: "\n").count ?? 0 }
    func wait(_ seconds: Double, until done: () -> Bool) async { let end = Date.now + seconds; while !done(), Date.now < end { try? await Task.sleep(for: .milliseconds(100)) } }
    func fail(_ why: String) -> Never { print("✗ locked-phone: \(why)"); exit(1) }

    let suite = "resign-locked-phone-\(UUID())", defaults = UserDefaults(suiteName: suite)!
    defaults.set(dir.appendingPathComponent("scan").path, forKey: "scanPath")
    let store = ProjectStore(storeURL: dir.appendingPathComponent("projects.json"), defaults: defaults)
    guard store.projects.count == 1 else { fail("the scratch project wasn't found (\(store.projects.count) projects)") }
    let scheduler = Scheduler(), notifications = NotificationManager(), logs = BuildLogStore()
    // Never built, so it's due: start() builds it unasked, as it would overnight.
    scheduler.start(store: store, notifications: notifications, logStore: logs)

    await wait(20) { store.projects[0].lastError != nil }
    guard let error = store.projects[0].lastError else { fail("the build on a locked phone never failed (installs tried: \(count("installs")))") }
    guard error.contains("iPhone is locked") else { fail("the error doesn't say the iPhone is locked: \(error)") }
    try? await Task.sleep(for: .seconds(6))
    guard count("installs") == 1 else { fail("it tried to install \(count("installs")) times while the phone was still locked; it should wait for the unlock") }

    try? Data().write(to: phone.appendingPathComponent("unlocked"))
    let unlocked = Date.now
    await wait(15) { store.projects[0].lastError == nil && store.projects[0].lastBuiltAt != nil }
    defaults.removePersistentDomain(forName: suite)
    guard store.projects[0].lastBuiltAt != nil else { fail("the phone was unlocked and nothing rebuilt in 15s. A .deviceLocked failure must be queued and watched in Scheduler.swift") }
    print(String(format: "✓ locked-phone: a build refused by a locked iPhone waited, then ran by itself %.0fs after the unlock", Date.now.timeIntervalSince(unlocked)))
    exit(0)
}
app.run()
