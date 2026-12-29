import Foundation
import simd
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Detects physical tap impulses on the MacBook chassis using real-time
/// acceleration derivative analysis (jerk filtering) and adaptive noise profiling.
public final class ThumpKnockDetector {
    /// Callback delivering normalized transient energy levels (0.0 to 1.2) for HUD and settings visualizers.
    public var onWaveformSample: ((Double) -> Void)?

    /// Optional test override for simulating typing active/inactive state.
    public var isTypingOverride: Bool? = nil

    // MARK: - State Tracking

    private var baselineGravity = SIMD3<Double>(0, 0, 0)
    private var referenceGravity = SIMD3<Double>(0, 0, 0)
    private var referenceGravityTimestamp: TimeInterval = 0.0
    private var previousAcceleration = SIMD3<Double>(0, 0, 0)
    public private(set) var isInitialized = false

    /// Running estimate of ambient chassis vibrations (fans, typing, desk movement).
    public private(set) var ambientNoiseEnvelope: Double = 0.01

    /// Detected tap timestamps in the current rhythmic sequence.
    private var recordedTapTimestamps: [TimeInterval] = []
    private var lastRegisteredTapTime: TimeInterval = -100.0
    private var previousSampleTime: TimeInterval = 0.0

    public var activeTapCount: Int { recordedTapTimestamps.count }

    /// Lockout timestamp to suppress false positives during macroscopic laptop movement.
    private var macroscopicMotionLockoutUntil: TimeInterval = 0.0
    private var lastLoggedPeakTime: TimeInterval = 0.0

    /// Tracks duration of elevated transient energy to distinguish short impulses from sustained movement.
    private var consecutiveElevatedSamples: Int = 0

    /// Rolling window of recent jerk samples to estimate body tremor / micro-sway on lap.
    private static let swayWindowSize = 80
    private var rollingJerkSway: [Double] = Array(repeating: 0.0, count: 80)
    private var swayWriteIndex: Int = 0
    private var swaySampleCount: Int = 0
    private var swaySum: Double = 0.0
    public private(set) var detectedSurfaceState: String = "DESK"
    private var lastSurfaceLogTime: TimeInterval = 0.0

    // Throttled typing check cache (CoreGraphics HID query at 60Hz instead of 1000Hz)
    private var lastTypingCheckTime: TimeInterval = -1.0
    private var cachedIsTypingActive: Bool = false

    // MARK: - Lifecycle

    public init() {}

    /// Resets all internal filters and tap history.
    public func reset() {
        baselineGravity = SIMD3<Double>(0, 0, 0)
        referenceGravity = SIMD3<Double>(0, 0, 0)
        referenceGravityTimestamp = 0.0
        previousAcceleration = SIMD3<Double>(0, 0, 0)
        isInitialized = false
        ambientNoiseEnvelope = 0.01
        recordedTapTimestamps.removeAll()
        lastRegisteredTapTime = -100.0
        previousSampleTime = 0.0
        macroscopicMotionLockoutUntil = 0.0
        lastLoggedPeakTime = 0.0
        consecutiveElevatedSamples = 0
        for i in 0..<Self.swayWindowSize { rollingJerkSway[i] = 0.0 }
        swayWriteIndex = 0
        swaySampleCount = 0
        swaySum = 0.0
        detectedSurfaceState = "DESK"
        lastSurfaceLogTime = 0.0
        lastTypingCheckTime = -1.0
        cachedIsTypingActive = false
        isTypingOverride = nil
    }

    // MARK: - Real-Time Processing

