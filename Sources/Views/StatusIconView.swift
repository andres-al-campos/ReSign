import SwiftUI
import AppKit

struct StatusIconView: View {
    let store: ProjectStore

    var body: some View {
        if let nsImage = NSImage(named: "MenuBarIcon") {
            let tinted = nsImage.tinted(with: NSColor(iconColor))
            Image(nsImage: tinted)
                .accessibilityLabel("ReSign, \(iconMeaning)")
        }
    }

    /// What the icon's colour says, for VoiceOver, which can't see it.
    private var iconMeaning: String {
        switch status {
        case .building: "building"
        case .attention: "needs attention"
        case .expired: "an app has expired"
        case .fine: "all apps signed"
        }
    }

    private var iconColor: Color {
        switch status {
        case .building: .blue.opacity(0.8)
        case .attention: .red.opacity(0.8)
        case .expired: .orange.opacity(0.8)
        case .fine: .green.opacity(0.8)
        }
    }

    private enum Status { case building, attention, expired, fine }

    private var status: Status {
        // A build in flight shows regardless of section — an ignored project only
        // builds because the user pressed Rebuild, so it's worth surfacing.
        if store.projects.contains(where: { $0.isBuilding }) { return .building }
        // Everything else reflects watched projects only. Ignoring a project is
        // how you say "stop telling me about this one", so it must not keep the
        // icon red or orange forever.
        let active = store.projects.filter { !$0.isHidden }
        if store.signedOutNeedsAttention || store.globalProblems.contains(where: { $0 != .signedOut }) { return .attention }
        if active.contains(where: { $0.lastError != nil }) { return .attention }
        if active.contains(where: { $0.isExpired }) { return .expired }
        return .fine
    }
}

private extension NSImage {
    func tinted(with color: NSColor) -> NSImage {
        let image = self.copy() as! NSImage
        image.lockFocus()
        color.set()
        NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }
}
