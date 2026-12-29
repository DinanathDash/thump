import Foundation
import Combine
import DroppyKit
import SwiftUI
import AppKit

/// The class Droppy's loader instantiates, named in the bundle's
/// `NSPrincipalClass`. Keep it empty: it runs before the host is ready.
@objc(ThumpPrincipal)
public final class ThumpPrincipal: NSObject, DropletPrincipal {
    public override init() { super.init() }

    @MainActor public func makeDroplet() -> AnyObject { ThumpDroplet() }
}

// =============================================================================
// THUMP - CHASSIS TAP DETECTOR DROPLET
// =============================================================================

@MainActor
public final class ThumpDroplet: NSObject, ObservableObject, Droplet, HUDPresenting {
    /// Must equal `DroppyDropletID` in the bundle's Info.plist and `id` in
    /// droplet.json. The loader refuses the bundle if the three disagree.
    public nonisolated static let id: DropletID = "thump"
    public static let widgetID = ShelfWidgetID("thump")
    public static let toggleShortcutID = "thump.toggle"

    public var host: DropletHost?
    @Published public var detector: ThumpDetector?
    public var actionRunner: ThumpActionRunner?

    /// Optional test factory for creating custom/mocked ThumpDetector.
    public var makeDetector: ((DropletHost, ThumpActionRunner) -> ThumpDetector)?
    
    // Live Activity publisher
    @Published private var liveActivitySubject: LiveActivityState? = nil
    @Published private var commandCenterLiveStatusSubject: DropletCommandCenterLiveStatus? = nil
    @Published private var companionSnapshotSubject: DropletCompanionWidgetSnapshot? = nil
    @Published public var lastTapLabel: String?
    
    @Published public var isListening: Bool = false
    
    private var dismissalTask: Task<Void, Never>?

    public var shortcutLabel: String {
        if let shortcut = host?.shortcuts.currentShortcut(id: Self.toggleShortcutID) {
            return shortcut.displayString
        }
        return String(dropletLocalized: "Set up")
    }

    var commandCenterLiveStatusPublisher: AnyPublisher<DropletCommandCenterLiveStatus?, Never> {
        $commandCenterLiveStatusSubject.eraseToAnyPublisher()
    }

    var companionSnapshotPublisher: AnyPublisher<DropletCompanionWidgetSnapshot?, Never> {
        $companionSnapshotSubject.eraseToAnyPublisher()
    }

    var isSensorAvailable: Bool {
        detector?.accelService.available() ?? ThumpAccelerometerService.isHardwareAvailable
    }

    static func tapLabel(for taps: Int) -> String {
        switch taps {
        case 2: return String(dropletLocalized: "Double tap")
        case 3: return String(dropletLocalized: "Triple tap")
        case 4: return String(dropletLocalized: "Quad tap")
        default: return String(format: String(dropletLocalized: "%lld taps"), taps)
        }
    }

    static func tapShortLabel(for taps: Int) -> String {
        switch taps {
        case 2: return String(dropletLocalized: "Double")
        case 3: return String(dropletLocalized: "Triple")
        case 4: return String(dropletLocalized: "Quad")
        default: return "\(taps)×"
        }
    }

    func activeSurfaceProfile() -> ThumpSurfaceProfile {
        let rawProfile = host?.preferences.value(forKey: "thump.surfaceProfile", default: ThumpSurfaceProfile.dynamic.rawValue)
            ?? ThumpSurfaceProfile.dynamic.rawValue
        return ThumpSurfaceProfile.from(raw: rawProfile)
    }

    func setSurfaceProfile(_ profile: ThumpSurfaceProfile) {
        host?.preferences.setValue(profile.rawValue, forKey: "thump.surfaceProfile")
        let hasCal = host?.preferences.value(forKey: "thump.hasCalibrated", default: false) ?? false
        if !hasCal {
            host?.preferences.setValue(profile.defaultThreshold, forKey: "thump.accelThreshold")
            host?.preferences.setValue(profile.defaultGroupingWindow, forKey: "thump.groupingWindow")
            host?.preferences.setValue(profile.defaultCooldown, forKey: "thump.cooldown")
        }
        refreshPublishedSnapshots()
    }

