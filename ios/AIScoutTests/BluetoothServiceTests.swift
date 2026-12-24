import CoreBluetooth
import XCTest
@testable import AIScout

/// Bluetooth stub behavior: initial state, pure CoreBluetooth system-state
/// mapping (no hardware needed), disconnect transitions. The EyeVue
/// protocol itself is deliberately unimplemented in Phase 2 (TODO Phase 3+).
final class BluetoothServiceTests: XCTestCase {
    func testInitialStateIsIdleAndEmpty() {
        let service = BluetoothService()
        XCTAssertEqual(service.state, .idle)
        XCTAssertEqual(service.deviceInfo, GlassesDeviceInfo.empty)
        // SPEC §2: never claim continuous capture before it exists.
        XCTAssertFalse(service.liveCaptureActive)
    }

    func testSystemStateMapping() {
        let service = BluetoothService()

        service.applySystemState(.poweredOn)
        XCTAssertEqual(service.state, .ready)

        service.applySystemState(.poweredOff)
        XCTAssertEqual(service.state, .poweredOff)

        service.applySystemState(.poweredOn) // recovery back to ready
        XCTAssertEqual(service.state, .ready)

        service.applySystemState(.unsupported)
        XCTAssertEqual(service.state, .unsupported)

        service.applySystemState(.unauthorized)
        XCTAssertEqual(service.state, .unauthorized)

        // Transient states do not clobber a known state.
        service.applySystemState(.unknown)
        XCTAssertEqual(service.state, .unauthorized)
        service.applySystemState(.resetting)
        XCTAssertEqual(service.state, .unauthorized)
    }

    func testRepeatedPowerOnDoesNotResetActiveLifecycleStates() {
        let service = BluetoothService()
        service._testSetState(.scanning)
        service.applySystemState(.poweredOn)
        XCTAssertEqual(service.state, .scanning)

        service._testSetState(.connected)
        service.applySystemState(.poweredOn)
        XCTAssertEqual(service.state, .connected)
    }

    func testDisconnectTransitions() {
        let service = BluetoothService()

        // From idle: no-op.
        service.disconnect()
        XCTAssertEqual(service.state, .idle)

        service._testSetState(.connected)
        service.disconnect()
        XCTAssertEqual(service.state, .disconnected)
        XCTAssertEqual(service.deviceInfo, GlassesDeviceInfo.empty)

        service._testSetState(.scanning)
        service.disconnect()
        XCTAssertEqual(service.state, .ready)

        service._testSetState(.connecting)
        service.disconnect()
        XCTAssertEqual(service.state, .disconnected)
    }

    func testStopScanReturnsToReady() {
        let service = BluetoothService()
        service._testSetState(.scanning)
        service.stopScan()
        XCTAssertEqual(service.state, .ready)
    }
}
