import Foundation
import AppKit
import Network

@MainActor
final class Scheduler {
    private var timer: Timer?
    private var signInPollTimer: Timer?
    private var phonePollTimer: Timer?
    private var phoneBrowser: NWBrowser?
    /// Projects whose build failed because the phone wasn't reachable. Rebuilt
    /// as soon as it answers again.
    private var waitingOnPhone: Set<UUID> = []
    /// Projects whose install was refused because the phone was locked. Rebuilt
    /// once it's unlocked: answering isn't enough, a locked phone answers too.
    private var waitingOnUnlock: Set<UUID> = []
    private var closeWatch: Task<Void, Never>?
    private var inFlight: [UUID: Task<Void, Never>] = [:]
    private weak var store: ProjectStore?
    private weak var notifications: NotificationManager?
    private weak var logStore: BuildLogStore?

    /// Projects that were skipped because Xcode is signed out. Rebuilt as soon
    /// as signing recovers.
    private var pendingRetry: Set<UUID> = []
    private var lastKnownSigningState: SigningStatus.State = .unknown(reason: "Not yet checked")
    private var signedOutAlert = SignedOutAlert()
    /// After the user clicks the signed-out notification, the poll runs every
    /// 2s until this time. Being signed out doesn't open it: that can last days.
    private var signInWatchUntil: Date = .distantPast
    /// The phone's iOS version as last read. Kept between checks so a check
    /// that only re-reads Xcode (opening the popup) doesn't need the phone.
    private var phoneOS: String?

    func start(store: ProjectStore, notifications: NotificationManager, logStore: BuildLogStore) {
        self.store = store
        self.notifications = notifications
        self.logStore = logStore

        // Check once at launch
        Task { await checkDueProjects() }

        // Check after Mac wakes from sleep
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { await self.checkDueProjects() }
        }

        // Wire up notification retry
        notifications.onRetry = { [weak self] id in
            guard let self else { return }
            Task { await self.buildProject(id: id, manual: true) }
        }

        notifications.onCleanRetry = { [weak self] id in
            guard let self else { return }
            Task { await self.buildProject(id: id, clean: true, manual: true) }
        }

        notifications.onOpenXcode = { [weak self] in self?.openXcodeAccounts() }

        notifications.onOpenProject = { [weak self] id in
            guard let self, let project = self.store?.rescannedProject(id: id) else { return }
            // Opens the .xcodeproj/.xcworkspace in Xcode — lands the user in the
            // right project. macOS can't deep-link to the Signing tab.
            //
            // For an xcodegen project the .xcodeproj is generated and may not
            // exist yet (after `build.sh clean`). NSWorkspace.open would fail
            // silently on that path, so fall back to the containing directory —
            // the user lands next to project.yml and build.sh instead of
            // nothing happening.
            if FileManager.default.fileExists(atPath: project.projectPath.path) {
                NSWorkspace.shared.open(project.projectPath)
            } else {
                NSWorkspace.shared.open(project.projectPath.deletingLastPathComponent())
            }
        }

        // Poll signing state. When the user signs back in, we automatically
        // rebuild anything that was skipped.
        scheduleSignInPoll()

        // A phone joining Wi-Fi announces itself over Bonjour; check it the
        // moment it does. A phone that walks out of range can't say goodbye,
        // so it may come back without a fresh announcement — the polls below
        // catch that case.
        let browser = NWBrowser(for: .bonjour(type: "_remotepairing._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] _, changes in
            guard changes.contains(where: { if case .added = $0 { return true } else { return false } }) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // It may have come back from an iOS update.
                await self.checkXcodeCompatibility()
                // The announcement can land a few seconds before the phone
                // accepts connections, so try once more if the first probe misses.
                if await self.checkPhoneReturned() { return }
                try? await Task.sleep(for: .seconds(10))
                await self.checkPhoneReturned()
            }
        }
        browser.start(queue: .main)
        phoneBrowser = browser