    /// Evaluates an incoming accelerometer sample and returns the tap count (2, 3, or 4)
    /// once a tap sequence completes after silence.
    public func process(
        sample: SIMD3<Double>,
        threshold: Double,
        groupingWindow: Double,
        cooldown: Double,
        now: TimeInterval,
        surfaceProfile: ThumpSurfaceProfile = .dynamic
    ) -> Int? {
        guard sample.x.isFinite && sample.y.isFinite && sample.z.isFinite else {
            ThumpLogger.warn("ThumpKnockDetector received non-finite sample (\(sample.x), \(sample.y), \(sample.z)). Discarding.")
            return nil
        }

        // Monotonic time skew handling (e.g. system sleep/wake or backward clock adjust)
        if now < lastRegisteredTapTime {
            lastRegisteredTapTime = now - 100.0
        }
        if now < referenceGravityTimestamp {
            referenceGravityTimestamp = now
        }
        if now < lastTypingCheckTime {
            lastTypingCheckTime = -1.0
        }
        if macroscopicMotionLockoutUntil > now + 5.0 {
            macroscopicMotionLockoutUntil = 0.0
        }

        if !isInitialized {
            baselineGravity = sample
            referenceGravity = sample
            referenceGravityTimestamp = now
            previousAcceleration = sample
            previousSampleTime = now
            isInitialized = true
            ThumpLogger.log(String(format: "ThumpKnockDetector initialized with baseline G=%.3f", simd_length(sample)))
            return nil
        }

        // 1. Estimate gravity baseline via low-pass tracking
        baselineGravity += (sample - baselineGravity) * 0.06
        let dynamicHighPass = sample - baselineGravity

        // 2. Compute instantaneous jerk (rate of acceleration change)
        let delta = sample - previousAcceleration
        previousAcceleration = sample

        let jerkMagnitude = simd_length(delta)
        let dynamicMagnitude = simd_length(dynamicHighPass)

        // Rolling sway / tremor variance tracking (O(1) ring buffer of 80 samples ~0.8s)
        if swaySampleCount < Self.swayWindowSize {
            swaySum += jerkMagnitude
            rollingJerkSway[swayWriteIndex] = jerkMagnitude
            swaySampleCount += 1
        } else {
            swaySum -= rollingJerkSway[swayWriteIndex]
            rollingJerkSway[swayWriteIndex] = jerkMagnitude
            swaySum += jerkMagnitude
        }
        swayWriteIndex = (swayWriteIndex + 1) % Self.swayWindowSize
        let avgSway = swaySum / Double(max(swaySampleCount, 1))

        // Chassis pitch incline (degrees): negative values indicate backward tilt toward user
        let pitchRadians = atan2(-baselineGravity.y, sqrt(baselineGravity.x * baselineGravity.x + baselineGravity.z * baselineGravity.z))
        let pitchDegrees = pitchRadians * 180.0 / .pi

        // Evaluate whether active conditions match a lap (soft / cushioned / tilted)
        let isLapCondition: Bool
        switch surfaceProfile {
        case .lap:
            isLapCondition = true
        case .desk:
            isLapCondition = false
        case .dynamic:
            // Dynamic auto-adaptation based on real empirical MacBook measurements:
            // On Desk: pitch is -0.9° to +1.2°.
            // On Lap: pitch is -3.5° to -8.2° (backward incline) and micro-sway is elevated.
            isLapCondition = (pitchDegrees <= -3.5) || (avgSway > 0.0028)
        }

        let newSurfaceLabel = isLapCondition ? "LAP" : "DESK"
        if newSurfaceLabel != detectedSurfaceState && (now - lastSurfaceLogTime > 2.0) {
            detectedSurfaceState = newSurfaceLabel
            lastSurfaceLogTime = now
            ThumpLogger.log(String(format: "[SURFACE] Condition adapted to: %@ (pitch=%.1f deg, sway=%.5f, profile=%@)",
                                  newSurfaceLabel, pitchDegrees, avgSway, surfaceProfile.rawValue))
        }

        // 3. Transient tap energy metric
        // Gated at 0.012 to capture both left and right palm-rest taps equally.
        let transientEnergy = jerkMagnitude >= 0.012 
            ? max(jerkMagnitude * 1.05, min(dynamicMagnitude, 0.065))
            : (jerkMagnitude * 0.4)

        // Emit visualization sample (scaled for UI responsiveness)
        onWaveformSample?(min(max(transientEnergy * 18.0, 0.0), 1.2))

        // Angular rotation velocity of baseline gravity vector (detects lifting, carrying, tilting the laptop).
        // Evaluated over a 160ms window to distinguish macroscopic tilting from sample micro-jitter and tap vibrations.
        var isTiltingFast = false
        if referenceGravityTimestamp <= 0.0 {
            referenceGravity = baselineGravity
            referenceGravityTimestamp = now
        } else {
            let elapsed = now - referenceGravityTimestamp
            if elapsed >= 0.16 {
                let currentGravityLength = simd_length(baselineGravity)
                let refGravityLength = simd_length(referenceGravity)
                if currentGravityLength > 0.5 && refGravityLength > 0.5 {
                    let currentDir = baselineGravity / currentGravityLength
                    let refDir = referenceGravity / refGravityLength
                    let dotProd = min(max(simd_dot(currentDir, refDir), -1.0), 1.0)
                    let angleRad = acos(dotProd)
                    let angleDeg = angleRad * 180.0 / .pi
                    let angularSpeedDegPerSec = angleDeg / elapsed
                    // Macroscopic rotation (e.g. lifting laptop, adjusting screen) rotates chassis > 22 deg/sec sustained
                    if angleDeg > 4.0 && angularSpeedDegPerSec > 22.0 {
                        isTiltingFast = true
                        macroscopicMotionLockoutUntil = max(macroscopicMotionLockoutUntil, now + 0.25)
                        if !recordedTapTimestamps.isEmpty {
                            recordedTapTimestamps.removeAll()
                        }
                    }
                }
                referenceGravity = baselineGravity
                referenceGravityTimestamp = now
            }
        }

        // Track continuous duration of elevated energy (taps are short impulses 10-25ms; handling/sliding is continuous > 45ms)
        if transientEnergy >= 0.012 {
            consecutiveElevatedSamples += 1
        } else {
            consecutiveElevatedSamples = 0
        }
        // At 800Hz, 36 samples ~ 45ms. Real chassis knocks ring down in < 30ms (<= 25 samples).
        let isSustainedMotion = consecutiveElevatedSamples >= 36
        if isSustainedMotion {
            macroscopicMotionLockoutUntil = max(macroscopicMotionLockoutUntil, now + 0.25)
            if consecutiveElevatedSamples >= 50 && !recordedTapTimestamps.isEmpty {
                recordedTapTimestamps.removeAll()
            }
        }

        // 4. Sequence state tracking
        let isSequenceActive = !recordedTapTimestamps.isEmpty && (now - (recordedTapTimestamps.last ?? 0) <= max(0.70, groupingWindow))

        // 5. Active typing suppression
        // Keypresses, spacebar strikes, and palm shifts during typing generate mechanical chassis vibrations.
        var isTypingActive = false
        if let override = isTypingOverride {
            isTypingActive = override
            if override {
                macroscopicMotionLockoutUntil = max(macroscopicMotionLockoutUntil, now + 0.15)
                if !recordedTapTimestamps.isEmpty {
                    recordedTapTimestamps.removeAll()
                }
            }
        } else {
            #if os(macOS)
            if lastTypingCheckTime < 0 || (now - lastTypingCheckTime >= 0.016) {
                lastTypingCheckTime = now
                let sKey1 = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
                let sKey2 = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
                let sFlags = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .flagsChanged)
                var minKeyTime = Double.infinity
                if sKey1 >= 0.0, sKey1 < minKeyTime { minKeyTime = sKey1 }
                if sKey2 >= 0.0, sKey2 < minKeyTime { minKeyTime = sKey2 }
                if sFlags >= 0.0, sFlags < minKeyTime { minKeyTime = sFlags }
                cachedIsTypingActive = (minKeyTime < 0.38)
            }
            if cachedIsTypingActive {
                isTypingActive = true
                macroscopicMotionLockoutUntil = max(macroscopicMotionLockoutUntil, now + 0.15)
                // Immediately purge any in-progress tap sequence so typing cannot form or trigger an action
                if !recordedTapTimestamps.isEmpty {
                    recordedTapTimestamps.removeAll()
                }
            }
            #endif
        }

