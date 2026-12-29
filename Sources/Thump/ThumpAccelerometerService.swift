import Foundation
import IOKit
import IOKit.hid

// =============================================================================
// ACKNOWLEDGEMENT:
// Low-level Apple Silicon SPU HID usage page IDs and raw IMU packet offsets
// used below were referenced from `nocnoc` (commit: 00b283c2dbab1c975eca07cccbc4d147686db3b2):
// https://github.com/shaircast/nocnoc
// =============================================================================

/// Encapsulates a raw 3-axis accelerometer sample read from the hardware.
public struct ThumpSample: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let z: Double
    public let timestamp: TimeInterval

    public init(x: Double, y: Double, z: Double, timestamp: TimeInterval) {
        self.x = x
        self.y = y
        self.z = z
        self.timestamp = timestamp
    }
}

/// Protocol defining the interface for accelerometer data providers.
public protocol ThumpAccelerometerProviding: AnyObject {
    var onSample: ((ThumpSample) -> Void)? { get set }
    func available() -> Bool
    func start() -> Bool
    func stop()
}

/// Service managing communication with Apple Silicon SPU accelerometer hardware via IOKit HID APIs.
public final class ThumpAccelerometerService: ThumpAccelerometerProviding {
    // SPU HID hardware parameters
    private static let spuUsagePage = 0xFF00
    private static let spuAccelerometerUsage = 3
    private static let packetByteLength = 22
    private static let payloadStartOffset = 6
    private static let bufferCapacity = 4096
    private static let rawScaleFactor = 65536.0

    private final class CallbackBox {
        let lock = NSLock()
        weak var service: ThumpAccelerometerService?

        init(service: ThumpAccelerometerService) {
            self.service = service
        }

        func clear() {
            lock.lock()
            service = nil
            lock.unlock()
        }

        func currentService() -> ThumpAccelerometerService? {
            lock.lock()
            defer { lock.unlock() }
            return service
        }
    }

    /// Cached once per process; internal Apple Silicon SPU hardware does not hot-plug.
    public static let isHardwareAvailable: Bool = !discoverStaticAccelerometerServices().isEmpty

    /// Callback invoked whenever a new sample is received from the sensor queue.
    public var onSample: ((ThumpSample) -> Void)? {
        get { stateLock.lock(); defer { stateLock.unlock() }; return _onSample }
        set { stateLock.lock(); _onSample = newValue; stateLock.unlock() }
    }

    private let processingQueue = DispatchQueue(label: "com.droppy.thump.accelerometer", qos: .userInteractive)
    private let stateLock = NSLock()
    private var _onSample: ((ThumpSample) -> Void)?
    private var activeDeviceReferences: [IOHIDDevice] = []
    private var activeCallbackBoxes: [CallbackBox] = []
    private var isActive = false
    private var sampleCount: Int = 0

    public init() {}

    deinit {
        stop()
    }

    /// Verifies if a compatible Apple SPU accelerometer device is present on this Mac.
    public func available() -> Bool {
        Self.isHardwareAvailable
    }

    /// Activates sensor reporting and registers input report callbacks.
    public func start() -> Bool {
        stateLock.lock()
        guard !isActive else {
            stateLock.unlock()
            return true
        }
        stateLock.unlock()

        requestDriverState()
        let matchingServices = Self.discoverStaticAccelerometerServices()
        ThumpLogger.log("[HARDWARE] Discovery: found \(matchingServices.count) AppleSPUHIDDevice matching service(s)")
        guard !matchingServices.isEmpty else {
            ThumpLogger.log("[ERROR] No compatible AppleSPU accelerometer found on this Mac.")
            return false
        }

        var openedDevices: [IOHIDDevice] = []
        var callbackBoxes: [CallbackBox] = []

        for service in matchingServices {
            guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service) else {
                IOObjectRelease(service)
                continue
            }

            let openResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
            guard openResult == kIOReturnSuccess else {
                ThumpLogger.log("[ERROR] Failed to open IOHIDDevice (code \(openResult))")
                IOObjectRelease(service)
                continue
            }

            let reportBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.bufferCapacity)
            let box = CallbackBox(service: self)
            let retainedBox = Unmanaged.passRetained(box)

            IOHIDDeviceSetDispatchQueue(device, processingQueue)
            IOHIDDeviceRegisterInputReportWithTimeStampCallback(
                device,
                reportBuffer,
                Self.bufferCapacity,
                { context, _, _, _, _, report, reportLength, _ in
                    guard let context else { return }
                    let box = Unmanaged<CallbackBox>.fromOpaque(context).takeUnretainedValue()
                    box.currentService()?.processIncomingReport(report, length: reportLength)
                },
                retainedBox.toOpaque()
            )

