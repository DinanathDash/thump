import Combine
import DroppyKit
import SwiftUI

// MARK: - Command Center

extension ThumpDroplet: CommandCenterTileProviding {
    public static let commandCenterToggleTileID: DropletCommandCenterTileID = "thump.listening"

    public var commandCenterTiles: [DropletCommandCenterTileDescriptor] {
        [
            DropletCommandCenterTileDescriptor(
                id: Self.commandCenterToggleTileID,
                title: "Thump",
                subtitle: String(dropletLocalized: "Chassis tap detection"),
                systemImage: "hand.tap.fill",
                supportedSizes: [.small, .wide],
                defaultSize: .wide,
                supportsIslandCompact: true,
                supportsDetailPopover: true
            )
        ]
    }

    public func makeCommandCenterTileView(
        _ tileID: DropletCommandCenterTileID,
        context: DropletCommandCenterTileContext
    ) -> AnyView {
        AnyView(ThumpCommandCenterTileView(droplet: self, context: context))
    }

    public func makeCommandCenterDetailPopover(
        _ tileID: DropletCommandCenterTileID,
        context: DropletCommandCenterDetailContext
    ) -> AnyView? {
        AnyView(ThumpCommandCenterDetailView(droplet: self, context: context))
    }

    public var commandCenterLiveStatus: AnyPublisher<DropletCommandCenterLiveStatus?, Never> {
        commandCenterLiveStatusPublisher
    }
}

private struct ThumpCommandCenterTileView: View {
    @ObservedObject var droplet: ThumpDroplet
    let context: DropletCommandCenterTileContext

    private var subtitle: String {
        if !droplet.isSensorAvailable {
            return String(dropletLocalized: "No sensor")
        }
        if !droplet.hasAnyAction() {
            return String(dropletLocalized: "Set actions")
        }
        return droplet.isListening
            ? String(dropletLocalized: "Listening")
            : String(dropletLocalized: "Stopped")
    }

    var body: some View {
        DropletCommandCenterToggleTile(
            title: "Thump",
            subtitle: subtitle,
            systemImage: "hand.tap.fill",
            isOn: droplet.isListening,
            accentColor: .green,
            target: context.target,
            isEditing: context.isEditing
        ) {
            if !droplet.isSensorAvailable || !droplet.hasAnyAction() {
                droplet.host?.workspace.openSettings()
                context.dismissPanel()
            } else {
                droplet.toggleListening(showHUD: false)
            }
        }
    }
}

private struct ThumpCommandCenterDetailView: View {
    @ObservedObject var droplet: ThumpDroplet
    let context: DropletCommandCenterDetailContext
    @State private var selectedProfile: String = ThumpSurfaceProfile.dynamic.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.md) {
            HStack(spacing: DroppySpacing.sm) {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(droplet.isListening ? Color.green : AdaptiveColors.secondaryTextAuto)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Thump")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    Text(droplet.isListening
                        ? String(dropletLocalized: "Listening for chassis taps")
                        : String(dropletLocalized: "Detection stopped"))
                        .font(.system(size: 12))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                }
                Spacer(minLength: 0)
                Button(droplet.isListening ? String(dropletLocalized: "Stop") : String(dropletLocalized: "Start")) {
                    if droplet.hasAnyAction() {
                        droplet.toggleListening(showHUD: false)
                    } else {
                        droplet.host?.workspace.openSettings()
                        context.dismissPanel()
                    }
                }
                .dropletSettingsButton(prominent: !droplet.isListening, compact: true)
                .disabled(!droplet.isSensorAvailable)
            }

            if droplet.isSensorAvailable {
                DropletLiquidMenuPicker(
                    String(dropletLocalized: "Surface profile"),
                    selection: Binding(
                        get: { selectedProfile },
                        set: { newRaw in
                            selectedProfile = newRaw
                            droplet.setSurfaceProfile(ThumpSurfaceProfile.from(raw: newRaw))
                        }
                    ),
                    options: ThumpSurfaceProfile.allCases.map { profile in
                        SettingsPickerOption(
                            id: profile.rawValue,
                            title: profile.localizedDisplayName,
                            icon: profile.iconName
                        )
                    }
                )

                VStack(spacing: DroppySpacing.xsm) {
                    ForEach(2...4, id: \.self) { taps in
                        let actionRaw = droplet.configuredActionType(forTaps: taps)
                        let actionTitle = ThumpActionType(rawValue: actionRaw)?.localizedTitle ?? String(dropletLocalized: "None")
                        HStack {
                            Text(ThumpDroplet.tapLabel(for: taps))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                            Spacer(minLength: 0)
                            Text(actionTitle)
                                .font(.system(size: 12))
                                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                            if actionRaw != ThumpActionType.none.rawValue {
                                Button(String(dropletLocalized: "Run")) {
                                    _ = droplet.triggerConfiguredAction(forTaps: taps)
                                }
                                .dropletSettingsButton(compact: true)
                            }
                        }
                    }
                }
            } else {
                DropletText("This Mac does not have a supported internal accelerometer.")
                    .font(.system(size: 12))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            }

            HStack(spacing: DroppySpacing.sm) {
                Button(String(dropletLocalized: "Recalibrate")) {
                    if droplet.host?.workspace.openSettingsPage("calibration", title: String(dropletLocalized: "Calibration")) != true {
                        droplet.host?.workspace.openSettings()
                    }
                    context.dismissPanel()
                }
                .dropletSettingsButton(compact: true)

                Spacer(minLength: 0)

                Button(String(dropletLocalized: "Settings")) {
                    droplet.host?.workspace.openSettings()
                    context.dismissPanel()
                }
                .dropletSettingsButton(compact: true)
            }
        }
        .padding(DroppySpacing.md)
        .frame(width: context.width, alignment: .leading)
        .onAppear {
            selectedProfile = droplet.activeSurfaceProfile().rawValue
        }
    }
}