        // 6. Macroscopic handling detection (e.g. lifting, adjusting display lid, carrying laptop)
        let dynamicHighPassMagnitude = simd_length(dynamicHighPass)
        let totalGOffset = abs(simd_length(sample) - 1.0)
        let isRingDown = (now - lastRegisteredTapTime < 0.20)
        if !isRingDown {
            // Firm taps can briefly spike high-pass to 0.09-0.12G for 1-2 samples.
            // Macroscopic handling produces sustained high acceleration (>0.18G) or sustained G departure (>0.15G with elevated samples).
            let isGrossMotion = (dynamicHighPassMagnitude > 0.18) || (totalGOffset > 0.15 && consecutiveElevatedSamples > 8)
            if isGrossMotion {
                macroscopicMotionLockoutUntil = max(macroscopicMotionLockoutUntil, now + 0.25)
                if !recordedTapTimestamps.isEmpty {
                    recordedTapTimestamps.removeAll()
                }
            }
        }

        // 7. Update ambient environmental noise floor (only during quiet baseline)
        if !isSequenceActive && transientEnergy < threshold * 0.75 {
            ambientNoiseEnvelope = (ambientNoiseEnvelope * 0.98) + (transientEnergy * 0.02)
        }

        // Surface-adapted baseline threshold:
        // Clamped so high stale calibration values don't create an unreachable threshold.
        let baseEffectiveThreshold: Double
        if isLapCondition {
            baseEffectiveThreshold = max(0.015, min(threshold * 0.78, 0.019))
        } else {
            baseEffectiveThreshold = max(0.020, min(threshold, 0.025))
        }
        let adaptiveThreshold = max(baseEffectiveThreshold, (ambientNoiseEnvelope * 1.8) + 0.003)