        // Fallback for a phone that came back without announcing itself.
        phonePollTimer = Timer.scheduledTimer(withTimeInterval: 7200, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { await self.checkPhoneReturned() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        signInPollTimer?.invalidate()
        signInPollTimer = nil
        phonePollTimer?.invalidate()
        phonePollTimer = nil
        phoneBrowser?.cancel()
        phoneBrowser = nil
    }

    func checkNow(for id: UUID? = nil) {
        Task {
            if let id {
                await buildProject(id: id, manual: true)
            } else {
                await checkDueProjects()
            }
        }
    }

    /// The folder picked in Settings. Its projects come due now, not at the next
    /// check, unless there are so many that the user has to choose first.
    func setScanFolder(_ folder: URL, paidAccount: Bool = SigningStatus.hasPaidAccount()) {
        store?.setScanFolder(folder, paidAccount: paidAccount)
        checkNow()
    }

    func choose(_ chosen: Set<UUID>) {
        store?.choose(chosen)
        checkNow()
    }

    func cancelBuild(for id: UUID) {
        guard let task = inFlight.removeValue(forKey: id) else { return }
        task.cancel()
        store?.markBuildCancelled(id: id)
    }

    // MARK: - Private

    /// Opens Xcode at Settings → Accounts and watches closely for the sign-in.
    func openXcodeAccounts() {
        XcodeAccounts.open()
        watchSignInClosely()
    }

    /// Is this Xcode too old to install to the phone? Checked at launch, on
    /// wake, on each scheduled pass and when the phone announces itself: the
    /// moments the phone's iOS can have changed. `phone: false` re-reads only
    /// Xcode, for when the popup opens after an Xcode update. A phone that
    /// doesn't answer keeps the last reading.
    func checkXcodeCompatibility(phone readPhone: Bool = true) async {
        guard let store else { return }
        // Same moments suit the license: it changes with Xcode and macOS updates.
        store.setGlobalProblem(.licenseNotAccepted, active: !(await DeviceLocator.xcodeLicenseAccepted()))
        if readPhone || phoneOS == nil {
            let preferredID = UserDefaults.standard.string(forKey: "selectedDeviceID")
            if let device = try? await DeviceLocator.findDevice(preferredID: preferredID),
               let version = await DeviceLocator.osVersion(device.id) {
                phoneOS = version
            }
        }
        guard let phoneOS, let sdk = await DeviceLocator.xcodeSDKVersion() else { return }
        let behind = XcodeCompatibility.isBehind(phoneOS: phoneOS, sdk: sdk)
        // Only asked when behind: it's the one network call in the check.
        let first = behind ? await XcodeUpdate.blockedByMacOS().map {
            GlobalProblem.MacOSFirst(xcode: $0.xcode, minimumMacOS: $0.minimumMacOS, macOS: XcodeUpdate.macOSVersion)
        } : nil
        let problem = GlobalProblem.xcodeBehind(phoneOS: phoneOS, sdk: sdk, macOSFirst: first)
        if store.setGlobalProblem(problem, active: behind) {
            notifications?.sendXcodeBehindNotification(problem)
        } else if !behind {
            notifications?.clearXcodeBehindNotification()
        }
    }

    private func checkDueProjects() async {
        guard let store else { return }
        await checkXcodeCompatibility()
        // Rescan so projects added since the last pass come due too.
        try? store.refresh()
        // Projects waiting on the phone are rebuilt when it answers; retrying
        // them here would only repeat the "not reachable" notification.
        let due = store.projects.filter {
            $0.isDue && !$0.isBuilding && $0.isWatched
                && !waitingOnPhone.contains($0.id) && !waitingOnUnlock.contains($0.id)
        }
        for project in due {
            await buildProject(id: project.id)
        }
        scheduleNextCheck()
    }

    /// Wake when the next watched project comes due, so none sits expired and
    /// unbuilt. Failed projects are left out: they retry on the 2-hour cap so
    /// a lasting failure doesn't notify more often. A due time already past
    /// means the last build right after expiry still got the old profile, so
    /// wait 15 minutes rather than rebuilding in a loop.
    private func scheduleNextCheck() {
        timer?.invalidate()
        let next = store?.projects
            .filter { $0.isWatched && $0.lastError == nil }
            .compactMap(\.nextDueAt)
            .min()
        let untilNext = next?.timeIntervalSinceNow ?? .infinity
        let delay = min(untilNext > 0 ? untilNext : 15 * 60, 2 * 3600)
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            Task { await self.checkDueProjects() }
        }
    }

