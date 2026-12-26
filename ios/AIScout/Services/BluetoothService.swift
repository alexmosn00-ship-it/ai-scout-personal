import Combine
import CoreBluetooth
import Foundation

/// Connection lifecycle of the CY03 glasses.
enum GlassesConnectionState: String, Equatable, CaseIterable {
    /// Service created; Bluetooth untouched so far.
    case idle
    /// Bluetooth powered on, not scanning.
    case ready
    case scanning
    case connecting
    case connected
    /// Link lost after being connected (auto-reconnect is pending).
    case disconnected
    case poweredOff
    case unsupported
    case unauthorized
}

/// Device facts mirrored from the glasses over BLE.
struct GlassesDeviceInfo: Equatable {
    var name: String? = nil
    var batteryPercent: Int? = nil
    var isCharging = false
    var firmwareVersion: String? = nil
    /// Model family code from the 0x64 reply, e.g. "TK8" (selects the
    /// Wi-Fi media profile, see `EyeVueMediaProfile`).
    var project: String? = nil
    /// Photos/videos stored on the glasses.
    var mediaCount: Int? = nil

    static let empty = GlassesDeviceInfo()
}

/// Result of asking the glasses to start their Wi-Fi hotspot.
enum GlassesHotspotStart: Equatable {
    case ssid(String)
    /// Refused: battery too low (≤ ~19 %) or the camera is busy.
    case refused
    case noAnswer
    case notConnected
}

