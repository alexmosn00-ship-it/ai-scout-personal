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
    /// Link lost after being connected.
    case disconnected
    case poweredOff
    case unsupported
    case unauthorized
}

/// Device facts mirrored from the glasses over BLE. Values stay empty until
/// the real EyeVue protocol is implemented (Phase 3+).
struct GlassesDeviceInfo: Equatable {
    var name: String?
    var batteryPercent: Int?
    var firmwareVersion: String?

    static let empty = GlassesDeviceInfo(name: nil, batteryPercent: nil, firmwareVersion: nil)
}

/// CoreBluetooth (BLE GATT) connection manager for the CY03 glasses.
///
/// Phase 2 STUB — deliberately skeletal:
/// - only the `CBCentralManager` system-state lifecycle is wired;
/// - the reverse-engineered "EyeVue" GATT protocol is NOT implemented yet.
///
/// TODO(Phase 3+): implement the EyeVue protocol on top of this service
/// (docs/RESEARCH-CY03.md §4):
/// - scan for the vendor 128-bit service UUIDs (read them off the actual
///   unit — CY03 is white-label, firmware varies),
/// - connect, discover characteristics, speak frames `0xAB 0x55 …` out /
///   `0xAC 0x55 …` in, CRC = (cmd + Σpayload) & 0xFF,
/// - poll battery / media count / storage / firmware version,
/// - send photo, video and live-stream trigger commands,
/// - fill `deviceInfo` and set `liveCaptureActive` from real data.
final class BluetoothService: NSObject, ObservableObject, CBCentralManagerDelegate {
    /// Overall connection state for the UI.
    @Published private(set) var state: GlassesConnectionState = .idle
    /// Battery/device facts; empty until Phase 3+ fills them.
    @Published private(set) var deviceInfo = GlassesDeviceInfo.empty
    /// SPEC §2: the UI must clearly show whether continuous capture is
    /// ACTUALLY active. Stays false until the Phase 3 RTSP pipeline exists —
    /// never pretend a live stream is running.
    @Published private(set) var liveCaptureActive = false

    private var central: CBCentralManager?

    /// Begin looking for the glasses. Creating CBCentralManager triggers
    /// the system Bluetooth permission prompt on first use; until it reports
    /// `.poweredOn`, this just waits for the delegate callback.
    func startScan() {
        if central == nil { central = CBCentralManager(delegate: self, queue: nil) }
        guard central?.state == .poweredOn else { return }
        if state == .scanning { return }
        state = .scanning
        // TODO(Phase 3+): central?.scanForPeripherals(withServices: [EyeVue
        // service UUIDs]) and connect on discovery.
    }

    /// Stops an in-progress scan.
    func stopScan() {
        central?.stopScan()
        if state == .scanning { state = .ready }
    }

    /// Drops the (future) peripheral link. TODO(Phase 3+):
    /// `cancelPeripheralConnection(_:)` for the stored peripheral.
    func disconnect() {
        switch state {
        case .connected, .connecting:
            state = .disconnected
        case .scanning:
            state = .ready
        default:
            break
        }
        deviceInfo = .empty
    }

    /// Pure CoreBluetooth system-state mapping — unit-tested without any
    /// Bluetooth hardware. `scanning`/`connecting`/`connected` are never
    /// clobbered by a repeated system-state callback.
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

    /// Test seam: force a state without Bluetooth hardware.
    func _testSetState(_ newState: GlassesConnectionState) {
        state = newState
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        applySystemState(central.state)
    }

    // TODO(Phase 3+): centralManager(_:didDiscover:advertisementData:rssi:),
    // centralManager(_:didConnect:),
    // centralManager(_:didDisconnectPeripheral:error:), characteristic
    // discovery, and the EyeVue frame protocol handlers.
}