// MARK: - Thunderstorm

extension ThumpDroplet: ThunderstormProviding {
    public var thunderstormCommands: [DropletThunderstormCommand] {
        let configuredShortcut = host?.shortcuts.currentShortcut(id: Self.toggleShortcutID)?.displayString
        var commands: [DropletThunderstormCommand] = [
            DropletThunderstormCommand(
                id: "toggle_listening",
                title: isListening
                    ? String(dropletLocalized: "Stop Thump listening")
                    : String(dropletLocalized: "Start Thump listening"),
                subtitle: isSensorAvailable
                    ? String(format: String(dropletLocalized: "Toggle chassis tap detection (%@)"), activeSurfaceProfile().localizedDisplayName)
                    : String(dropletLocalized: "Hardware accelerometer unavailable"),
                keywords: ["thump", "tap", "listen", "toggle", "pause", "resume", "accelerometer"],
                alias: "thump",
                systemImage: "hand.tap.fill",
                section: "Thump",
                shortcutHint: configuredShortcut,
                isPinnedEligible: true
            )
        ]

        for taps in 2...4 {
            let actionRaw = configuredActionType(forTaps: taps)
            let actionTitle = ThumpActionType(rawValue: actionRaw)?.localizedTitle ?? String(dropletLocalized: "None")
            commands.append(
                DropletThunderstormCommand(
                    id: "trigger_\(taps)",
                    title: String(format: String(dropletLocalized: "Trigger %@"), ThumpDroplet.tapLabel(for: taps).lowercased()),
                    subtitle: actionRaw == ThumpActionType.none.rawValue
                        ? String(dropletLocalized: "No action assigned")
                        : String(format: String(dropletLocalized: "Runs %@"), actionTitle),
                    keywords: ["thump", "tap", "\(taps)", ThumpDroplet.tapLabel(for: taps).lowercased(), actionRaw.lowercased()],
                    systemImage: "hand.tap",
                    section: "Thump"
                )
            )
        }

        commands.append(
            DropletThunderstormCommand(
                id: "open_calibration",
                title: String(dropletLocalized: "Recalibrate Thump"),
                subtitle: String(dropletLocalized: "Open the tap calibration wizard"),
                keywords: ["thump", "calibrate", "calibration", "sensor", "wizard"],
                systemImage: "slider.horizontal.3",
                section: "Thump"
            )
        )
        commands.append(
            DropletThunderstormCommand(
                id: "open_settings",
                title: String(dropletLocalized: "Open Thump settings"),
                subtitle: String(dropletLocalized: "Configure tap actions, surface profile, and sensitivity"),
                keywords: ["thump", "settings", "preferences", "configure"],
                systemImage: "gearshape",
                section: "Thump"
            )
        )

        return commands
    }

