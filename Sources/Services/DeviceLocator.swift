import Foundation

enum DeviceLocator {
    static func findAllDevices() async throws -> [DeviceInfo] {
        let (output, exitCode) = await run(["xcrun", "devicectl", "list", "devices", "--json-output", "-"])
        guard exitCode == 0, let data = output.data(using: .utf8) else {
            throw DeviceLocatorError.parseFailure("devicectl exited with code \(exitCode)")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [String: Any],
              let devices = result["devices"] as? [[String: Any]] else {
            throw DeviceLocatorError.parseFailure("Unexpected devicectl output format")
        }

        var found: [DeviceInfo] = []
        for device in devices {
            guard let identifier = device["identifier"] as? String,
                  let hardwareProps = device["hardwareProperties"] as? [String: Any],
                  let platform = hardwareProps["platform"] as? String,
                  platform == "iOS",
                  let deviceProps = device["deviceProperties"] as? [String: Any],
                  let name = deviceProps["name"] as? String else { continue }

            found.append(DeviceInfo(id: identifier, name: name))
        }

        return found
    }

    static func findDevice(preferredID: String?) async throws -> DeviceInfo {
        var devices = try await findAllDevices()
        if devices.count > 1 { for i in devices.indices { devices[i].label = devices[i].name } }
        guard !devices.isEmpty else { throw DeviceLocatorError.noDeviceFound }

        if let preferredID, !preferredID.isEmpty,
           let match = devices.first(where: { $0.id == preferredID }) {
            return match
        }

        return devices[0]
    }

    /// Whether the phone answers right now. `list devices` can't tell: it keeps
    /// reporting a paired Wi-Fi phone as present after it leaves. Connecting
    /// takes ~0.3s warm, ~3s cold, and fails after ~12s when the phone is away.
    static func isReachable(_ id: String) async -> Bool {
        await run(["xcrun", "devicectl", "device", "info", "details", "--device", id, "--timeout", "10"]).exitCode == 0
    }

    /// Whether the phone is unlocked right now. False too when it doesn't say,
    /// so a build waiting on the unlock keeps waiting. Takes ~0.4s.
    static func isUnlocked(_ id: String) async -> Bool {
        let result = await run(["xcrun", "devicectl", "device", "info", "lockState", "--device", id, "--timeout", "10", "--json-output", "-"])
        guard result.exitCode == 0, let start = result.output.firstIndex(of: "{"),
              let json = try? JSONSerialization.jsonObject(with: Data(result.output[start...].utf8)) as? [String: Any],
              let state = json["result"] as? [String: Any] else { return false }
        return state["passcodeRequired"] as? Bool == false
    }

    /// The phone's iOS version, e.g. "27.0.1", or nil when it doesn't answer.
    static func osVersion(_ id: String) async -> String? {
        let result = await run(["xcrun", "devicectl", "device", "info", "details", "--device", id, "--timeout", "10", "--json-output", "-"])
        guard result.exitCode == 0, let data = result.output.data(using: .utf8) else { return nil }
        return XcodeCompatibility.phoneOSVersion(fromDetailsJSON: data)
    }

    /// False when xcodebuild won't run until a new license is accepted.
    /// `xcodebuild -license check` exits non-zero then. Local and fast.
    static func xcodeLicenseAccepted() async -> Bool {
        await run(["xcodebuild", "-license", "check"]).exitCode == 0
    }

    /// The iOS SDK version of the selected Xcode, e.g. "26.2": the newest iOS
    /// it can install to, by major version. Local and fast.
    static func xcodeSDKVersion() async -> String? {
        let result = await run(["xcrun", "--sdk", "iphoneos", "--show-sdk-version"])
        guard result.exitCode == 0 else { return nil }
        let version = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return version.isEmpty ? nil : version
    }

    private static func run(_ arguments: [String]) async -> (output: String, exitCode: Int32) {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/env")
            process.arguments = arguments
            process.environment = ProcessEnvironment.childEnvironment()
            let pipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = pipe
            process.standardError = errorPipe
            process.terminationHandler = { p in
                let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let err = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                // Merge stderr into output on failure so callers surface a real
                // error message (e.g. "No devices found", devicectl crashes)
                // instead of a silent empty string.
                let combined = p.terminationStatus == 0 ? out : (out + err)
                continuation.resume(returning: (output: combined, exitCode: p.terminationStatus))
            }
            try? process.run()
        }
    }
}

enum DeviceLocatorError: LocalizedError {
    case noDeviceFound
    case parseFailure(String)

    var errorDescription: String? {
        switch self {
        case .noDeviceFound:
            return "No iPhone found. Connect via USB or ensure Wi-Fi pairing is active and your phone is unlocked."
        case .parseFailure(let msg):
            return "Could not read device list: \(msg)"
        }
    }
}