    /// `manual` is a build the user asked for (Rebuild, or a notification's
    /// Retry). Only those get the close phone watch if the phone is away; the
    /// user is likely waiting on it. Automatic builds wait for the 2-hour check.
    private func buildProject(id: UUID, clean: Bool = false, manual: Bool = false) async {
        guard let store, let notifications else { return }
        guard inFlight[id] == nil else { return }
        guard let project = store.rescannedProject(id: id) else { return }

        // Clean & Retry: drop ReSign's stale DerivedData cache before rebuilding.
        if clean {
            BuildRunner.purgeDerivedData(for: project)
        }

        // Fast pre-flight: is Xcode signed in? Saves ~30s of xcodebuild
        // churn when the answer is "No Accounts".
        let signingState = SigningStatus.current()
        lastKnownSigningState = signingState
        if case .signedOut = signingState {
            store.setSignedOut(true, needsAttention: true)
            pendingRetry.insert(id)
            store.markBuildFailed(
                id: id,
                error: "\(GlobalProblem.signedOut.title). \(GlobalProblem.signedOut.detail)"
            )
            // Only one notification, no matter how many projects are due.
            if signedOutAlert.shouldNotify() { notifications.sendSignedOutNotification() }
            return
        }

        store.markBuildStarted(id: id)
        logStore?.clearLog(for: id, name: project.name)

        let task = Task { [weak self] in
            let preferredDeviceID = UserDefaults.standard.string(forKey: "selectedDeviceID")
            let projectName = project.name
            let projectID = project.id

            let (result, log) = await BuildRunner.build(
                project: project,
                preferredDeviceID: preferredDeviceID,
                onOutput: { [weak self] text in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.logStore?.appendLog(text, for: projectID, name: projectName)
                        // Parse phase from output
                        if let phase = Self.parsePhase(from: text) {
                            self.store?.updateBuildPhase(id: projectID, phase: phase)
                        }
                    }
                }
            )

            await MainActor.run { [weak self] in
                guard let self else { return }
                // cancelBuild already marked it cancelled and cleared inFlight,
                // which may now hold a newer build of the same project. Keep the
                // log, touch nothing else.
                if Task.isCancelled {
                    self.logStore?.save(log: log, for: projectID, name: projectName)
                    return
                }
                self.inFlight.removeValue(forKey: projectID)
                self.pendingRetry.remove(projectID)
                self.waitingOnPhone.remove(projectID)
                self.waitingOnUnlock.remove(projectID)

                switch result {
                case .success(_, let profileExpiresAt):
                    let displayLog = BuildOutputFilter.extractSuccess(from: log)
                    self.logStore?.save(log: displayLog, for: projectID, name: projectName)
                    store.markBuildSucceeded(id: projectID, profileExpiresAt: profileExpiresAt)
                    self.signedOutAlert.accountWorked()
                    // The sign-in took; close the watch.
                    if self.pendingRetry.isEmpty { self.signInWatchUntil = .distantPast }
                    notifications.sendSuccessNotification(project: project)
                case .failure(let phase, let message, let kind):
                    let displayLog = BuildOutputFilter.extractErrors(from: log)
                    self.logStore?.save(log: displayLog, for: projectID, name: projectName)
                    store.markBuildFailed(id: projectID, error: "\(phase.rawValue): \(message)")
                    // Match the notification's action to how the failure is fixed.
                    switch kind {
                    case .signedOut:
                        // Global fix in Xcode → "Open Xcode". Queue it so the
                        // sign-in poll rebuilds it once the account is back.
                        self.pendingRetry.insert(projectID)
                        self.lastKnownSigningState = .signedOut
                        store.setSignedOut(true, needsAttention: true)
                        // Back to 2s if the close watch is still open.
                        self.scheduleSignInPoll()
                        if self.signedOutAlert.shouldNotify() {
                            notifications.sendSignedOutNotification()
                            // The account list may still look fine, so the poll wouldn't record this.
                            SignInRecorder.record("xcodebuild said No Accounts (\(projectName))")
                        }
                    case .projectSigning:
                        // Fixed in this project's signing settings → "Open Project in Xcode".
                        notifications.sendProjectSigningNotification(project: project, message: message)
                    case .staleCache:
                        // Fixable automatically → "Clean & Retry".
                        notifications.sendStaleCacheNotification(project: project, message: message)
                    case .deviceUnreachable:
                        self.waitingOnPhone.insert(projectID)
                        if manual { self.watchPhoneClosely() }
                        notifications.sendFailureNotification(project: project, message: message)
                    case .deviceLocked:
                        self.waitingOnUnlock.insert(projectID)
                        // Automatic builds too: the phone is connected, so its
                        // unlock may not announce anything on Wi-Fi.
                        self.watchPhoneClosely()
                        notifications.sendFailureNotification(project: project, message: message)
                    case .generic:
                        notifications.sendFailureNotification(project: project, message: message)
                    }
                case .cancelled:
                    self.logStore?.save(log: log, for: projectID, name: projectName)
                    store.markBuildCancelled(id: projectID)
                }
            }
        }

