import AppKit
import DroppyKit
import SwiftUI

/// Notch-wrapped shelf widget showing Thump's listening status and configured
/// double, triple, and quad tap actions in both solo and paired layouts.
public struct ThumpWidgetView: View {
    @ObservedObject var droplet: ThumpDroplet
    let context: ShelfWidgetContext

    nonisolated static let contentHeight: CGFloat = 143
    private static let tapCounts = [2, 3, 4]

    public init(droplet: ThumpDroplet, context: ShelfWidgetContext) {
        self.droplet = droplet
        self.context = context
    }

    private var isAvailable: Bool { droplet.isSensorAvailable }
    private var hasAnyAction: Bool { droplet.hasAnyAction() }
    private var isListening: Bool { droplet.isListening }
    private var needsSetup: Bool { !isAvailable || !hasAnyAction }

    public var body: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.sm) {
            if let wrap = context.notchWrap {
                ShelfWidgetNotchWrapRow(wrap) {
                    statusHeader
                } trailing: {
                    headerControls
                }
            } else {
                HStack(alignment: .center) {
                    statusHeader
                    Spacer(minLength: 0)
                    headerControls
                }
                .frame(height: context.headerWashControlSize)
            }

            if context.isPaired {
                pairedList
                    .opacity(isAvailable ? (isListening ? 1 : 0.65) : 0.45)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .center)
            } else {
                Spacer(minLength: 0)

                soloSlots
                    .opacity(isAvailable ? (isListening ? 1 : 0.65) : 0.45)

                Spacer(minLength: 0)
            }
        }
        .padding(context.contentInsets)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(!context.isShelfTransitioning)
        .dropletContextMenu("Thump") {
            contextMenuItems()
        }
    }

    // MARK: - Header

    private var statusHeader: some View {
        let symbol: String
        let label: String
        let ink: Color
        if !isAvailable {
            symbol = "exclamationmark.triangle.fill"
            label = String(dropletLocalized: "No sensor")
            ink = .orange
        } else if !hasAnyAction {
            symbol = "hand.tap"
            label = String(dropletLocalized: "Set actions")
            ink = .orange
        } else if isListening {
            symbol = "hand.tap.fill"
            label = String(dropletLocalized: "Active")
            ink = AdaptiveColors.notchSurfaceSecondaryText
        } else {
            symbol = "pause.circle.fill"
            label = String(dropletLocalized: "Paused")
            ink = AdaptiveColors.notchSurfaceTertiaryText
        }

        return HStack(spacing: DroppySpacing.xsm) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .accessibilityHidden(true)
            Text(verbatim: label)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(ink)
    }

    private var headerControls: some View {
        HStack(spacing: DroppySpacing.xsm) {
            if isAvailable {
                calibrateButton
            }
            toggleButton
        }
    }

    private var calibrateButton: some View {
        Button {
            openCalibration()
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .buttonStyle(
            DroppyWashCircleButtonStyle(
                diameter: context.headerWashControlSize,
                tone: .neutral,
                usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
            )
        )
        .help(String(dropletLocalized: "Open the tap calibration wizard"))
        .accessibilityLabel(String(dropletLocalized: "Open the tap calibration wizard"))
    }

    private var toggleButton: some View {
        Button {
            if needsSetup {
                _ = droplet.host?.workspace.openSettings()
            } else {
                droplet.toggleListening(showHUD: true)
            }
        } label: {
            Image(systemName: needsSetup ? "exclamationmark.triangle.fill" : (isListening ? "pause.fill" : "play.fill"))
        }
        .buttonStyle(
            DroppyWashCircleButtonStyle(
                diameter: context.headerWashControlSize,
                tone: needsSetup ? .accent(.orange) : (isListening ? .accent(.green) : .neutral),
                usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
            )
        )
        .help(toggleHelp)
        .accessibilityLabel(toggleHelp)
    }

    private var toggleHelp: String {
        if !isAvailable {
            return String(dropletLocalized: "Hardware accelerometer unavailable")
        }
        if !hasAnyAction {
            return String(dropletLocalized: "Tap to assign actions")
        }
        return isListening
            ? String(dropletLocalized: "Stop Thump listening")
            : String(dropletLocalized: "Start Thump listening")
    }

    // MARK: - Solo (Wide) Layout

    private var soloSlots: some View {
        HStack(spacing: DroppySpacing.sm) {
            ForEach(Self.tapCounts, id: \.self) { taps in
                soloTile(for: taps)
            }
        }
    }

    private func soloTile(for taps: Int) -> some View {
        let actionType = droplet.configuredAction(forTaps: taps)
        let isAssigned = actionType != .none
        return Button {
            handleSlotTap(taps: taps, isAssigned: isAssigned)
        } label: {
            VStack(spacing: 4) {
                Text(verbatim: ThumpDroplet.tapShortLabel(for: taps))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
                    .lineLimit(1)

                Image(systemName: isAssigned ? actionType.iconName : "hand.tap")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(
                        isAssigned
                            ? AdaptiveColors.notchSurfacePrimaryText
                            : AdaptiveColors.notchSurfaceTertiaryText
                    )
                    .frame(height: 20)

                Text(verbatim: actionType.localizedShortLabel)
                    .font(.system(size: 12, weight: isAssigned ? .semibold : .regular))
                    .foregroundStyle(
                        isAssigned
                            ? AdaptiveColors.notchSurfacePrimaryText
                            : AdaptiveColors.notchSurfaceTertiaryText
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, DroppySpacing.sm)
            .padding(.vertical, DroppySpacing.sm)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(slotHelp(taps: taps, actionType: actionType))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: String(dropletLocalized: "%1$@: %2$@"), ThumpDroplet.tapLabel(for: taps), actionType.localizedTitle))
    }

    // MARK: - Paired (Narrow) Layout

    private var pairedList: some View {
        let assigned = Self.tapCounts.filter { droplet.configuredAction(forTaps: $0) != .none }
        let off = Self.tapCounts.filter { droplet.configuredAction(forTaps: $0) == .none }
        return ViewThatFits(in: .vertical) {
            pairedRows(assigned: assigned, off: off)
            pairedRows(assigned: assigned, off: [])
            pairedGlyphGrid(assigned.isEmpty ? Self.tapCounts : assigned)
        }
    }

    private func pairedRows(assigned: [Int], off: [Int]) -> some View {
        VStack(alignment: .leading, spacing: DroppySpacing.xs) {
            if !isAvailable || !hasAnyAction || !isListening {
                pairedStatusLine
            }
            ForEach(assigned, id: \.self) { taps in
                pairedRow(for: taps)
            }
            if !off.isEmpty {
                pairedOffRow(off, allOff: assigned.isEmpty)
            }
        }
    }

    private var pairedStatusLine: some View {
        Group {
            if !isAvailable {
                DropletText("No sensor")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.orange)
            } else if !hasAnyAction {
                DropletText("Tap to assign actions")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.orange)
            } else {
                DropletText("Paused")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private func pairedRow(for taps: Int) -> some View {
        let actionType = droplet.configuredAction(forTaps: taps)
        return Button {
            handleSlotTap(taps: taps, isAssigned: true)
        } label: {
            ViewThatFits(in: .horizontal) {
                pairedRowLayout(actionType: actionType, showsActionLabel: true) {
                    Text(verbatim: ThumpDroplet.tapLabel(for: taps))
                }
                pairedRowLayout(actionType: actionType, showsActionLabel: true) {
                    Text(verbatim: ThumpDroplet.tapShortLabel(for: taps))
                }
                pairedRowLayout(actionType: actionType, showsActionLabel: true) {
                    Text(verbatim: "\(taps)×")
                }
                pairedRowLayout(actionType: actionType, showsActionLabel: false) {
                    Text(verbatim: "\(taps)×")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(slotHelp(taps: taps, actionType: actionType))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: String(dropletLocalized: "%1$@: %2$@"), ThumpDroplet.tapLabel(for: taps), actionType.localizedTitle))
    }

    private func pairedRowLayout<Label: View>(
        actionType: ThumpActionType,
        showsActionLabel: Bool,
        @ViewBuilder label: () -> Label
    ) -> some View {
        HStack(spacing: DroppySpacing.sm) {
            label()
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: DroppySpacing.sm)
            HStack(spacing: DroppySpacing.xsm) {
                Image(systemName: actionType.iconName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                if showsActionLabel {
                    Text(verbatim: actionType.localizedShortLabel)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }

    private func pairedOffRow(_ off: [Int], allOff: Bool) -> some View {
        let names = offTapsLabel(off, allOff: allOff)
        return Button {
            _ = droplet.host?.workspace.openSettings()
        } label: {
            ViewThatFits(in: .horizontal) {
                pairedOffLayout(Text(verbatim: names))
                pairedOffLayout(Text(verbatim: allOff ? String(dropletLocalized: "All taps") : String(dropletLocalized: "Others")))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: String(dropletLocalized: "%1$@: %2$@"), names, String(dropletLocalized: "Off")))
    }

    private func pairedOffLayout(_ label: Text) -> some View {
        HStack(spacing: DroppySpacing.sm) {
            label
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: DroppySpacing.sm)
            DropletText("Off")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private func pairedGlyphGrid(_ tapsList: [Int]) -> some View {
        HStack(spacing: DroppySpacing.md) {
            ForEach(tapsList, id: \.self) { taps in
                let actionType = droplet.configuredAction(forTaps: taps)
                Button {
                    handleSlotTap(taps: taps, isAssigned: actionType != .none)
                } label: {
                    HStack(spacing: DroppySpacing.xsm) {
                        Text(verbatim: "\(taps)×")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
                        Image(systemName: actionType == .none ? "hand.tap" : actionType.iconName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(
                                actionType == .none
                                    ? AdaptiveColors.notchSurfaceTertiaryText
                                    : AdaptiveColors.notchSurfaceSecondaryText
                            )
                    }
                }
                .buttonStyle(.plain)
                .help(slotHelp(taps: taps, actionType: actionType))
            }
        }
    }

    // MARK: - Helpers & Actions

    private func handleSlotTap(taps: Int, isAssigned: Bool) {
        if isAssigned && isAvailable {
            _ = droplet.triggerConfiguredAction(forTaps: taps)
        } else {
            _ = droplet.host?.workspace.openSettings()
        }
    }

    private func openCalibration() {
        if droplet.host?.workspace.openSettingsPage("calibration", title: String(dropletLocalized: "Calibration")) != true {
            _ = droplet.host?.workspace.openSettings()
        }
    }

    private func slotHelp(taps: Int, actionType: ThumpActionType) -> String {
        let tapName = ThumpDroplet.tapLabel(for: taps)
        if actionType == .none {
            return String(format: String(dropletLocalized: "%1$@: Off"), tapName)
        }
        return String(format: String(dropletLocalized: "%1$@: %2$@"), tapName, actionType.localizedTitle)
    }

    private func offTapsLabel(_ off: [Int], allOff: Bool) -> String {
        if allOff {
            return String(dropletLocalized: "All taps")
        }
        let names = off.map { ThumpDroplet.tapShortLabel(for: $0) }
        return ListFormatter.localizedString(byJoining: names)
    }

    private func contextMenuItems() -> [DropletLiquidMenuItem] {
        var items: [DropletLiquidMenuItem] = []
        if hasAnyAction && isAvailable {
            items.append(
                DropletLiquidMenuItem(
                    id: "toggle_listening",
                    title: isListening
                        ? String(dropletLocalized: "Stop listening")
                        : String(dropletLocalized: "Start listening"),
                    systemImage: isListening ? "pause.fill" : "play.fill"
                ) {
                    droplet.toggleListening(showHUD: true)
                }
            )
        }
        if isAvailable {
            items.append(
                DropletLiquidMenuItem(
                    id: "open_calibration",
                    title: String(dropletLocalized: "Recalibrate"),
                    systemImage: "slider.horizontal.3"
                ) {
                    openCalibration()
                }
            )
        }
        items.append(
            DropletLiquidMenuItem(
                id: "open_settings",
                title: String(dropletLocalized: "Open settings"),
                systemImage: "gearshape",
                beginsGroup: true
            ) {
                _ = droplet.host?.workspace.openSettings()
            }
        )
        return items
    }
}
