import SwiftUI
import DroppyKit
import AppKit
import UniformTypeIdentifiers

struct ThumpSettingsPane: View {
    @ObservedObject var droplet: ThumpDroplet
    let context: SettingsPaneContext
    
    @Environment(\.dropletSettingsPageOpener) private var opener
    @State private var showingWizard = false
    @State private var redrawCounter = 0
    @State private var isExportingLogs = false
    var body: some View {
        let _ = redrawCounter
        DropletSettingsPane {
            let available = droplet.isSensorAvailable
            let hasCalibrated = droplet.host?.preferences.value(forKey: "thump.hasCalibrated", default: false) ?? false

            DropletSettingsSection(header: { DropletText("Calibration") }) {
                DropletSettingsCard {
                    if available {
                        DropletToggleRow(title: String(dropletLocalized: "Enable thump"), isOn: Binding(
                            get: { droplet.isListening },
                            set: { if $0 { droplet.detector?.start() } else { droplet.detector?.stop() } }
                        ))

                        DropletControlRow(
                            title: String(dropletLocalized: "Toggle shortcut"),
                            infoTip: String(dropletLocalized: "Set it on Droppy's Shortcuts page.")
                        ) {
                            Button(droplet.shortcutLabel) {
                                _ = droplet.host?.workspace.openShortcuts()
                            }
                        }
                    } else {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.body)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 3) {
                                DropletText("Chassis Accelerometer Unavailable")
                                    .font(.subheadline.weight(.semibold))
                                DropletText("This Mac does not have a supported Apple Silicon internal accelerometer (Apple SPU). Thump requires hardware motion sensors to detect chassis taps.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, DroppySpacing.xs)
                    }
                    
                    if droplet.isListening {
                        VStack(alignment: .leading, spacing: DroppySpacing.sm) {
                            DropletText("Live sensor activity")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            
                            ZStack {
                                VStack(alignment: .leading, spacing: DroppySpacing.sm) {
                                    if let detector = droplet.detector {
                                        LiveSensorView(detector: detector)
                                    } else {
                                        DropletText("Sensor inactive")
                                            .foregroundStyle(.secondary)
                                    }
                                    
                                    let rawProfile = droplet.host?.preferences.value(forKey: "thump.surfaceProfile", default: ThumpSurfaceProfile.dynamic.rawValue) ?? ThumpSurfaceProfile.dynamic.rawValue
                                    let activeProfile = ThumpSurfaceProfile.from(raw: rawProfile)
                                    let accelThreshold = droplet.host?.preferences.value(forKey: "thump.accelThreshold", default: activeProfile.defaultThreshold) ?? activeProfile.defaultThreshold
                                    let sensitivity = droplet.host?.preferences.value(forKey: "thump.sensitivityMultiplier", default: 1.0) ?? 1.0
                                    let effectiveThreshold = accelThreshold * (1.0 / min(max(sensitivity, 0.50), 1.50))
                                    let groupingWindow = droplet.host?.preferences.value(forKey: "thump.groupingWindow", default: activeProfile.defaultGroupingWindow) ?? activeProfile.defaultGroupingWindow
                                    let cooldown = droplet.host?.preferences.value(forKey: "thump.cooldown", default: activeProfile.defaultCooldown) ?? activeProfile.defaultCooldown
                                    
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(String(format: String(dropletLocalized: "Profile: %@"), activeProfile.localizedDisplayName))
                                        Text(String(format: String(dropletLocalized: "Sensitivity: %lld%%"), Int(round(sensitivity * 100))))
                                        Text(String(format: String(dropletLocalized: "Threshold: %.3f"), effectiveThreshold))
                                        Text(String(format: String(dropletLocalized: "Window: %.2f s"), groupingWindow))
                                        Text(String(format: String(dropletLocalized: "Cooldown: %.2f s"), cooldown))
                                    }
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .padding(.top, DroppySpacing.sm)
                                }
                                .blur(radius: hasCalibrated ? 0 : 8)
                                .allowsHitTesting(hasCalibrated)

                                if !hasCalibrated {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(.ultraThinMaterial)
                                            .opacity(0.88)

                                        VStack(spacing: 8) {
                                            Image(systemName: "slider.horizontal.3")
                                                .font(.system(size: 20, weight: .medium))
                                                .foregroundStyle(.secondary)

                                            DropletText("Calibration Required")
                                                .font(.subheadline.weight(.semibold))

                                            DropletText("Calibrate sensor to detect taps accurately on this Mac.")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .multilineTextAlignment(.center)
                                                .padding(.horizontal, 20)

                                            Button(String(dropletLocalized: "Start Calibration Wizard")) {
                                                if let opener = opener {
                                                    opener(page: "calibration", title: String(dropletLocalized: "Calibration"))
                                                } else {
                                                    showingWizard = true
                                                }
                                            }
                                            .dropletSettingsButton(prominent: true)
                                            .padding(.top, 2)
                                        }
                                        .padding(.vertical, 14)
                                        .padding(.horizontal, 12)
                                    }
                                }
                            }
                        }
                    } else if available {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color.secondary.opacity(0.4))
                                .frame(width: 8, height: 8)
                            DropletText("Thump is stopped.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, DroppySpacing.xs)
                    }
                }
            }
            
