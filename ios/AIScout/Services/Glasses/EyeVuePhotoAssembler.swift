import Foundation

/// Re-assembles the AI-photo JPEG that the glasses stream over the AA15
/// characteristic after `EyeVueProtocol.takeStreamedPhoto()`.
///
/// Ported from CyanBridge `EyevuePhotoAssembler.kt` (Apache-2.0).
/// AA15 frame: `52 58 | len BE16 (payload+2) | cmd | payload | crc | 58 52`.
/// - `0x97` start: `{size BE32, type}`
/// - `0x98` data:  `{address BE32, bytes…}` in 496-byte chunks
/// - `0x99` end
/// Chunks are sent once and may be lost, so they are placed by address and
/// the photo counts as complete when every chunk arrived and it ends with
/// the JPEG end marker `FF D9`. Timeouts are the caller's job
/// (`BluetoothService.requestStreamedPhoto`), keeping this type pure.
struct EyeVuePhotoAssembler {
    static let chunkBytes = 496
    static let maxImageBytes = 512 * 1024

    static let cmdStart: UInt8 = 0x97
    static let cmdData: UInt8 = 0x98
    static let cmdEnd: UInt8 = 0x99

    enum Outcome: Equatable {
        /// Every chunk arrived and the JPEG is well-formed.
        case complete(Data)
        /// End frame arrived with holes; `data` is nil when nothing usable
        /// arrived (less than half of the image).
        case incomplete(Data?)
    }

    private var announcedSize: Int?
    private var buffer: [UInt8] = []
    private var received: [Bool] = []
    private var receivedBytes = 0
    private var extent = 0

    private(set) var isReceiving = false

    mutating func reset() {
        announcedSize = nil
        buffer = []
        received = []
        receivedBytes = 0
        extent = 0
        isReceiving = false
    }

    /// Feeds one AA15 notification. Returns an outcome when this frame
    /// ended the transfer.
    mutating func append(_ packet: Data) -> Outcome? {
        guard let frame = Self.parseFrame(Array(packet)) else { return nil }
        switch frame.command {
        case Self.cmdStart:
            guard frame.payload.count >= 4 else { return nil }
            let size = Self.u32(frame.payload, 0)
            guard size >= 2, size <= Self.maxImageBytes else { return nil }
            reset()
            isReceiving = true
            announcedSize = size
            allocate(size)
            return nil
        case Self.cmdData:
            guard frame.payload.count > 4 else { return nil }
            isReceiving = true
            place(address: Self.u32(frame.payload, 0), bytes: Array(frame.payload[4...]))
            if let data = completeImage() {
                reset()
                return .complete(data)
            }
            return nil
        case Self.cmdEnd:
            guard isReceiving else { return nil }
            return finish()
        default:
            return nil
        }
    }

    /// Ends a stalled transfer (caller timeout).
    mutating func finish() -> Outcome {
        defer { reset() }
        if let data = completeImage() { return .complete(data) }
        let size = announcedSize ?? extent
        guard size > 0, receivedBytes * 2 >= size else { return .incomplete(nil) }
        return .incomplete(Data(buffer.prefix(Self.jpegEnd(buffer, size) ?? size)))
    }

    // MARK: - Internals

    private mutating func allocate(_ size: Int) {
        guard size > buffer.count else { return }
        buffer.append(contentsOf: [UInt8](repeating: 0, count: size - buffer.count))
        let chunks = (size + Self.chunkBytes - 1) / Self.chunkBytes
        if chunks > received.count {
            received.append(contentsOf: [Bool](repeating: false, count: chunks - received.count))
        }
    }

    private mutating func place(address: Int, bytes: [UInt8]) {
        let length = bytes.count
        guard address >= 0, address % Self.chunkBytes == 0, length <= Self.chunkBytes else { return }
        if let size = announcedSize {
            guard address < size, length == min(Self.chunkBytes, size - address) else { return }
        } else {
            guard address + length <= Self.maxImageBytes else { return }
            allocate(address + length)
        }
        let index = address / Self.chunkBytes
        guard !received[index] else { return }
        buffer.replaceSubrange(address..<(address + length), with: bytes)
        received[index] = true
        receivedBytes += length
        extent = max(extent, address + length)
    }

    private func completeImage() -> Data? {
        // Without the start frame the size is inferred from a short last
        // chunk that ends the JPEG.
        let size: Int
        if let announced = announcedSize {
            size = announced
        } else if extent > 0, extent % Self.chunkBytes != 0, Self.jpegEnd(buffer, extent) != nil {
            size = extent
        } else {
            return nil
        }
        let chunks = (size + Self.chunkBytes - 1) / Self.chunkBytes
        guard chunks <= received.count, received[0..<chunks].allSatisfy({ $0 }),
              let end = Self.jpegEnd(buffer, size) else { return nil }
        return Data(buffer.prefix(end))
    }

    static func endsWithEOI(_ bytes: [UInt8], _ end: Int) -> Bool {
        end >= 2 && end <= bytes.count && bytes[end - 2] == 0xFF && bytes[end - 1] == 0xD9
    }

    /// End of the JPEG within `bytes[0..<limit]`: the EOI marker, allowing
    /// the 0x00 padding some firmware appends after it (RESEARCH-CY03).
    static func jpegEnd(_ bytes: [UInt8], _ limit: Int) -> Int? {
        var end = min(limit, bytes.count)
        let floor = max(2, end - 64)
        while end > floor, bytes[end - 1] == 0x00 { end -= 1 }
        return endsWithEOI(bytes, end) ? end : nil
    }

    static func u32(_ bytes: [UInt8], _ offset: Int) -> Int {
        Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16
            | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
    }

    /// Parses one AA15 frame; nil when markers, length or checksum mismatch.
    static func parseFrame(_ packet: [UInt8]) -> EyeVueFrame? {
        guard packet.count >= 8, packet[0] == 0x52, packet[1] == 0x58 else { return nil }
        let length = Int(packet[2]) << 8 | Int(packet[3])
        guard length >= 2, packet.count == length + 6,
              packet[packet.count - 2] == 0x58, packet[packet.count - 1] == 0x52 else { return nil }
        let command = packet[4]
        let payload = Array(packet[5..<(packet.count - 3)])
        guard EyeVueProtocol.crc(command: command, payload: payload) == packet[packet.count - 3] else { return nil }
        return EyeVueFrame(command: command, payload: payload)
    }

    /// Builds an AA15 frame (tests).
    static func buildFrame(command: UInt8, payload: [UInt8]) -> Data {
        let length = payload.count + 2
        var bytes: [UInt8] = [0x52, 0x58, UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF), command]
        bytes.append(contentsOf: payload)
        bytes.append(EyeVueProtocol.crc(command: command, payload: payload))
        bytes.append(contentsOf: [0x58, 0x52])
        return Data(bytes)
    }
}