        // 8. Impulse verification (continuation taps in an active sequence use a refined gate)
        let currentCooldown = isSequenceActive ? max(0.045, min(cooldown, 0.060)) : (isLapCondition ? max(0.048, min(cooldown, 0.060)) : cooldown)
        let isRefractoryCleared = now - lastRegisteredTapTime >= currentCooldown
        let isMotionCleared = (now >= macroscopicMotionLockoutUntil) && !isTypingActive && !isSustainedMotion && !isTiltingFast

        let requiredThreshold = isSequenceActive ? max(isLapCondition ? 0.015 : 0.018, baseEffectiveThreshold * 0.80) : adaptiveThreshold
        let requiredJerk = isSequenceActive ? (isLapCondition ? 0.0100 : 0.0105) : (isLapCondition ? 0.0110 : 0.0118)

        let exceedsThreshold = transientEnergy > requiredThreshold
        let isTransientSpike = jerkMagnitude > requiredJerk

        // Diagnostic logging whenever a noticeable impulse/vibration occurs
        if (transientEnergy >= 0.012 || jerkMagnitude >= 0.011), (now - lastLoggedPeakTime > 0.040) {
            lastLoggedPeakTime = now
            let passed = exceedsThreshold && isRefractoryCleared && isMotionCleared && isTransientSpike
            var reasons: [String] = []
            if !exceedsThreshold { reasons.append(String(format: "energy %.4f <= req %.4f", transientEnergy, requiredThreshold)) }
            if !isTransientSpike { reasons.append(String(format: "jerk %.4f <= req %.4f", jerkMagnitude, requiredJerk)) }
            if !isRefractoryCleared { reasons.append(String(format: "cooldown (%.0fms < %.0fms)", (now - lastRegisteredTapTime) * 1000, currentCooldown * 1000)) }
            if now < macroscopicMotionLockoutUntil { reasons.append("motion locked") }
            if isSustainedMotion { reasons.append(String(format: "sustained (%d frames)", consecutiveElevatedSamples)) }
            if isTiltingFast { reasons.append("tilt rate high") }
            if isTypingActive { reasons.append("typing active") }

            let resultStr = passed ? "ACCEPTED" : "REJECTED [\(reasons.joined(separator: ", "))]"
            ThumpLogger.log(String(format: "[IMPULSE] [%@] Peak: energy=%.4f (req=%.4f), jerk=%.4f (req=%.4f), G=%.2f -> %@",
                  detectedSurfaceState, transientEnergy, requiredThreshold, jerkMagnitude, requiredJerk, simd_length(sample), resultStr))
        }

        if exceedsThreshold && isRefractoryCleared && isMotionCleared && isTransientSpike {
            recordedTapTimestamps.append(now)
            lastRegisteredTapTime = now
            let delta = recordedTapTimestamps.count > 1 ? String(format: " (+%.0fms)", (now - (recordedTapTimestamps.dropLast().last ?? now)) * 1000) : ""
            ThumpLogger.log(String(format: "[TAP] [%@] Tap #%d registered%@. Total in active sequence: %d",
                  detectedSurfaceState, recordedTapTimestamps.count, delta, recordedTapTimestamps.count))
        }

        // 7. Check if sequence is complete
        var completedSequence: Int? = nil
        if let latestTap = recordedTapTimestamps.last {
            let silence = now - latestTap
            let count = recordedTapTimestamps.count

            // If 4 taps (the maximum supported action) are reached, emit quickly after 0.22s silence.
            // For 2 or 3 taps, wait for the user-configured grouping window of silence.
            let timeout: Double
            if count >= 4 {
                timeout = 0.22
            } else {
                timeout = max(0.35, groupingWindow)
            }

            if silence >= timeout {
                recordedTapTimestamps.removeAll()
                if count >= 2 {
                    completedSequence = min(count, 4)
                    ThumpLogger.log(String(format: "[SEQUENCE] Tap sequence completed with %d tap(s) (silence=%.2fs >= timeout=%.2fs). Forwarding to action runner.",
                          count, silence, timeout))
                } else {
                    ThumpLogger.log(String(format: "[SEQUENCE] Tap sequence ended with only %d tap (silence=%.2fs >= timeout=%.2fs). Discarded: Thump requires at least 2 taps (Double tap) to trigger an action.",
                          count, silence, timeout))
                }
            }
        }

        // Purge expired tap timestamps if grouping cadence was interrupted
        recordedTapTimestamps.removeAll { now - $0 > max(3.0, groupingWindow * 3.0) }

        return completedSequence
    }
}