            if available && droplet.isListening {
                DropletSettingsSection(header: { DropletText("Operating surface") }) {
                    DropletSettingsCard {
                        let rawProfile = droplet.host?.preferences.value(forKey: "thump.surfaceProfile", default: ThumpSurfaceProfile.dynamic.rawValue) ?? ThumpSurfaceProfile.dynamic.rawValue
                        let currentProfile = ThumpSurfaceProfile.from(raw: rawProfile)

                        DropletControlRow(
                            title: String(dropletLocalized: "Surface profile"),
                            infoTip: currentProfile.localizedSummaryDescription
                        ) {
                            HStack(spacing: DroppySpacing.sm) {
                                ForEach(ThumpSurfaceProfile.allCases) { profile in
                                    DropletSettingsPickerTile(
                                        title: profile.localizedShortDisplayName,
                                        isSelected: currentProfile == profile,
                                        isDense: true
                                    ) {
                                        droplet.setSurfaceProfile(profile)
                                        redrawCounter += 1
                                    } thumbnail: {
                                        ZStack {
                                            AdaptiveColors.overlayAuto(currentProfile == profile ? 0.14 : 0.06)
                                            Image(systemName: profile.iconName)
                                                .font(.system(size: 16, weight: .semibold))
                                                .foregroundStyle(currentProfile == profile ? Color.accentColor : AdaptiveColors.primaryTextAuto)
                                        }
                                    }
                                    .help(profile.localizedDisplayName)
                                }
                            }
                        }

                        DropletSettingsDivider()

                        let sensitivityVal = droplet.host?.preferences.value(forKey: "thump.sensitivityMultiplier", default: 1.0) ?? 1.0
                        let sensitivityBinding = Binding<Double>(
                            get: {
                                let val = droplet.host?.preferences.value(forKey: "thump.sensitivityMultiplier", default: 1.0) ?? 1.0
                                return min(max(val * 100.0, 50.0), 150.0)
                            },
                            set: { newPercent in
                                let multiplier = newPercent / 100.0
                                droplet.host?.preferences.setValue(multiplier, forKey: "thump.sensitivityMultiplier")
                                redrawCounter += 1
                            }
                        )

                        DropletControlRow(
                            title: String(dropletLocalized: "Tap sensitivity"),
                            infoTip: String(dropletLocalized: "Adjusts the physical knock force required. Higher values make Thump respond to lighter taps, while lower values require firmer knocks.")
                        ) {
                            HStack(spacing: 10) {
                                Slider(
                                    value: sensitivityBinding,
                                    in: 50.0...150.0,
                                    step: 5.0
                                )
                                .labelsHidden()
                                .frame(minWidth: 100, maxWidth: 140)

                                DropletValuePill(text: "\(Int(round(sensitivityVal * 100)))%")
                            }
                        }
                    }
                }

                if hasCalibrated {
                    DropletSettingsSection(header: { DropletText("Calibration Wizard") }) {
                        DropletSettingsCard {
                            DropletSettingsPageLink(
                                String(dropletLocalized: "Recalibrate tap sensor"),
                                subtitle: String(dropletLocalized: "Calibrated for this Mac. Tap to recalibrate force and rhythm."),
                                page: "calibration"
                            ) {
                                ThumpWizardIcon()
                            }

                            DropletSettingsDivider()

                            DropletControlRow(
                                title: String(dropletLocalized: "Reset calibration"),
                                infoTip: String(dropletLocalized: "Restores standard sensor thresholds and dynamic profile.")
                            ) {
                                Button(String(dropletLocalized: "Reset"), role: .destructive) {
                                    Task { @MainActor in
                                        let confirmed = await DropletConfirmationDialog.confirm(
                                            title: String(dropletLocalized: "Reset Sensor Calibration?"),
                                            message: String(dropletLocalized: "This will remove your custom calibration and restore default thresholds."),
                                            confirmTitle: String(dropletLocalized: "Reset Calibration"),
                                            symbol: "arrow.counterclockwise",
                                            isDestructive: true
                                        )
                                        if confirmed {
                                            droplet.host?.preferences.setValue(false, forKey: "thump.hasCalibrated")
                                            droplet.host?.preferences.setValue(nil as Double?, forKey: "thump.accelThreshold")
                                            droplet.host?.preferences.setValue(nil as Double?, forKey: "thump.groupingWindow")
                                            droplet.host?.preferences.setValue(nil as Double?, forKey: "thump.cooldown")
                                            redrawCounter += 1
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            
            DropletSettingsSection(header: { DropletText("Actions") }) {
                DropletSettingsCard {
                    if let host = droplet.host {
                        if !available {
                            DropletText("Actions cannot trigger on this Mac because hardware motion sensors are unavailable.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, DroppySpacing.xs)
                        } else {
                            ActionConfigRow(host: host, taps: 2, title: String(dropletLocalized: "Double tap"), globalRedraw: $redrawCounter) {
                                droplet.refreshPublishedSnapshots()
                            }
                            ActionConfigRow(host: host, taps: 3, title: String(dropletLocalized: "Triple tap"), globalRedraw: $redrawCounter) {
                                droplet.refreshPublishedSnapshots()
                            }
                            ActionConfigRow(host: host, taps: 4, title: String(dropletLocalized: "Quad tap"), globalRedraw: $redrawCounter) {
                                droplet.refreshPublishedSnapshots()
                            }
                        }
                    }
                }
            }

            DropletSettingsSection(header: { DropletText("Diagnostics") }) {
                DropletSettingsCard {
                    DropletControlRow(
                        title: String(dropletLocalized: "Export diagnostic logs"),
                        infoTip: String(dropletLocalized: "Generates a compressed archive containing Thump sensor, impulse, and action logs.")
                    ) {
                        HStack(spacing: 8) {
                            Button(isExportingLogs ? String(dropletLocalized: "Exporting…") : String(dropletLocalized: "Export…")) {
                                exportLogs()
                            }
                            .disabled(isExportingLogs)

                            Button(String(dropletLocalized: "Reveal")) {
                                ThumpLogExporter.showLogsInFinder()
                            }
                        }
                    }
                }
            }
            
            DropletSettingsSection(header: { DropletText("Credits") }) {
                DropletSettingsCard {
                    DropletControlRow(
                        title: String(dropletLocalized: "Based on nocnoc by rayinclay"),
                        infoTip: String(dropletLocalized: "Thump references Apple Silicon SPU accelerometer hardware parameters from nocnoc.")
                    ) {
                        Button(String(dropletLocalized: "License")) {
                            ThumpLinks.openAcknowledgements()
                        }
                    }
                }
            }
        }
        .onAppear {
            redrawCounter += 1
            droplet.detector?.beginVisualization()
        }
        .onDisappear {
            droplet.detector?.endVisualization()
        }
        .sheet(isPresented: $showingWizard) {
            if let detector = droplet.detector {
                ThumpCalibrationWizard(detector: detector)
            }
        }
        .onChange(of: showingWizard) {
            redrawCounter += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            redrawCounter += 1
        }
    }

    private func exportLogs() {
        isExportingLogs = true
        Task { @MainActor in
            do {
                let tempZipURL = try await ThumpLogExporter.exportLogs()

                let panel = NSSavePanel()
                panel.title = String(dropletLocalized: "Export Thump Logs")
                panel.nameFieldStringValue = tempZipURL.lastPathComponent
                panel.allowedContentTypes = [.zip]
                panel.canCreateDirectories = true

                NSApp.activate(ignoringOtherApps: true)

                panel.begin { response in
                    guard response == .OK, let destinationURL = panel.url else {
                        try? FileManager.default.removeItem(at: tempZipURL)
                        self.isExportingLogs = false
                        return
                    }

                    let stagingURL = destinationURL
                        .deletingLastPathComponent()
                        .appendingPathComponent(".thump-export-\(UUID().uuidString.prefix(8)).tmp")

                    Task.detached(priority: .utility) {
                        let fileManager = FileManager.default
                        defer {
                            try? fileManager.removeItem(at: tempZipURL)
                            if fileManager.fileExists(atPath: stagingURL.path) {
                                try? fileManager.removeItem(at: stagingURL)
                            }
                            Task { @MainActor in
                                self.isExportingLogs = false
                            }
                        }

                        do {
                            try fileManager.copyItem(at: tempZipURL, to: stagingURL)
                            if fileManager.fileExists(atPath: destinationURL.path) {
                                _ = try fileManager.replaceItemAt(destinationURL, withItemAt: stagingURL)
                            } else {
                                try fileManager.moveItem(at: stagingURL, to: destinationURL)
                            }
                        } catch {
                            ThumpLogger.error("Failed to export logs: \(error.localizedDescription)")
                        }
                    }
                }
            } catch {
                isExportingLogs = false
                ThumpLogger.error("Failed to export logs: \(error.localizedDescription)")
            }
        }
    }
}

struct ActionConfigRow: View {
    let host: DropletHost
    let taps: Int
    let title: String
    @Binding var globalRedraw: Int
    var onChanged: () -> Void = {}
    
    @ViewBuilder
    var body: some View {
        let _ = globalRedraw
        DropletControlRow(title: title) {
            DropletLiquidMenuPicker(
                title,
                selection: Binding(
                    get: {
                        let raw = host.preferences.value(forKey: "thump.actionType.\(taps)", default: ThumpActionType.none.rawValue)
                        return ThumpActionType(rawValue: raw)?.rawValue ?? ThumpActionType.none.rawValue
                    },
                    set: { new in
                        if new != ThumpActionType.none.rawValue {
                            for other in 2...4 {
                                if other != taps {
                                    if host.preferences.value(forKey: "thump.actionType.\(other)", default: ThumpActionType.none.rawValue) == new {
                                        host.preferences.setValue(ThumpActionType.none.rawValue, forKey: "thump.actionType.\(other)")
                                    }
                                }
                            }
                        }
                        host.preferences.setValue(new, forKey: "thump.actionType.\(taps)")
                        globalRedraw += 1
                        onChanged()
                        requestPermission(for: new)
                    }
                ),
                options: ThumpActionType.allCases.map { type in
                    SettingsPickerOption(id: type.rawValue, title: type.localizedTitle, icon: type.iconName)
                }
            )
        }
        
        let rawActionType = host.preferences.value(forKey: "thump.actionType.\(taps)", default: ThumpActionType.none.rawValue)
        let actionType = ThumpActionType(rawValue: rawActionType)?.rawValue ?? ThumpActionType.none.rawValue
        if actionType == ThumpActionType.appleScript.rawValue || actionType == ThumpActionType.shellCommand.rawValue {
            DropletControlRow(title: String(dropletLocalized: "Command / script")) {
                TextField("", text: Binding(
                    get: { host.preferences.value(forKey: "thump.actionPayload.\(taps)", default: "") },
                    set: { host.preferences.setValue($0, forKey: "thump.actionPayload.\(taps)") }
                ), prompt: Text(String(dropletLocalized: "Enter script...")), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...5)
            }
        } else if actionType == ThumpActionType.runShortcut.rawValue {
            DropletControlRow(title: String(dropletLocalized: "Shortcut name")) {
                TextField("", text: Binding(
                    get: { host.preferences.value(forKey: "thump.actionPayload.\(taps)", default: "") },
                    set: { host.preferences.setValue($0, forKey: "thump.actionPayload.\(taps)") }
                ), prompt: Text(String(dropletLocalized: "Enter name...")))
                    .textFieldStyle(.roundedBorder)
            }
        } else if actionType == ThumpActionType.launchApp.rawValue {
            DropletControlRow(title: String(dropletLocalized: "App name")) {
                TextField("", text: Binding(
                    get: { host.preferences.value(forKey: "thump.actionPayload.\(taps)", default: "") },
                    set: { host.preferences.setValue($0, forKey: "thump.actionPayload.\(taps)") }
                ), prompt: Text(String(dropletLocalized: "e.g. Spotify")))
                    .textFieldStyle(.roundedBorder)
            }
        }
    }
    
    private func requestPermission(for action: String) {
        Task {
            var perm: DropletPermission?
            if action == ThumpActionType.screenshot.rawValue {
                perm = .screenCapture
            } else if [ThumpActionType.playPause.rawValue, ThumpActionType.muteUnmute.rawValue, ThumpActionType.lockScreen.rawValue, ThumpActionType.brightnessUp.rawValue, ThumpActionType.brightnessDown.rawValue, ThumpActionType.volumeUp.rawValue, ThumpActionType.volumeDown.rawValue].contains(action) {
                perm = .accessibility
            } else if [ThumpActionType.appleScript.rawValue, ThumpActionType.shellCommand.rawValue, ThumpActionType.runShortcut.rawValue, ThumpActionType.launchApp.rawValue, ThumpActionType.toggleMenuBar.rawValue].contains(action) {
                perm = .appleEvents
            }
            if let perm = perm {
                let status = host.permissions.status(for: perm)
                if status == .notDetermined {
                    _ = await host.permissions.request(perm)
                }
            }
        }
    }
}

struct ThumpWizardIcon: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color.blue.opacity(0.7), Color.blue.opacity(0.95)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
            Image(systemName: "slider.horizontal.3")
                .foregroundStyle(.white)
                .font(.system(size: 14, weight: .semibold))
                .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
        }
        .frame(width: 28, height: 28)
    }
}

private struct LiveSensorView: View {
    @ObservedObject var detector: ThumpDetector
    
    var body: some View {
        ThumpWaveformView(values: detector.waveformHistory, threshold: detector.currentEffectiveThreshold)
            .frame(height: 50)
    }
}
