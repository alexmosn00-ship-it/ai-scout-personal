import Foundation

/// One decoded EyeVue control frame.
struct EyeVueFrame: Equatable, Sendable {
    var command: UInt8
    var payload: [UInt8]
}

/// Battery report from the glasses.
struct EyeVueBattery: Equatable, Sendable {
    var percent: Int
    var isCharging: Bool
}

/// Firmware versions from the device-info reply.
struct EyeVueDeviceInfo: Equatable, Sendable {
    var bluetoothVersion: String
    var cameraVersion: String?
    var deviceVersion: Int
}

/// The reverse-engineered EyeVue BLE control protocol used by CY03-family
/// glasses (docs/RESEARCH-CY03.md §2/§4).
///
/// Ported from the Apache-2.0 CyanBridge project
/// (github.com/FerSaiyan/Alternative-HeyCyan-App-and-SDK,
/// `EyevueProtocol.kt`). Byte values are unverified on the owner's own
/// unit — see docs/TEST-PLAN.md (HW-01…HW-04).
///
/// Control datagram: `[SOF, 0x55, len_hi, len_lo, cmd, payload…, crc]`
/// where `len = payload.count + 2` and `crc = (cmd + Σpayload) & 0xFF`.
/// Phone → glasses uses SOF `0xAB`, glasses → phone uses `0xAC`.
enum EyeVueProtocol {
    // MARK: GATT layout (16-bit UUIDs in the Bluetooth base range)

    static let serviceUUID = "AA12"
    /// Write commands here.
    static let commandWriteUUID = "AA13"
    /// Control replies/notifications arrive here.
    static let commandNotifyUUID = "AA14"
    /// AI-photo JPEG chunks arrive here (see `EyeVuePhotoAssembler`).
    static let photoNotifyUUID = "AA15"

    // MARK: Framing

    static let outboundSOF: UInt8 = 0xAB
    static let inboundSOF: UInt8 = 0xAC
    static let sofLow: UInt8 = 0x55

    // MARK: Commands

    static let cmdTakePhoto: UInt8 = 34          // 0x22
    static let cmdGetCapacity: UInt8 = 22
    static let cmdGetBattery: UInt8 = 23
    static let cmdReceiveWifiInfo: UInt8 = 37    // 0x25 — hotspot SSID
    static let cmdGetWifiInfo: UInt8 = 57        // 0x39 — media Wi-Fi
    static let cmdGetMediaCount: UInt8 = 64
    static let cmdReceiveThumbnailCount: UInt8 = 66
    static let cmdFileDownloadFinish: UInt8 = 68 // 0x44 — end Wi-Fi mode
    static let cmdReceiveBattery: UInt8 = 83
    static let cmdGetDeviceInfo: UInt8 = 85
    static let cmdSetTime: UInt8 = 89
    static let cmdGetCustomer: UInt8 = 100       // 0x64 — project/model
    static let cmdAppLive: UInt8 = 103           // 0x67 — live video Wi-Fi

    /// Parameter for the glasses' own hotspot (AP). The `0x31` variant
    /// starts Wi-Fi Direct, which iPhones cannot join (DECISIONS D-01).
    static let paramWifiAP: UInt8 = 0x30
    /// Manual shutter: saves a full-resolution photo on the glasses.
    static let paramPhotoSave: UInt8 = 0x30
    /// AI shutter: streams a small JPEG back over BLE (AA15).
    static let paramPhotoStream: UInt8 = 0x31

    // MARK: Datagram build / parse

    static func crc(command: UInt8, payload: [UInt8]) -> UInt8 {
        var sum = Int(command)
        for byte in payload { sum += Int(byte) }
        return UInt8(sum & 0xFF)
    }