    func configuredActionType(forTaps taps: Int) -> String {
        host?.preferences.value(forKey: "thump.actionType.\(taps)", default: ThumpActionType.none.rawValue)
            ?? ThumpActionType.none.rawValue
    }

    func configuredAction(forTaps taps: Int) -> ThumpActionType {
        ThumpActionType(rawValue: configuredActionType(forTaps: taps)) ?? .none
    }

    @discardableResult
    func triggerConfiguredAction(forTaps taps: Int) -> String? {
        guard let actionName = actionRunner?.executeAction(forTaps: taps) else { return nil }
        let actionType = configuredAction(forTaps: taps)
        if actionType != .none {
            presentActionFeedback(taps: taps, actionType: actionType)
        } else {
            presentTapFeedback(for: actionName.lowercased())
        }
        return actionName
    }

    func refreshPublishedSnapshots() {
        let available = isSensorAvailable
        let profile = activeSurfaceProfile()
        commandCenterLiveStatusSubject = isListening
            ? DropletCommandCenterLiveStatus(
                text: String(dropletLocalized: "On"),
                systemImage: "hand.tap.fill",
                accessibilityLabel: String(dropletLocalized: "Thump listening"),
                tintHex: "#34C759"
            )
            : nil

        var actions: [DropletCompanionWidgetAction] = []
        if available && (hasAnyAction() || isListening) {
            actions.append(
                DropletCompanionWidgetAction(
                    id: "toggle_listening",
                    title: isListening ? String(dropletLocalized: "Stop") : String(dropletLocalized: "Start"),
                    systemImage: isListening ? "stop.fill" : "play.fill"
                )
            )
        }
        if configuredActionType(forTaps: 2) != ThumpActionType.none.rawValue {
            actions.append(
                DropletCompanionWidgetAction(
                    id: "trigger_2",
                    title: String(dropletLocalized: "Double tap"),
                    systemImage: "hand.tap"
                )
            )
        }

        companionSnapshotSubject = DropletCompanionWidgetSnapshot(
            id: "thump.status",
            title: "Thump",
            value: !available
                ? String(dropletLocalized: "Unavailable")
                : (isListening ? String(dropletLocalized: "Listening") : String(dropletLocalized: "Stopped")),
            subtitle: lastTapLabel.map { String(format: String(dropletLocalized: "Last: %@"), $0) } ?? profile.localizedDisplayName,
            systemImage: "hand.tap.fill",
            accentHex: isListening ? "#34C759" : nil,
            actions: actions
        )

        host?.commandCenter.invalidateLiveStatus()
        host?.thunderstorm.invalidateResults()
    }
    
    public func activate(host: DropletHost) throws {
        self.host = host
        host.log.info("Thump activated")

        host.shortcuts.register(
            id: Self.toggleShortcutID,
            title: String(dropletLocalized: "Start or stop Thump listening"),
            defaultShortcut: nil
        ) { [weak self] in
            self?.toggleListening(showHUD: true)
        }
        
        let runner = ThumpActionRunner(host: host)
        self.actionRunner = runner
        
        let detector: ThumpDetector
        if let make = makeDetector {
            detector = make(host, runner)
        } else {
            detector = ThumpDetector(host: host, actionRunner: runner)
        }

        detector.onTapActionExecuted = { [weak self] taps, actionType in
            self?.presentActionFeedback(taps: taps, actionType: actionType)
        }
        detector.onThumpDetected = { [weak self] actionName in
            guard let self, self.detector?.onTapActionExecuted == nil else { return }
            self.presentTapFeedback(for: actionName.lowercased())
        }
        detector.onStateChange = { [weak self] listening in
            self?.isListening = listening
            self?.host?.preferences.setValue(listening, forKey: "thump.isListening")
            self?.refreshPublishedSnapshots()
        }
        self.detector = detector
        
        let wasListening = host.preferences.value(forKey: "thump.isListening", default: false)
        let anyAction = hasAnyAction()
        ThumpLogger.log("ThumpDroplet activated. wasListening=\(wasListening), hasAnyAction=\(anyAction)")
        if wasListening && anyAction {
            detector.start()
        } else {
            if wasListening && !anyAction {
                ThumpLogger.log("[WARN] Thump preference has isListening=true, but no actions are assigned. Set an action in Droplet Settings to start.")
            }
            self.isListening = false
        }
        refreshPublishedSnapshots()
    }

