import Foundation

/// Reads a failed build's output and says what went wrong and how to fix it.
enum BuildErrorClassifier {
    static func lostPhoneMessage(_ phone: String) -> String {
        "\(phone) lost the connection during install. Unlock it and make sure it's on the same Wi-Fi as this Mac. ReSign rebuilds when it's back."
    }

    static func lockedPhoneMessage(_ phone: String) -> String {
        "\(phone) is locked. Unlock it, and ReSign rebuilds the app on its own. Keep it unlocked until that's done."
    }

    /// The build.sh scripts print "Installing to …" before the device install:
    /// "→ Installing to device <id>" (_template) or "Installing to the phone…"
    /// (ios-template).
    static func phase(of output: String) -> BuildPhase {
        output.contains("Installing to ") ? .deviceInstall : .xcodebuild
    }

    static func classify(_ output: String, phone: String = DeviceInfo.onlyPhone) -> (message: String, kind: BuildErrorKind) {
        // Warnings name paths, and a path can hold any pattern below: after a
        // project folder was renamed, Xcode's stale-file warnings named
        // ".../_CodeSignature" and a free-account install refusal read as
        // "Code signing failed". A warning never fails a build, so it never
        // decides why one failed.
        let output = output.components(separatedBy: "\n")
            .filter { !$0.contains("warning: ") }
            .joined(separator: "\n")
        if output.contains("No Accounts") {
            return ("\(GlobalProblem.signedOut.title). \(GlobalProblem.signedOut.detail)", .signedOut)
        }
        // The phone left Wi-Fi (or locked hard) partway through. The build
        // itself is fine; it only needs the phone back.
        if output.contains("unable to locate a device")
            || output.contains("connection to this device could not be established")
            || output.contains("NWError") {
            return (lostPhoneMessage(phone), .deviceUnreachable)
        }
        if output.contains("No profiles for") || output.contains("no provisioning profiles") {
            return ("No provisioning profile found. Open the project in Xcode and build it once manually to create a profile.", .projectSigning)
        }
        if output.contains("provisioning profile") && output.contains("expired") {
            return ("Provisioning profile expired. Open the project in Xcode; Xcode regenerates a free-tier profile on the next build.", .projectSigning)
        }
        if output.contains("SIGNING") || output.contains("code sign") || output.contains("CodeSign") {
            return ("Code signing failed. Open the project in Xcode, select your team under Signing & Capabilities, and verify the bundle ID matches your profile.", .projectSigning)
        }
        if output.contains("Build input file cannot be found") {
            return ("Source file missing. Check the project for broken file references in Xcode.", .generic)
        }
        if output.contains("could not find module") {
            return ("Missing Swift module or dependency. This is often a stale build cache — try Clean & Retry, or resolve packages in Xcode.", .staleCache)
        }
        // After a macOS or Xcode update every xcodebuild refuses to run until
        // the new license is accepted, which needs an admin password.
        if output.contains("not agreed to the Xcode license") {
            return ("\(GlobalProblem.licenseNotAccepted.title). \(GlobalProblem.licenseNotAccepted.detail)", .generic)
        }
        // xcode-select points at the Command Line Tools instead of full Xcode —
        // common after an OS/Xcode update. Retrying can't fix it; the user has to
        // repoint xcode-select once.
        if output.contains("requires Xcode") || output.contains("active developer directory") {
            return ("xcodebuild can't find Xcode. Run: sudo xcode-select -s /Applications/Xcode.app — then ReSign builds resume automatically.", .generic)
        }
        // The phone is locked, so iOS won't mount the developer disk image.
        // Checked before the disk-image pattern below: devicectl's locked error
        // names a DeveloperDiskImages path and would read as "iOS too new".
        // "the iPhone is locked" is how Ansa's build.sh words it.
        if output.contains("DeviceLocked") || output.contains("The device is locked") || output.contains("the iPhone is locked") {
            return (lockedPhoneMessage(phone), .deviceLocked)
        }
        // A newer iOS than the installed Xcode knows about: devicectl can't
        // find a matching Developer Disk Image to mount, so the install fails
        // before it starts. Common right after an iOS update, and no amount of
        // retrying fixes it — Xcode has to catch up to the phone.
        if output.contains("Unable to mount developer disk image")
            || output.contains("DeveloperDiskImage")
            || output.contains("Failed to mount the developer disk image")
            || output.contains("could not find a developer disk image")
            || output.contains("developer disk image could not be mounted") {
            return ("Your iPhone's iOS is newer than this Xcode supports, so the debug image won't mount. Update Xcode from the App Store, open it once, then rebuild. If the App Store shows no update, update macOS first; ReSign's banner says which.", .generic)
        }
        // MIFreeProfileValidatedAppTracker is the iOS subsystem that tracks apps
        // installed under *free* provisioning profiles, so seeing it in a failed
        // install points at the free-tier cap of 3 apps per device. It's a hint,
        // not a verified account tier — ReSign never inspects the Apple ID — so
        // the message hedges rather than asserting the cause.
        //
        // Worth catching at all because install scripts tend to read the refusal
        // as a flaky device link and retry it, blaming a sleeping phone. Retrying
        // never helps: a slot has to be freed first.
        if output.contains("MIFreeProfileValidatedAppTracker")
            || output.contains("free development profiles") {
            return ("Install refused, most likely the free-provisioning limit of 3 apps per device. Delete another ReSign-installed app from your phone and rebuild. (A paid Apple Developer account has no such limit.)", .generic)
        }
        // A build tool the project's build.sh needs (e.g. xcodegen) isn't
        // installed, or isn't on the login-item PATH. The message already carries
        // the fix ("Install with: brew install …"); surface it verbatim rather
        // than burying it under the generic "check the log".
        if output.contains("not installed. Install with:") {
            let lines = output.components(separatedBy: "\n")
            if let line = lines.last(where: { $0.contains("not installed. Install with:") }) {
                return (String(line.drop(while: { $0 == " " }).prefix(200)), .generic)
            }
        }
        let lines = output.components(separatedBy: "\n")
        if let index = lines.lastIndex(where: { $0.contains("error:") }) {
            var message = [lines[index]]
            // A build.sh error starts its line and goes on in indented lines, which
            // hold the fix. A compiler's error starts with its file path, and the
            // indented lines under it are source code, so those stay out.
            if lines[index].hasPrefix("error:") {
                message += lines[(index + 1)...].prefix { $0.hasPrefix(" ") && !$0.allSatisfy(\.isWhitespace) }
            }
            let joined = message.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
            return (String(joined.prefix(300)), .generic)
        }
        // The build script exited non-zero with its own message (a die() in
        // build.sh). It already says what went wrong and how to fix it; a
        // warning further up the log is not the cause.
        if let message = scriptMessage(output) {
            return (message, .generic)
        }
        return ("Build failed. Check the build log for details.", .generic)
    }

    /// The text after the script's last progress line, up to its first two
    /// paragraphs: a die() headline and the fix that follows it.
    static func scriptMessage(_ output: String) -> String? {
        let progress = ["Installing to ", "Built and signed", "** BUILD ", "→ "]
        var lines = output.components(separatedBy: "\n")
        if let last = lines.lastIndex(where: { line in progress.contains { line.contains($0) } }) {
            lines = Array(lines[(last + 1)...])
        }
        let paragraphs = lines
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .split(separator: "", omittingEmptySubsequences: true)
            .map { $0.joined(separator: " ") }
        guard !paragraphs.isEmpty else { return nil }
        return String(paragraphs.prefix(2).joined(separator: " ").prefix(300))
    }
}
