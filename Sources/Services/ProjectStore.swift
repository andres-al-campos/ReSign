import Foundation
import Observation

@Observable
@MainActor
final class ProjectStore {
    private(set) var projects: [ManagedProject] = []
    /// Problems that block every project, shown in the popup's banner. Not
    /// saved: each is re-detected at launch.
    private(set) var globalProblems: [GlobalProblem] = []
    /// Whether the signed-out banner should also turn the menu bar icon red.
    private(set) var signedOutNeedsAttention = false
    /// A folder was just picked and its projects haven't been shown yet. The list
    /// drops them in once; kept here because the popup can close behind the picker.
    private(set) var hasUnseenFolder = false

    private let storeURL: URL
    private let defaults: UserDefaults

    /// The defaults are for the app; tests pass their own so they never touch
    /// the user's projects.json or scan folder.
    init(storeURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.storeURL = storeURL ?? {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            return appSupport.appendingPathComponent("ReSign/projects.json")
        }()
        self.defaults = defaults
        try? FileManager.default.createDirectory(
            at: self.storeURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        load()
        // Populate synchronously at init. Under macOS 26 the .task on a
        // MenuBarExtra label view does NOT fire, so we can't defer the initial
        // scan there — it would leave the list permanently empty.
        try? refresh()
    }

    /// The project as it is on disk now, for anything about to use its path.
    /// A project moved or renamed since the last scan would otherwise fail with
    /// "does not exist" until the next launch.
    func rescannedProject(id: UUID) -> ManagedProject? {
        try? refresh()
        return projects.first { $0.id == id }
    }

    func setScanFolder(_ folder: URL, paidAccount: Bool = SigningStatus.hasPaidAccount()) {
        defaults.set(folder.path, forKey: "scanPath")
        hasUnseenFolder = true
        let known = Set(projects.map(\.id))
        try? refresh()
        let new = projects.filter { !known.contains($0.id) }
        // A free Apple account fits three apps on a phone, so more than that
        // can't all be wanted there. Ask instead of installing every one.
        guard new.count > 3, !paidAccount else { return }
        for project in new { update(id: project.id) { $0.awaitsChoice = true } }
        save()
    }

    var awaitingChoice: [ManagedProject] { projects.filter { $0.awaitsChoice == true } }

    /// The user's answer: the chosen projects are watched, the rest ignored.
    func choose(_ chosen: Set<UUID>) {
        for project in awaitingChoice {
            update(id: project.id) {
                $0.awaitsChoice = nil
                $0.isHidden = !chosen.contains(project.id)
            }
        }
        save()
    }

    func folderSeen() { hasUnseenFolder = false }

    /// Re-scans for projects, merging new ones in and preserving existing state.
    func refresh() throws {
        guard let path = defaults.string(forKey: "scanPath"), !path.isEmpty else {
            projects = []
            save()
            return
        }
        let scanRoot = URL(filePath: path)
        // ReSign manages other projects, not itself.
        let selfPath = scanRoot.appendingPathComponent("ReSign")
        let discovered = try ProjectDiscovery.discoverProjects(in: scanRoot, excludedPaths: [selfPath])

        // An empty scan is ambiguous: it means either "this root genuinely has
        // no projects" or "the root couldn't be read" — an unmounted volume, a
        // revoked sandbox permission. Only the second is a reason to keep what
        // we have, since wiping every project's build history on a transient
        // I/O error can't be undone. So check the root rather than the result.
        if discovered.isEmpty, !projects.isEmpty, !isReadable(scanRoot) { return }

        // Keep existing state for known projects, add new ones. Keyed by path
        // rather than name: recursive scanning makes duplicate names plausible
        // (two repos each with ios/App.xcodeproj), and keying by name would
        // collapse them into one entry and discard a project's build state.
        var updated: [ManagedProject] = []
        var claimed: Set<UUID> = []
        for disc in discovered {
            if let existing = matchExisting(disc, claimed: claimed) {
                claimed.insert(existing.id)
                // Adopt the freshly discovered name/path — an xcodegen rename
                // or a moved repo should update rather than fork the entry.
                var merged = existing
                merged.name = disc.name
                merged.projectPath = disc.projectPath
                updated.append(merged)
            } else {
                updated.append(disc)
            }
        }
        projects = updated
        save()
    }

    /// The persisted entry for a freshly discovered project, if any.
    ///
    /// Path is the identity. The name fallback covers a project that moved on
    /// disk, and only fires when it is unambiguous — one unclaimed entry with
    /// that name — so two same-named projects can never inherit each other's
    /// history.
    private func matchExisting(_ disc: ManagedProject, claimed: Set<UUID>) -> ManagedProject? {
        let discPath = Self.canonical(disc.projectPath)
        if let byPath = projects.first(where: {
            !claimed.contains($0.id) && Self.canonical($0.projectPath) == discPath
        }) {
            return byPath
        }
        let byName = projects.filter { !claimed.contains($0.id) && $0.name == disc.name }
        return byName.count == 1 ? byName[0] : nil
    }

    private static func canonical(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Whether the scan root can actually be listed, as opposed to being empty.
    private func isReadable(_ url: URL) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil
    }

    /// Ignores or re-watches a project. Ignored projects are skipped by the
    /// scheduler's automatic passes but still build via Rebuild.
    func setHidden(id: UUID, _ hidden: Bool) {
        update(id: id) { $0.isHidden = hidden }
        save()
    }

    func markBuildStarted(id: UUID) {
        update(id: id) { $0.isBuilding = true; $0.buildPhase = "Starting..." }
    }

    func markBuildSucceeded(id: UUID, profileExpiresAt: Date? = nil) {
        update(id: id) {
            // "Stuck" means: we got a fresh build, but Apple handed back the same
            // (or an older) provisioning profile, so nothing actually bought us
            // more runtime on-device. Detect by comparing against the previous
            // expiry; tolerate a ~60s clock-skew nudge so trivially-same
            // timestamps don't also count as "advanced".
            if let new = profileExpiresAt, let old = $0.profileExpiresAt {
                $0.stuckOnOldProfile = new <= old.addingTimeInterval(60)
            } else {
                $0.stuckOnOldProfile = false
            }

            $0.isBuilding = false
            $0.lastBuiltAt = .now
            $0.lastError = nil
            $0.buildPhase = nil
            $0.profileExpiresAt = profileExpiresAt
        }
        save()
    }

    func markBuildFailed(id: UUID, error: String) {
        update(id: id) { $0.isBuilding = false; $0.lastError = error; $0.buildPhase = nil }
        save()
    }

    func markBuildCancelled(id: UUID) {
        update(id: id) { $0.isBuilding = false; $0.lastError = nil; $0.buildPhase = nil }
    }

    func updateBuildPhase(id: UUID, phase: String) {
        update(id: id) { $0.buildPhase = phase }
    }

    /// Adds, replaces or clears the problem of `problem`'s kind. Returns true
    /// when a problem of that kind wasn't showing before.
    @discardableResult
    func setGlobalProblem(_ problem: GlobalProblem, active: Bool) -> Bool {
        let existing = globalProblems.firstIndex { $0.id == problem.id }
        switch (active, existing) {
        case (true, nil): globalProblems.append(problem); return true
        case (true, let i?): if globalProblems[i] != problem { globalProblems[i] = problem }
        case (false, let i?): globalProblems.remove(at: i)
        case (false, nil): break
        }
        return false
    }

    func setSignedOut(_ signedOut: Bool, needsAttention: Bool) {
        setGlobalProblem(.signedOut, active: signedOut)
        signedOutNeedsAttention = signedOut && needsAttention
    }

    // MARK: - Private

    private func update(id: UUID, mutation: (inout ManagedProject) -> Void) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        mutation(&projects[index])
    }

    private func save() {
        let data = try? JSONEncoder().encode(projects)
        try? data?.write(to: storeURL)
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let saved = try? JSONDecoder().decode([ManagedProject].self, from: data) else { return }
        // Decided the same way discovery decides, so a cleaned xcodegen project
        // (no .xcodeproj on disk, project.yml still there) survives on the
        // yml's evidence rather than on isIOSProject's permissive
        // can't-read-the-pbxproj fallback.
        // An entry whose folder is gone stays: the project may have moved, and
        // refresh (which runs next) matches it by name and keeps its history
        // and ignored flag, or drops it if nothing matches.
        projects = saved.filter {
            let dir = $0.projectPath.deletingLastPathComponent()
            return !FileManager.default.fileExists(atPath: dir.path)
                || ProjectDiscovery.isIOSCandidate(dir: dir, xcodeprojURL: $0.projectPath)
        }
    }
}