    static func datagram(command: UInt8, payload: [UInt8] = []) -> Data {
        let length = payload.count + 2
        var bytes: [UInt8] = [outboundSOF, sofLow,
                              UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF),
                              command]
        bytes.append(contentsOf: payload)
        bytes.append(crc(command: command, payload: payload))
        return Data(bytes)
    }

    static func isFrameStart(_ first: UInt8, _ second: UInt8) -> Bool {
        (first == outboundSOF || first == inboundSOF) && second == sofLow
    }

    /// Parses exactly one datagram; nil on bad header, length or CRC.
    static func parse(_ packet: [UInt8]) -> EyeVueFrame? {
        guard packet.count >= 6, isFrameStart(packet[0], packet[1]) else { return nil }
        let declared = Int(packet[2]) << 8 | Int(packet[3])
        guard declared >= 2, packet.count == declared + 4 else { return nil }
        let command = packet[4]
        let payload = Array(packet[5..<(packet.count - 1)])
        guard packet[packet.count - 1] == crc(command: command, payload: payload) else { return nil }
        return EyeVueFrame(command: command, payload: payload)
    }

    // MARK: Command packets

    static func getBattery() -> Data { datagram(command: cmdGetBattery, payload: [0]) }
    static func getCustomer() -> Data { datagram(command: cmdGetCustomer) }
    static func getDeviceInfo() -> Data { datagram(command: cmdGetDeviceInfo, payload: [0]) }
    static func getMediaCount() -> Data { datagram(command: cmdGetMediaCount, payload: [0]) }
    /// Low-res JPEG streamed back over BLE (AA15).
    static func takeStreamedPhoto() -> Data { datagram(command: cmdTakePhoto, payload: [paramPhotoStream]) }
    /// Full-res photo saved on the glasses (fetch later via Wi-Fi sync).
    static func takeSavedPhoto() -> Data { datagram(command: cmdTakePhoto, payload: [paramPhotoSave]) }
    /// Starts the glasses' hotspot for live video.
    static func startLiveHotspot() -> Data { datagram(command: cmdAppLive, payload: [paramWifiAP]) }
    /// Starts the glasses' hotspot for media download.
    static func startMediaHotspot() -> Data { datagram(command: cmdGetWifiInfo, payload: [paramWifiAP]) }
    /// Ends live/media Wi-Fi mode, keeping files on the glasses.
    static func endWifiKeepFiles() -> Data { datagram(command: cmdFileDownloadFinish, payload: [0x30, 0x01]) }

    /// Sets the glasses clock (local wall time). Keeps media timestamps sane.
    static func setTime(_ date: Date = Date(), calendar: Calendar = .current) -> Data {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let fields = [(c.year ?? 2000) - 2000, c.month ?? 1, c.day ?? 1,
                      c.hour ?? 0, c.minute ?? 0, c.second ?? 0]
        return datagram(command: cmdSetTime, payload: fields.map { UInt8(clamping: $0) })
    }

    // MARK: Reply parsers

    static func battery(from frame: EyeVueFrame) -> EyeVueBattery? {
        let p = frame.payload
        switch frame.command {
        case cmdGetBattery:
            guard p.count >= 2 else { return nil }
            // BCD-ish digits: tens in byte 0, units in byte 1.
            let percent = Int(p[0] & 0x0F) * 10 + Int(p[1] & 0x0F)
            return EyeVueBattery(percent: min(100, percent), isCharging: p.count > 2 && p[2] == 1)
        case cmdReceiveBattery:
            guard p.count >= 2 else { return nil }
            return EyeVueBattery(percent: min(100, Int(p[1])), isCharging: p[0] == 1)
        default:
            return nil
        }
    }

    /// SSID of the hotspot the glasses just started.
    static func hotspotSSID(from frame: EyeVueFrame) -> String? {
        guard frame.command == cmdReceiveWifiInfo, !frame.payload.isEmpty else { return nil }
        let text = String(decoding: frame.payload, as: UTF8.self)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.controlCharacters))
        return text.isEmpty ? nil : text
    }

    /// Project/model code (e.g. "TK8") from the 0x64 reply.
    static func project(from frame: EyeVueFrame) -> String? {
        guard frame.command == cmdGetCustomer, frame.payload.count >= 8 else { return nil }
        let bytes = frame.payload[0..<4].filter { $0 != 0 }
        let text = String(decoding: bytes, as: UTF8.self)
        return text.isEmpty ? nil : text
    }

    static func deviceInfo(from frame: EyeVueFrame) -> EyeVueDeviceInfo? {
        guard frame.command == cmdGetDeviceInfo, frame.payload.count >= 7 else { return nil }
        let b = frame.payload.map(Int.init)
        func version(_ i: Int) -> String? {
            b[i] == 0 && b[i + 1] == 0 && b[i + 2] == 0 ? nil : "\(b[i]).\(b[i + 1]).\(b[i + 2])"
        }
        guard let bluetooth = version(0) else { return nil }
        return EyeVueDeviceInfo(bluetoothVersion: bluetooth, cameraVersion: version(3), deviceVersion: b[6])
    }

    static func mediaCount(from frame: EyeVueFrame) -> Int? {
        guard frame.command == cmdGetMediaCount || frame.command == cmdReceiveThumbnailCount,
              frame.payload.count >= 2 else { return nil }
        return Int(frame.payload[0]) << 8 | Int(frame.payload[1])
    }

    /// The glasses refused to start Wi-Fi (low battery or camera busy).
    static func isWifiRefusal(_ frame: EyeVueFrame) -> Bool {
        (frame.command == cmdAppLive || frame.command == cmdGetWifiInfo) && frame.payload.first == 0
    }
}

/// Re-assembles control frames split across BLE notifications.
struct EyeVueFrameDecoder {
    private var buffer: [UInt8] = []

    mutating func append(_ chunk: Data) -> [EyeVueFrame] {
        guard !chunk.isEmpty else { return [] }
        buffer.append(contentsOf: chunk)
        var frames: [EyeVueFrame] = []
        var cursor = 0
        while true {
            while cursor + 1 < buffer.count
                    && !EyeVueProtocol.isFrameStart(buffer[cursor], buffer[cursor + 1]) {
                cursor += 1
            }
            guard buffer.count - cursor >= 4 else { break }
            let length = Int(buffer[cursor + 2]) << 8 | Int(buffer[cursor + 3])
            if length < 2 {
                cursor += 1
                continue
            }
            let size = length + 4
            guard buffer.count - cursor >= size else { break }
            if let frame = EyeVueProtocol.parse(Array(buffer[cursor..<(cursor + size)])) {
                frames.append(frame)
            }
            cursor += size
        }
        buffer.removeFirst(cursor)
        return frames
    }

    mutating func reset() {
        buffer.removeAll()
    }
}