        inFlight[id] = task
    }

    /// After a manual build loses the phone, or any build finds it locked, probe back to back for 5 minutes:
    /// most drops are a Wi-Fi blip or a locked phone and resolve in that window.
    /// A probe takes ~12s when the phone is away, so this checks about every 14s.
    private func watchPhoneClosely() {
        guard closeWatch == nil else { return }
        closeWatch = Task { [weak self] in
            let deadline = Date.now.addingTimeInterval(5 * 60)
            while let self, !(self.waitingOnPhone.isEmpty && self.waitingOnUnlock.isEmpty), Date.now < deadline {
                await self.checkPhoneReturned()
                try? await Task.sleep(for: .seconds(2))
            }
            self?.closeWatch = nil
        }
    }

    /// Called on a Bonjour announcement, during the close watch, and every 2 hours. Probes only while
    /// a build waits on the phone and nothing is building (a running build is
    /// already using it). Returns false when the probe found no phone, or one still locked with a build waiting on that.
    @discardableResult
    private func checkPhoneReturned() async -> Bool {
        guard !(waitingOnPhone.isEmpty && waitingOnUnlock.isEmpty), inFlight.isEmpty else { return true }
        let preferredID = UserDefaults.standard.string(forKey: "selectedDeviceID")
        guard let device = try? await DeviceLocator.findDevice(preferredID: preferredID),
              await DeviceLocator.isReachable(device.id) else { return false }
        // Same rule as the sign-in retry: an ignored project doesn't wake up.
        var toRetry = waitingOnPhone
        waitingOnPhone.removeAll()
        if !waitingOnUnlock.isEmpty, await DeviceLocator.isUnlocked(device.id) {
            toRetry.formUnion(waitingOnUnlock)
            waitingOnUnlock.removeAll()
        }
        for id in toRetry where store?.projects.first(where: { $0.id == id })?.isWatched == true {
            await buildProject(id: id)
        }
        return waitingOnUnlock.isEmpty
    }

    /// Xcode doesn't announce a sign-in, so it has to be polled for: every 2s
    /// while a build waits on one and the close watch is open, every 60s
    /// otherwise. The watch stays open until a queued build succeeds, so one
    /// that fails signed-out again goes back to the 2s poll.
    private func scheduleSignInPoll() {
        signInPollTimer?.invalidate()
        var waitingOnSignIn = false
        if case .signedOut = lastKnownSigningState { waitingOnSignIn = !pendingRetry.isEmpty }
        let interval: TimeInterval = waitingOnSignIn && Date.now < signInWatchUntil ? 2 : 60
        signInPollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                // stop() clears the timer; don't revive the poll after it.
                guard let self, self.signInPollTimer != nil else { return }
                self.reactToSigningStateChange()
                self.scheduleSignInPoll()
            }
        }
    }

    /// Poll for the sign-in every 2s for the next 5 minutes: long enough to
    /// type an Apple ID and get through two-factor. Opened only when the user
    /// clicks the signed-out notification.
    private func watchSignInClosely() {
        signInWatchUntil = Date.now.addingTimeInterval(5 * 60)
        scheduleSignInPoll()
    }

    /// The popup shows the signed-out banner, so opening it is worth a fresh
    /// look rather than up to a minute of the last poll's answer.
    func popupOpened() {
        reactToSigningStateChange()
    }

    /// Called on each sign-in poll. If the signing state flips from signed-out to signed-in,
    /// clear the notification and rebuild anything we had queued.
    private func reactToSigningStateChange() {
        let current = SigningStatus.current()
        let wasSignedOut: Bool = {
            if case .signedOut = lastKnownSigningState { return true }
            return false
        }()
        let isSignedIn: Bool = {
            if case .signedIn = current { return true }
            return false
        }()
        lastKnownSigningState = current
        SignInRecorder.noticeAccounts(SigningStatus.xcodeAccountIDs())
        if case .signedOut = current {
            // An ignored project doesn't count: it must not keep the icon red.
            let watched = store?.projects.filter(\.isWatched) ?? []
            let needsAttention = SignedOutAlert.needsAttention(
                signedOut: true,
                waitingBuilds: watched.filter { pendingRetry.contains($0.id) }.count,
                nextDue: watched.compactMap(\.nextDueAt).min()
            )
            store?.setSignedOut(true, needsAttention: needsAttention)
            if needsAttention, signedOutAlert.shouldNotify() { notifications?.sendSignedOutNotification() }
        }
        if isSignedIn { store?.setSignedOut(false, needsAttention: false) }

        guard wasSignedOut, isSignedIn else { return }

        notifications?.clearSignedOutNotification()

        // Drain the pending-retry set by kicking off builds for each.
        // Skip anything ignored after it was queued — this is an automatic
        // trigger, so an ignored project shouldn't wake up and build.
        let toRetry = pendingRetry
        pendingRetry.removeAll()
        for id in toRetry {
            guard store?.projects.first(where: { $0.id == id })?.isWatched == true else { continue }
            Task { await self.buildProject(id: id) }
        }
    }

    private static func parsePhase(from text: String) -> String? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.contains("=== Device Discovery ===") { return "Finding device..." }
        if line.contains("=== xcodebuild ===") { return "Building..." }
        if line.contains("=== Install ===") { return "Installing..." }
        // A project's build.sh does its own build and install; follow its step headers.
        if line.contains("=== build.sh ===") { return "Building..." }
        if line.contains("→ Installing") { return "Installing..." }
        if line.contains("Compiling") { return "Compiling..." }
        if line.contains("Linking") { return "Linking..." }
        if line.contains("Signing") || line.contains("CodeSign") { return "Signing..." }
        return nil
    }
}
