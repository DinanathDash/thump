import AppKit
import DroppyKit
import SwiftUI

@MainActor
enum ThumpHUD {
    static let detectedHUDID = "thump.detected"
    static let toggleHUDID = "thump.toggle"
    static let statusHUDID = "thump.status"

    static func presentToggle(isListening: Bool, host: DropletHost?) {
        guard let host, host.isGranted(.hud) else { return }

        let title = isListening
            ? String(dropletLocalized: "Thump listening")
            : String(dropletLocalized: "Thump stopped")
        let message = isListening
            ? String(dropletLocalized: "Chassis tap detection enabled")
            : String(dropletLocalized: "Chassis tap detection paused")
        let systemImage = isListening ? "play.fill" : "pause.fill"
        let tint: Color = isListening ? .green : .orange
        let trailingText = isListening
            ? String(dropletLocalized: "Active")
            : String(dropletLocalized: "Paused")
        let label = isListening
            ? String(dropletLocalized: "Thump is listening")
            : String(dropletLocalized: "Thump stopped")

        let card = DropletHUDCard(
            title: title,
            message: message,
            art: DropletHUDArt {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
            },
            systemImage: systemImage,
            tint: tint,
            progress: nil,
            trailingText: trailingText,
            actions: []
        )

        let request = DropletHUDRequest(
            id: toggleHUDID,
            duration: 2.0,
            priority: .normal,
            accessibilityLabel: label,
            card: card,
            isExpanded: true
        ) {
            Image(systemName: systemImage)
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .semibold))
                .foregroundStyle(tint)
        } trailing: {
            Text(verbatim: trailingText)
                .font(.system(size: 12, weight: .medium))
        }

        _ = host.hud.present(request)
    }

    static func presentAction(taps: Int, actionType: ThumpActionType, host: DropletHost?) {
        guard let host, host.isGranted(.hud) else { return }

        let title = actionType.localizedTitle
        let message = ThumpDroplet.tapLabel(for: taps)
        let trailingText = "\(taps)×"
        let systemImage = actionType.iconName
        let tint: Color = .accentColor

        let card = DropletHUDCard(
            title: title,
            message: message,
            art: DropletHUDArt {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
            },
            systemImage: systemImage,
            tint: tint,
            progress: nil,
            trailingText: trailingText,
            actions: []
        )

        let request = DropletHUDRequest(
            id: detectedHUDID,
            duration: 2.0,
            priority: .normal,
            accessibilityLabel: String(format: String(dropletLocalized: "Thump: %@"), title),
            card: card,
            isExpanded: true
        ) {
            Image(systemName: systemImage)
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .semibold))
                .foregroundStyle(tint)
        } trailing: {
            Text(verbatim: trailingText)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
        }

        _ = host.hud.present(request)
    }

    static func presentFallback(actionName: String, host: DropletHost?) {
        guard let host, host.isGranted(.hud) else { return }

        let card = DropletHUDCard(
            title: actionName,
            message: String(dropletLocalized: "Thump detected"),
            art: DropletHUDArt {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            },
            systemImage: "hand.tap.fill",
            tint: .accentColor,
            progress: nil,
            trailingText: nil,
            actions: []
        )

        let request = DropletHUDRequest(
            id: detectedHUDID,
            duration: 2.0,
            priority: .normal,
            accessibilityLabel: String(format: String(dropletLocalized: "Thump: %@"), actionName),
            card: card,
            isExpanded: true
        ) {
            Image(systemName: "hand.tap.fill")
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .semibold))
                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
        } trailing: {
            Text(verbatim: actionName)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
        }

        _ = host.hud.present(request)
    }

    static func presentUnavailable(host: DropletHost?) {
        guard let host, host.isGranted(.hud) else { return }

        let card = DropletHUDCard(
            title: String(dropletLocalized: "No sensor"),
            message: String(dropletLocalized: "This Mac does not have a supported internal accelerometer."),
            systemImage: "exclamationmark.triangle.fill",
            tint: .orange,
            progress: nil,
            actions: []
        )

        let request = DropletHUDRequest(
            id: statusHUDID,
            duration: 3.5,
            priority: .normal,
            accessibilityLabel: String(dropletLocalized: "Hardware accelerometer unavailable"),
            card: card,
            isExpanded: true
        ) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .semibold))
                .foregroundStyle(Color.orange)
        } trailing: {
            DropletText("Unavailable")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.orange)
        }

        _ = host.hud.present(request)
    }

    static func presentNoActions(host: DropletHost?) {
        guard let host, host.isGranted(.hud) else { return }

        let card = DropletHUDCard(
            title: String(dropletLocalized: "Set actions"),
            message: String(dropletLocalized: "Assign an action to a tap sequence first."),
            systemImage: "hand.tap",
            tint: .orange,
            progress: nil,
            actions: [
                DropletHUDAction(
                    id: "open_settings",
                    title: String(dropletLocalized: "Open settings"),
                    isPrimary: true
                ) {
                    _ = host.workspace.openSettings()
                }
            ]
        )

        let request = DropletHUDRequest(
            id: statusHUDID,
            duration: 4.5,
            priority: .normal,
            accessibilityLabel: String(dropletLocalized: "No action assigned"),
            card: card,
            isExpanded: true
        ) {
            Image(systemName: "hand.tap")
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .semibold))
                .foregroundStyle(Color.orange)
        } trailing: {
            DropletText("Set actions")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.orange)
        }

        _ = host.hud.present(request)
    }
}