/// CoreBluetooth (BLE GATT) link to the CY03 glasses, speaking the
/// reverse-engineered EyeVue protocol (`EyeVueProtocol`).
///
/// - Scans for the vendor service `AA12` (or a known EyeVue-family name),
///   connects, subscribes to `AA14` (control) and `AA15` (photo stream).
/// - On connect: sets the clock, reads model/project, battery, firmware and
///   media count; polls the battery every minute.
/// - Remembers the glasses and reconnects automatically after a drop
///   (iOS keeps a pending `connect` alive indefinitely, also in background
///   with the `bluetooth-central` mode).
///
/// Threading: the central uses the main queue, and every async API is
/// `@MainActor`, so continuations are only touched on the main thread.
///
/// Unverified on real hardware — see docs/TEST-PLAN.md HW-01…HW-04.
final class BluetoothService: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    /// Overall connection state for the UI.
    @Published private(set) var state: GlassesConnectionState = .idle
    /// Battery/device facts; empty until the glasses answer.
    @Published private(set) var deviceInfo = GlassesDeviceInfo.empty

    /// Advertised names of EyeVue-family glasses (used when the vendor
    /// service UUID is not in the advertisement).
    static let knownNamePrefixes = ["CY0", "EYEVUE", "HEYCYAN", "AG19", "M89", "E09"]

    private static let lastPeripheralKey = "glasses.lastPeripheralID"
    private static let photoTimeout: TimeInterval = 8
    private static let hotspotTimeout: TimeInterval = 15

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var decoder = EyeVueFrameDecoder()
    private var photoAssembler = EyeVuePhotoAssembler()
    private var wantsScan = false
    private var userDisconnected = false
    private var batteryTimer: Timer?

    private var photoContinuation: CheckedContinuation<Data?, Never>?
    private var photoToken = UUID()
    private var hotspotContinuation: CheckedContinuation<GlassesHotspotStart, Never>?
    private var hotspotToken = UUID()

    /// True when commands can be sent.
    var isLinkReady: Bool { state == .connected && writeCharacteristic != nil }

    // MARK: - Public control

    /// Connects to the remembered glasses, or scans for new ones. Creating
    /// the central triggers the system Bluetooth permission prompt.
    func startScan() {
        userDisconnected = false
        wantsScan = true
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
            return // continues in centralManagerDidUpdateState
        }
        beginConnecting()
    }

    /// Stops an in-progress scan.
    func stopScan() {
        wantsScan = false
        central?.stopScan()
        if state == .scanning { state = .ready }
    }

    /// Drops the link and forgets nothing (the next `startScan` reconnects).
    func disconnect() {
        userDisconnected = true
        wantsScan = false
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        switch state {
        case .connected, .connecting:
            state = .disconnected
        case .scanning:
            state = .ready
        default:
            break
        }
        deviceInfo = .empty
        stopBatteryPolling()
        failPendingRequests()
    }

    /// Requests the low-res AI photo streamed over BLE (~320×180).
    @MainActor
    func requestStreamedPhoto() async -> Data? {
        guard isLinkReady, photoContinuation == nil else { return nil }
        return await withCheckedContinuation { continuation in
            photoContinuation = continuation
            let token = UUID()
            photoToken = token
            photoAssembler.reset()
            send(EyeVueProtocol.takeStreamedPhoto())
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.photoTimeout) { [weak self] in
                guard let self, self.photoToken == token else { return }
                GlassesLog.shared.add("AA15 photo: no end frame, finishing what arrived")
                switch self.photoAssembler.finish() {
                case let .complete(data): self.resumePhoto(data)
                case let .incomplete(data): self.resumePhoto(data)
                }
            }
        }
    }

    /// Full-resolution shutter: the photo is saved on the glasses and comes
    /// in with the next Wi-Fi sync.
    func takeSavedPhoto() {
        guard isLinkReady else { return }
        send(EyeVueProtocol.takeSavedPhoto())
    }

    /// Asks the glasses to start their hotspot (live video or media sync)
    /// and waits for its SSID.
    @MainActor
    func startHotspot(live: Bool) async -> GlassesHotspotStart {
        guard isLinkReady else { return .notConnected }
        guard hotspotContinuation == nil else { return .noAnswer }
        return await withCheckedContinuation { continuation in
            hotspotContinuation = continuation
            let token = UUID()
            hotspotToken = token
            send(live ? EyeVueProtocol.startLiveHotspot() : EyeVueProtocol.startMediaHotspot())
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.hotspotTimeout) { [weak self] in
                guard let self, self.hotspotToken == token else { return }
                GlassesLog.shared.add("hotspot: no SSID reply within \(Int(Self.hotspotTimeout)) s")
                self.resumeHotspot(.noAnswer)
            }
        }
    }

    /// Ends live/media Wi-Fi mode on the glasses (files are kept).
    func endHotspot() {
        guard isLinkReady else { return }
        send(EyeVueProtocol.endWifiKeepFiles())
    }

    func refreshStatus() {
        guard isLinkReady else { return }
        send(EyeVueProtocol.getBattery())
        send(EyeVueProtocol.getMediaCount())
    }

    // MARK: - Pure state mapping (unit-tested)

    /// CoreBluetooth system-state mapping. `scanning`/`connecting`/
    /// `connected` are never clobbered by a repeated system-state callback.
    func applySystemState(_ managerState: CBManagerState) {
        switch managerState {
        case .poweredOn:
            if state == .idle || state == .poweredOff { state = .ready }
        case .poweredOff:
            state = .poweredOff
        case .unsupported:
            state = .unsupported
        case .unauthorized:
            state = .unauthorized
        case .unknown, .resetting:
            break
        @unknown default:
            break
        }
    }

    /// Applies one decoded control frame to `deviceInfo` and pending
    /// requests. Internal for unit tests.
    func handle(_ frame: EyeVueFrame) {
        if let battery = EyeVueProtocol.battery(from: frame) {
            deviceInfo.batteryPercent = battery.percent
            deviceInfo.isCharging = battery.isCharging
        }
        if let project = EyeVueProtocol.project(from: frame) {
            deviceInfo.project = project
        }
        if let info = EyeVueProtocol.deviceInfo(from: frame) {
            deviceInfo.firmwareVersion = info.bluetoothVersion
        }
        if let count = EyeVueProtocol.mediaCount(from: frame) {
            deviceInfo.mediaCount = count
        }
        if let ssid = EyeVueProtocol.hotspotSSID(from: frame) {
            GlassesLog.shared.add("hotspot SSID «\(ssid)»")
            resumeHotspot(.ssid(ssid))
        } else if EyeVueProtocol.isWifiRefusal(frame), hotspotContinuation != nil {
            // A name right behind the refusal wins: wait a moment.
            let token = hotspotToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.hotspotToken == token else { return }
                self.resumeHotspot(.refused)
            }
        }
    }

    /// Test seam: force a state without Bluetooth hardware.
    func _testSetState(_ newState: GlassesConnectionState) {
        state = newState
    }

    /// Whether a discovered peripheral looks like EyeVue-family glasses.
    static func isGlasses(name: String?, advertisedServices: [CBUUID]) -> Bool {
        if advertisedServices.contains(CBUUID(string: EyeVueProtocol.serviceUUID)) { return true }
        guard let upper = name?.uppercased() else { return false }
        return knownNamePrefixes.contains { upper.hasPrefix($0) || upper.contains($0) }
    }

    // MARK: - Connection flow

    private func beginConnecting() {
        guard let central, central.state == .poweredOn, wantsScan else { return }
        if state == .connected || state == .connecting { return }

        // 1. Remembered glasses: connect directly (no scan needed).
        if let stored = UserDefaults.standard.string(forKey: Self.lastPeripheralKey),
           let id = UUID(uuidString: stored),
           let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(known)
            return
        }
        // 2. Already connected at the system level (e.g. paired for audio).
        let service = CBUUID(string: EyeVueProtocol.serviceUUID)
        if let linked = central.retrieveConnectedPeripherals(withServices: [service]).first {
            connect(linked)
            return
        }
        // 3. Scan. Many units do not advertise the vendor service, so scan
        //    unfiltered and match by service or name.
        state = .scanning
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    private func connect(_ target: CBPeripheral) {
        central?.stopScan()
        peripheral = target
        target.delegate = self
        state = .connecting
        deviceInfo.name = target.name
        central?.connect(target, options: nil)
    }

    private func send(_ data: Data) {
        guard let peripheral, let characteristic = writeCharacteristic else { return }
        let type: CBCharacteristicWriteType =
            characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
        GlassesLog.shared.add("→ \(GlassesLog.hex(data))")
        peripheral.writeValue(data, for: characteristic, type: type)
    }

    private func linkUp() {
        state = .connected
        if let id = peripheral?.identifier.uuidString {
            UserDefaults.standard.set(id, forKey: Self.lastPeripheralKey)
        }
        decoder.reset()
        photoAssembler.reset()
        send(EyeVueProtocol.setTime())
        send(EyeVueProtocol.getCustomer())
        send(EyeVueProtocol.getBattery())
        send(EyeVueProtocol.getDeviceInfo())
        send(EyeVueProtocol.getMediaCount())
        startBatteryPolling()
    }

    private func startBatteryPolling() {
        stopBatteryPolling()
        batteryTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.send(EyeVueProtocol.getBattery())
        }
    }

    private func stopBatteryPolling() {
        batteryTimer?.invalidate()
        batteryTimer = nil
    }

    private func resumePhoto(_ data: Data?) {
        photoToken = UUID()
        let continuation = photoContinuation
        photoContinuation = nil
        continuation?.resume(returning: data)
    }

    private func resumeHotspot(_ result: GlassesHotspotStart) {
        hotspotToken = UUID()
        let continuation = hotspotContinuation
        hotspotContinuation = nil
        continuation?.resume(returning: result)
    }

    private func failPendingRequests() {
        resumePhoto(nil)
        resumeHotspot(.notConnected)
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        applySystemState(central.state)
        if central.state == .poweredOn {
            beginConnecting()
        } else {
            writeCharacteristic = nil
            failPendingRequests()
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        guard Self.isGlasses(name: name, advertisedServices: services) else { return }
        GlassesLog.shared.add("BLE found \(name ?? "?") rssi \(RSSI)")
        connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        GlassesLog.shared.add("BLE connected \(peripheral.name ?? "?")")
        peripheral.discoverServices([CBUUID(string: EyeVueProtocol.serviceUUID)])
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        GlassesLog.shared.add("BLE connect failed: \(error.map { String(describing: $0) } ?? "-")")
        state = .disconnected
        // Forget a stale remembered device and fall back to scanning.
        UserDefaults.standard.removeObject(forKey: Self.lastPeripheralKey)
        if !userDisconnected { beginConnecting() }
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        GlassesLog.shared.add("BLE disconnected: \(error.map { String(describing: $0) } ?? "-")")
        writeCharacteristic = nil
        stopBatteryPolling()
        failPendingRequests()
        state = .disconnected
        // Auto-reconnect: a pending connect never times out on iOS.
        if !userDisconnected {
            central.connect(peripheral, options: nil)
            state = .connecting
        }
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: {
            $0.uuid == CBUUID(string: EyeVueProtocol.serviceUUID)
        }) else {
            // Not EyeVue after all.
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.discoverCharacteristics([
            CBUUID(string: EyeVueProtocol.commandWriteUUID),
            CBUUID(string: EyeVueProtocol.commandNotifyUUID),
            CBUUID(string: EyeVueProtocol.photoNotifyUUID),
        ], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        for characteristic in service.characteristics ?? [] {
            GlassesLog.shared.add("BLE char \(characteristic.uuid.uuidString) props 0x\(String(characteristic.properties.rawValue, radix: 16))")
            switch characteristic.uuid {
            case CBUUID(string: EyeVueProtocol.commandWriteUUID):
                writeCharacteristic = characteristic
            case CBUUID(string: EyeVueProtocol.commandNotifyUUID),
                 CBUUID(string: EyeVueProtocol.photoNotifyUUID):
                peripheral.setNotifyValue(true, for: characteristic)
            default:
                break
            }
        }
        if writeCharacteristic != nil { linkUp() }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard let value = characteristic.value else { return }
        switch characteristic.uuid {
        case CBUUID(string: EyeVueProtocol.commandNotifyUUID):
            GlassesLog.shared.add("← \(GlassesLog.hex(value))")
            for frame in decoder.append(value) { handle(frame) }
        case CBUUID(string: EyeVueProtocol.photoNotifyUUID):
            switch photoAssembler.append(value) {
            case let .complete(data)?:
                GlassesLog.shared.add("← AA15 photo complete, \(data.count) B")
                resumePhoto(data)
            case let .incomplete(data)?:
                GlassesLog.shared.add("← AA15 photo incomplete, \(data.map { "\($0.count) B" } ?? "no data")")
                resumePhoto(data)
            case nil: break
            }
        default:
            break
        }
    }
}