            IOHIDDeviceSetCancelHandler(device) {
                box.clear()
                IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
                reportBuffer.deallocate()
                retainedBox.release()
            }

            IOHIDDeviceActivate(device)
            openedDevices.append(device)
            callbackBoxes.append(box)
            IOObjectRelease(service)
        }

        guard !openedDevices.isEmpty else {
            ThumpLogger.log("[ERROR] Failed to activate any accelerometer devices.")
            return false
        }
        stateLock.lock()
        activeDeviceReferences = openedDevices
        activeCallbackBoxes = callbackBoxes
        isActive = true
        sampleCount = 0
        stateLock.unlock()
        ThumpLogger.log("[HARDWARE] Accelerometer activated with \(openedDevices.count) device reference(s).")
        return true
    }

    /// Deactivates sensor reporting and releases device handles.
    public func stop() {
        stateLock.lock()
        guard isActive else {
            stateLock.unlock()
            return
        }
        let devices = activeDeviceReferences
        let boxes = activeCallbackBoxes
        let totalSamples = sampleCount
        activeDeviceReferences.removeAll()
        activeCallbackBoxes.removeAll()
        isActive = false
        sampleCount = 0
        stateLock.unlock()

        ThumpLogger.log("[HARDWARE] Stopping accelerometer (\(totalSamples) total samples read).")
        for box in boxes {
            box.clear()
        }
        for device in devices {
            IOHIDDeviceCancel(device)
        }
    }

    // MARK: - Private Helpers

    private func processIncomingReport(_ report: UnsafeMutablePointer<UInt8>, length: CFIndex) {
        guard length == Self.packetByteLength else { return }

        stateLock.lock()
        guard isActive else {
            stateLock.unlock()
            return
        }
        sampleCount += 1
        let currentCount = sampleCount
        let callback = _onSample
        stateLock.unlock()

        let rawX = readLittleEndianInt32(from: report, at: Self.payloadStartOffset)
        let rawY = readLittleEndianInt32(from: report, at: Self.payloadStartOffset + 4)
        let rawZ = readLittleEndianInt32(from: report, at: Self.payloadStartOffset + 8)

        let sample = ThumpSample(
            x: Double(rawX) / Self.rawScaleFactor,
            y: Double(rawY) / Self.rawScaleFactor,
            z: Double(rawZ) / Self.rawScaleFactor,
            timestamp: ProcessInfo.processInfo.systemUptime
        )
        if currentCount == 1 || currentCount % 2400 == 0 {
            let g = sqrt(sample.x * sample.x + sample.y * sample.y + sample.z * sample.z)
            ThumpLogger.log(String(format: "[SENSOR] Streaming: sample #%d, G=%.3f (x=%.3f, y=%.3f, z=%.3f)", currentCount, g, sample.x, sample.y, sample.z))
        }
        callback?(sample)
    }

    private func requestDriverState() {
        var iterator: io_iterator_t = 0
        let matchingDictionary = IOServiceMatching("AppleSPUHIDDriver")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matchingDictionary, &iterator) == KERN_SUCCESS else {
            return
        }

        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            IORegistryEntrySetCFProperty(service, "SensorPropertyReportingState" as CFString, 1 as CFNumber)
            IORegistryEntrySetCFProperty(service, "SensorPropertyPowerState" as CFString, 1 as CFNumber)
            IORegistryEntrySetCFProperty(service, "ReportInterval" as CFString, 1000 as CFNumber)
            IOObjectRelease(service)
        }
    }

    private static func discoverStaticAccelerometerServices() -> [io_service_t] {
        var iterator: io_iterator_t = 0
        let matchingDictionary = IOServiceMatching("AppleSPUHIDDevice")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matchingDictionary, &iterator) == KERN_SUCCESS else {
            return []
        }

        defer { IOObjectRelease(iterator) }

        var foundServices: [io_service_t] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            let usagePage = readPropertyInt(service, key: "PrimaryUsagePage")
            let usage = readPropertyInt(service, key: "PrimaryUsage")

            if usagePage == spuUsagePage, usage == spuAccelerometerUsage {
                foundServices.append(service)
            } else {
                IOObjectRelease(service)
            }
        }
        return foundServices
    }

    private static func readPropertyInt(_ service: io_service_t, key: String) -> Int? {
        guard let rawProp = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() else {
            return nil
        }
        return (rawProp as? NSNumber)?.intValue
    }

    private func readLittleEndianInt32(from buffer: UnsafeMutablePointer<UInt8>, at offset: Int) -> Int32 {
        var value: UInt32 = 0
        withUnsafeMutableBytes(of: &value) { bytes in
            bytes.copyBytes(from: UnsafeRawBufferPointer(start: buffer + offset, count: 4))
        }
        return Int32(bitPattern: UInt32(littleEndian: value))
    }
}