    public func hasAnyAction() -> Bool {
        guard let host = host else { return false }
        return (2...4).contains { taps in
            host.preferences.value(forKey: "thump.actionType.\(taps)", default: "None") != "None"
        }
    }

    public func deactivate() {
        dismissalTask?.cancel()
        dismissalTask = nil
        host?.shortcuts.unregister(id: Self.toggleShortcutID)
        liveActivitySubject = nil
        commandCenterLiveStatusSubject = nil
        companionSnapshotSubject = nil
        detector?.onTapActionExecuted = nil
        detector?.onThumpDetected = nil
        detector?.onStateChange = nil
        detector?.onRawWaveformSample = nil
        detector?.stop()
        detector = nil
        actionRunner?.terminateAllProcesses()
        actionRunner = nil
        host = nil
    }

    public func toggleListening(showHUD: Bool = true) {
        if !isSensorAvailable {
            if showHUD {
                ThumpHUD.presentUnavailable(host: host)
            }
            return
        }
        if isListening {
            detector?.stop()
        } else {
            guard hasAnyAction() else {
                if showHUD {
                    ThumpHUD.presentNoActions(host: host)
                }
                return
            }
            detector?.start()
        }
        if showHUD {
            ThumpHUD.presentToggle(isListening: isListening, host: host)
        }
    }
    
    public func showLiveActivity(for actionName: String) {
        presentTapFeedback(for: actionName)
    }

    public func presentActionFeedback(taps: Int, actionType: ThumpActionType) {
        let title = actionType.localizedTitle
        self.lastTapLabel = title
        refreshPublishedSnapshots()

        ThumpHUD.presentAction(taps: taps, actionType: actionType, host: host)

        liveActivitySubject = LiveActivityState(
            priority: .status,
            kind: .custom,
            accessibilityTitle: String(dropletLocalized: "Thump detected"),
            accessibilityValue: { title }
        )

        dismissalTask?.cancel()
        dismissalTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.liveActivitySubject = nil
        }
    }

    public func presentTapFeedback(for actionName: String) {
        self.lastTapLabel = actionName
        refreshPublishedSnapshots()

        ThumpHUD.presentFallback(actionName: actionName, host: host)

        liveActivitySubject = LiveActivityState(
            priority: .status,
            kind: .custom,
            accessibilityTitle: String(dropletLocalized: "Thump detected"),
            accessibilityValue: { actionName }
        )

        dismissalTask?.cancel()
        dismissalTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.liveActivitySubject = nil
        }
    }
}

// MARK: - Shelf widget

extension ThumpDroplet: ShelfWidgetProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [
            ShelfWidgetDescriptor(
                id: "thump",
                title: "Thump",
                systemImage: "hand.tap.fill",
                layoutTraits: ShelfWidgetLayoutTraits(
                    preferredSoloWidth: 415,
                    preferredPairedWidth: 200,
                    contentHeight: .fixed(ThumpWidgetView.contentHeight),
                    notchWrap: ShelfWidgetNotchWrapTraits(headerHeight: 34, besideExtent: 78)
                )
            )
        ]
    }

    public func makeWidgetView(_ id: ShelfWidgetID, context: ShelfWidgetContext) -> AnyView {
        AnyView(ThumpWidgetView(droplet: self, context: context))
    }

    public func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? { nil }
}

// MARK: - Settings Pane
extension ThumpDroplet: SettingsPagesProviding {
    public func makeSettingsPane(context: SettingsPaneContext) -> AnyView {
        AnyView(ThumpSettingsPane(droplet: self, context: context))
    }
    
    public func makeSettingsPage(id: String, context: SettingsPaneContext) -> AnyView? {
        if id == "calibration" {
            if let detector = detector {
                return AnyView(ThumpCalibrationWizard(detector: detector))
            } else {
                return AnyView(DropletText("Sensor inactive").frame(maxWidth: .infinity, maxHeight: .infinity))
            }
        }
        return nil
    }
}

// MARK: - Live Activity
extension ThumpDroplet: LiveActivityProviding {
    public var liveActivityState: AnyPublisher<LiveActivityState?, Never> {
        $liveActivitySubject.eraseToAnyPublisher()
    }
    
