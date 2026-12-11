import Foundation

// A project whose folder is renamed between scans is built from its new path
// and keeps its history. Runs against a scratch folder and scratch defaults,
// never the user's projects.json.

var failures = 0
func expect(_ ok: Bool, _ what: String, _ fix: String) {
    if ok { print("  ✓ \(what)") } else { failures += 1; print("  ✗ \(what)\n    Fix: \(fix)") }
}

let root = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
let fm = FileManager.default
let oldDir = root.appending(path: "scan/walled_garden/App")
let newDir = root.appending(path: "scan/_walled_garden/App")
try! fm.createDirectory(at: oldDir.appending(path: "App.xcodeproj"), withIntermediateDirectories: true)
try! "SDKROOT = iphoneos;".write(to: oldDir.appending(path: "App.xcodeproj/project.pbxproj"), atomically: true, encoding: .utf8)

let suite = "ReSign.moved-project-check.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
defaults.set(root.appending(path: "scan").path, forKey: "scanPath")

MainActor.assumeIsolated {
    let store = ProjectStore(storeURL: root.appending(path: "projects.json"), defaults: defaults)
    guard let id = store.projects.first?.id else {
        expect(false, "the scratch project is discovered", "ProjectDiscovery no longer finds an iOS .xcodeproj two folders down; see discoverProjects")
        exit(1)
    }
    store.markBuildSucceeded(id: id)
    store.setHidden(id: id, true)

    try! fm.moveItem(at: root.appending(path: "scan/walled_garden"), to: root.appending(path: "scan/_walled_garden"))

    let found = store.rescannedProject(id: id)
    let path = found?.projectPath.standardizedFileURL.resolvingSymlinksInPath().path
    let want = newDir.appending(path: "App.xcodeproj").standardizedFileURL.resolvingSymlinksInPath().path
    expect(path == want, "a build after the rename uses the new path",
           "rescannedProject(id:) must rescan before returning; got \(path ?? "nil")")
    expect(found?.lastBuiltAt != nil && found?.isHidden == true, "the moved project keeps its build history and ignored flag",
           "ProjectStore.refresh must carry state across a move (matchExisting falls back to the name)")

    // The same move while ReSign isn't running: the next launch loads the
    // saved list, whose path no longer exists, and has to match it anyway.
    try! fm.moveItem(at: root.appending(path: "scan/_walled_garden"), to: root.appending(path: "scan/elsewhere"))
    let relaunched = ProjectStore(storeURL: root.appending(path: "projects.json"), defaults: defaults)
    let after = relaunched.projects.first { $0.name == "App" }
    expect(after?.id == id, "a project moved while ReSign was closed keeps its entry at the next launch",
           "ProjectStore.load must keep a saved entry whose folder is gone, so refresh can match it by name; got id \(after?.id.uuidString ?? "nil")")
    expect(after?.isHidden == true, "…and stays ignored", "the entry was replaced by a fresh one; see ProjectStore.load")
}
exit(failures == 0 ? 0 : 1)