    public var thunderstormSlashCommands: [DropletThunderstormSlashCommand] {
        [
            DropletThunderstormSlashCommand(
                id: "thump",
                command: "thump",
                title: "Thump",
                subtitle: String(dropletLocalized: "Toggle tap detection or trigger configured tap actions"),
                systemImage: "hand.tap.fill"
            )
        ]
    }

    public func searchThunderstorm(
        query: String,
        context: DropletThunderstormSearchContext
    ) async -> [DropletThunderstormResult] {
        let needle = context.normalizedQuery
        let inScope = context.activeScope == "thump"

        let matches = thunderstormCommands.compactMap { command -> DropletThunderstormResult? in
            if needle.isEmpty && !inScope {
                return nil
            }
            let haystack = ([command.title, command.subtitle ?? "", command.alias ?? ""] + command.keywords)
                .joined(separator: " ")
                .lowercased()
            let score: Double
            if needle.isEmpty {
                score = command.id == "toggle_listening" ? 0.95 : 0.75
            } else if command.alias?.lowercased() == needle || command.title.lowercased().hasPrefix(needle) {
                score = 0.95
            } else if haystack.contains(needle) {
                score = 0.80
            } else {
                return nil
            }

            return DropletThunderstormResult(
                id: command.id,
                title: command.title,
                subtitle: command.subtitle,
                section: "Thump",
                icon: .symbol(command.systemImage),
                relevance: score,
                badges: command.id == "toggle_listening"
                    ? [isListening ? String(dropletLocalized: "Listening") : String(dropletLocalized: "Stopped")]
                    : [],
                isPinnedEligible: command.isPinnedEligible
            )
        }

        return Array(matches.sorted { $0.relevance > $1.relevance }.prefix(context.maxResults))
    }

    public func thunderstormActions(for resultID: String) -> [DropletThunderstormAction] {
        var actions: [DropletThunderstormAction] = [
            DropletThunderstormAction(
                id: "toggle_listening",
                title: isListening
                    ? String(dropletLocalized: "Stop listening")
                    : String(dropletLocalized: "Start listening"),
                systemImage: isListening ? "stop.fill" : "play.fill",
                isEnabled: isSensorAvailable
            ),
            DropletThunderstormAction(
                id: "open_settings",
                title: String(dropletLocalized: "Open settings"),
                systemImage: "gearshape",
                group: String(dropletLocalized: "Configure")
            )
        ]
        if resultID == "open_settings" {
            actions.removeLast()
        }
        return actions
    }

    public func performThunderstormAction(
        resultID: String,
        actionID: String?,
        context: DropletThunderstormActionContext
    ) async -> DropletThunderstormOutcome {
        let targetID = actionID ?? resultID
        switch targetID {
        case "toggle_listening":
            guard isSensorAvailable else {
                return .failed(String(dropletLocalized: "This Mac does not have a supported accelerometer."))
            }
            guard hasAnyAction() || isListening else {
                return .openSettings(pageID: nil)
            }
            toggleListening()
            return .toast(isListening ? String(dropletLocalized: "Thump is listening") : String(dropletLocalized: "Thump stopped"))

        case "trigger_2", "trigger_3", "trigger_4":
            guard let taps = Int(targetID.replacingOccurrences(of: "trigger_", with: "")) else {
                return .failed(String(dropletLocalized: "Invalid tap sequence."))
            }
            guard let actionName = triggerConfiguredAction(forTaps: taps) else {
                return .failed(String(format: String(dropletLocalized: "No action assigned to %@."), ThumpDroplet.tapLabel(for: taps).lowercased()))
            }
            return .toast(String(format: String(dropletLocalized: "Triggered %@"), actionName))

        case "open_calibration":
            return .openSettings(pageID: "calibration")

        case "open_settings":
            return .openSettings(pageID: nil)

        default:
            return .dismiss
        }
    }
}

// MARK: - Companion Widget

extension ThumpDroplet: CompanionWidgetProviding {
    public var companionWidgetSnapshot: AnyPublisher<DropletCompanionWidgetSnapshot?, Never> {
        companionSnapshotPublisher
    }

    public func performCompanionWidgetAction(_ actionID: String) async {
        switch actionID {
        case "toggle_listening":
            guard isSensorAvailable, hasAnyAction() || isListening else { return }
            toggleListening()
        case "trigger_2":
            _ = triggerConfiguredAction(forTaps: 2)
        default:
            break
        }
    }
}