    public func makeCompactLeading() -> AnyView {
        AnyView(
            Image(systemName: "hand.tap.fill")
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .medium))
                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
        )
    }

    public func makeCompactLeading(context: CompactLiveActivityContext) -> AnyView {
        makeCompactLeading()
    }
    
    public func makeCompactTrailing() -> AnyView {
        AnyView(
            Text(lastTapLabel ?? "")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
                .id(lastTapLabel)
        )
    }

    public func makeCompactTrailing(context: CompactLiveActivityContext) -> AnyView {
        makeCompactTrailing()
    }
    
    public func makeCompanionCompact(context: CompactLiveActivityContext) -> AnyView {
        AnyView(
            Image(systemName: "hand.tap.fill")
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .medium))
                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
        )
    }
    
    public func makeExpanded(context: LiveActivityContext) -> AnyView {
        AnyView(EmptyView())
    }
}

// MARK: - MCP Tools

extension ThumpDroplet: MCPToolProviding {
    public var mcpTools: [DropletMCPTool] {
        [
            DropletMCPTool(
                name: "get_status",
                title: "Get Thump status",
                summary: "Returns Thump's current state: listening status, hardware sensor availability, calibrated profile, and configured actions for 2, 3, and 4 taps."
            ),
            DropletMCPTool(
                name: "toggle_listening",
                title: "Toggle listening state",
                summary: "Toggles tap detection on or off."
            ),
            DropletMCPTool(
                name: "set_listening",
                title: "Set listening state",
                summary: "Starts or stops listening for chassis taps. Takes {\"enabled\": true|false}.",
                inputSchemaJSON: #"{"type":"object","properties":{"enabled":{"type":"boolean"}},"required":["enabled"]}"#
            ),
            DropletMCPTool(
                name: "trigger_tap_action",
                title: "Trigger tap action",
                summary: "Simulates and executes the action assigned to a given number of taps (2 for double, 3 for triple, 4 for quad tap), displaying native HUD feedback. Takes {\"taps\": 2}.",
                inputSchemaJSON: #"{"type":"object","properties":{"taps":{"type":"integer","minimum":2,"maximum":4}},"required":["taps"]}"#
            ),
            DropletMCPTool(
                name: "get_calibration_profile",
                title: "Get calibration profile",
                summary: "Returns the active accelerometer surface profile (dynamic, desk, lap), sensitivity multiplier, and effective thresholds."
            )
        ]
    }

    public func performMCPTool(named name: String, argumentsJSON: String) async throws -> String {
        switch name {
        case "get_status":
            let available = ThumpAccelerometerService.isHardwareAvailable
            let hasCalibrated = host?.preferences.value(forKey: "thump.hasCalibrated", default: false) ?? false
            let rawProfile = host?.preferences.value(forKey: "thump.surfaceProfile", default: ThumpSurfaceProfile.dynamic.rawValue) ?? ThumpSurfaceProfile.dynamic.rawValue
            let profile = ThumpSurfaceProfile.from(raw: rawProfile)
            let sensitivity = host?.preferences.value(forKey: "thump.sensitivityMultiplier", default: 1.0) ?? 1.0

            var actions: [String: String] = [:]
            for taps in 2...4 {
                let type = host?.preferences.value(forKey: "thump.actionType.\(taps)", default: "None") ?? "None"
                let payload = host?.preferences.value(forKey: "thump.actionPayload.\(taps)", default: "") ?? ""
                actions["\(taps)_taps"] = payload.isEmpty ? type : "\(type) (\(payload))"
            }

            let result: [String: Any] = [
                "is_listening": isListening,
                "sensor_available": available,
                "has_calibrated": hasCalibrated,
                "surface_profile": profile.displayName,
                "sensitivity_percentage": Int(round(sensitivity * 100)),
                "assigned_actions": actions
            ]
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted])
            return String(decoding: data, as: UTF8.self)

