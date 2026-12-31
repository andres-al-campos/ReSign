import Foundation

struct DeviceInfo: Identifiable {
    let id: String      // UDID used with devicectl --device
    let name: String    // Human-readable, e.g. "Sam's iPhone"
    /// What messages call it, at the start of a sentence. Its name only helps when there are several to tell apart.
    var label = DeviceInfo.onlyPhone
    static let onlyPhone = "Your iPhone"
}