        case "toggle_listening":
            toggleListening()
            let result: [String: Any] = [
                "status": "ok",
                "is_listening": isListening
            ]
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted])
            return String(decoding: data, as: UTF8.self)

        case "set_listening":
            struct SetArgs: Decodable {
                let enabled: Bool
            }
            let args = try JSONDecoder().decode(SetArgs.self, from: Data(argumentsJSON.utf8))
            if args.enabled != isListening {
                toggleListening()
            }
            let result: [String: Any] = [
                "status": "ok",
                "is_listening": isListening
            ]
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted])
            return String(decoding: data, as: UTF8.self)

        case "trigger_tap_action":
            struct TriggerArgs: Decodable {
                let taps: Int
            }
            let args = try JSONDecoder().decode(TriggerArgs.self, from: Data(argumentsJSON.utf8))
            guard (2...4).contains(args.taps) else {
                throw NSError(domain: "ThumpMCP", code: 400, userInfo: [
                    NSLocalizedDescriptionKey: "Invalid taps count (\(args.taps)). Supported values: 2, 3, or 4."
                ])
            }
            let actionName = triggerConfiguredAction(forTaps: args.taps)
            let result: [String: Any] = [
                "status": actionName != nil ? "triggered" : "no_action_assigned",
                "taps": args.taps,
                "action": actionName ?? "None"
            ]
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted])
            return String(decoding: data, as: UTF8.self)

        case "get_calibration_profile":
            let rawProfile = host?.preferences.value(forKey: "thump.surfaceProfile", default: ThumpSurfaceProfile.dynamic.rawValue) ?? ThumpSurfaceProfile.dynamic.rawValue
            let profile = ThumpSurfaceProfile.from(raw: rawProfile)
            let accelThreshold = host?.preferences.value(forKey: "thump.accelThreshold", default: profile.defaultThreshold) ?? profile.defaultThreshold
            let sensitivity = host?.preferences.value(forKey: "thump.sensitivityMultiplier", default: 1.0) ?? 1.0
            let effectiveThreshold = accelThreshold * (1.0 / min(max(sensitivity, 0.50), 1.50))
            let groupingWindow = host?.preferences.value(forKey: "thump.groupingWindow", default: profile.defaultGroupingWindow) ?? profile.defaultGroupingWindow
            let cooldown = host?.preferences.value(forKey: "thump.cooldown", default: profile.defaultCooldown) ?? profile.defaultCooldown

            let result: [String: Any] = [
                "profile": profile.displayName,
                "accel_threshold": accelThreshold,
                "sensitivity_multiplier": sensitivity,
                "effective_threshold": effectiveThreshold,
                "grouping_window_seconds": groupingWindow,
                "cooldown_seconds": cooldown
            ]
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted])
            return String(decoding: data, as: UTF8.self)

        default:
            throw NSError(domain: "ThumpMCP", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Unknown MCP tool named '\(name)'."
            ])
        }
    }
}

// MARK: - Bundle & Links

private final class ThumpBundleToken {}

extension Bundle {
    /// The `.droplet` bundle: Thump's identity, version, icon and resources.
    public nonisolated static let thump = Bundle(for: ThumpBundleToken.self)
}

/// Links for Thump documentation, repository, and legal notices.
public enum ThumpLinks {
    public static let source = "https://gitlab.com/droppyformac1/droplets/-/tree/main/droplets/thump"
    public static let license = "https://gitlab.com/droppyformac1/droplets/-/blob/main/droplets/thump/NOTICE.md"

    @MainActor
    public static func openAcknowledgements() {
        if let url = Bundle.thump.url(forResource: "Acknowledgements", withExtension: "txt", subdirectory: "Assets/Legal") {
            NSWorkspace.shared.open(url)
        } else if let url = URL(string: license) {
            NSWorkspace.shared.open(url)
        }
    }
}

extension DropletKeyboardShortcut {
    /// The shortcut formatted the way Droppy's Shortcuts page displays it.
    var displayString: String {
        var result = ""
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }

        result += Self.keyName(for: keyCode)
        return result
    }

    private static func keyName(for keyCode: UInt16) -> String {
        switch keyCode {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "O"
        case 32: return "U"
        case 33: return "["
        case 34: return "I"
        case 35: return "P"
        case 36: return "↩"
        case 37: return "L"
        case 38: return "J"
        case 39: return "'"
        case 40: return "K"
        case 41: return ";"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 45: return "N"
        case 46: return "M"
        case 47: return "."
        case 48: return "⇥"
        case 49: return "Space"
        case 50: return "`"
        case 51: return "⌫"
        case 53: return "⎋"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default: return "Key \(keyCode)"
        }
    }
}

