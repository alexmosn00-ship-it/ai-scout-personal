import Foundation

/// A parsed RTSP response (status line + headers + optional body).
struct RTSPResponse: Equatable {
    var statusCode: Int
    /// Header names lowercased.
    var headers: [String: String]
    var body: Data

    /// Parses the header block (everything before the blank line).
    static func parseHead(_ text: String) -> (status: Int, headers: [String: String])? {
        let lines = text.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        guard let statusLine = lines.first, statusLine.hasPrefix("RTSP/") else { return nil }
        let parts = statusLine.split(separator: " ")
        guard parts.count >= 2, let code = Int(parts[1]) else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        return (code, headers)
    }

    /// Session id without the `;timeout=` suffix.
    var sessionID: String? {
        headers["session"]?.split(separator: ";").first.map {
            String($0).trimmingCharacters(in: .whitespaces)
        }
    }
}

/// The parts of an SDP description this app needs: the H.264 video
/// track's control URL and its SPS/PPS (from `sprop-parameter-sets`).
struct SDPVideoTrack: Equatable {
    var control: String?
    var payloadType: Int?
    var sps: Data?
    var pps: Data?

    static func parse(_ sdp: String) -> SDPVideoTrack? {
        var inVideo = false
        var track: SDPVideoTrack?
        for raw in sdp.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("m=") {
                inVideo = line.hasPrefix("m=video")
                if inVideo && track == nil {
                    track = SDPVideoTrack()
                    let fields = line.split(separator: " ")
                    if fields.count >= 4 { track?.payloadType = Int(fields[3]) }
                }
                continue
            }
            guard inVideo else { continue }
            if line.hasPrefix("a=control:") {
                track?.control = String(line.dropFirst("a=control:".count))
            } else if line.hasPrefix("a=fmtp:"), let range = line.range(of: "sprop-parameter-sets=") {
                let value = line[range.upperBound...].split(separator: ";").first.map(String.init) ?? ""
                let sets = value.split(separator: ",").compactMap { Data(base64Encoded: String($0)) }
                if sets.count >= 2 {
                    track?.sps = sets[0]
                    track?.pps = sets[1]
                }
            }
        }
        return track
    }

    /// Resolves the track control against the presentation base URL.
    static func resolve(control: String?, base: String) -> String {
        guard let control, !control.isEmpty, control != "*" else { return base }
        if control.lowercased().hasPrefix("rtsp://") { return control }
        return base.hasSuffix("/") ? base + control : base + "/" + control
    }
}

/// Minimal RTP header view.
struct RTPPacket: Equatable {
    var payloadType: Int
    var marker: Bool
    var sequence: UInt16
    var timestamp: UInt32
    var payload: [UInt8]

    static func parse(_ bytes: [UInt8]) -> RTPPacket? {
        guard bytes.count >= 12, bytes[0] >> 6 == 2 else { return nil }
        let hasPadding = bytes[0] & 0x20 != 0
        let hasExtension = bytes[0] & 0x10 != 0
        let csrcCount = Int(bytes[0] & 0x0F)
        var offset = 12 + 4 * csrcCount
        if hasExtension {
            guard bytes.count >= offset + 4 else { return nil }
            let words = Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            offset += 4 + 4 * words
        }
        var end = bytes.count
        if hasPadding, let last = bytes.last { end -= Int(last) }
        guard offset <= end else { return nil }
        return RTPPacket(payloadType: Int(bytes[1] & 0x7F),
                         marker: bytes[1] & 0x80 != 0,
                         sequence: UInt16(bytes[2]) << 8 | UInt16(bytes[3]),
                         timestamp: UInt32(bytes[4]) << 24 | UInt32(bytes[5]) << 16
                            | UInt32(bytes[6]) << 8 | UInt32(bytes[7]),
                         payload: Array(bytes[offset..<end]))
    }
}

/// RFC 6184 H.264 depacketizer (single NAL, STAP-A, FU-A). Emits whole
/// NAL units (without start codes) as they complete.
struct H264Depacketizer {
    private var fragment: [UInt8]?

    mutating func reset() { fragment = nil }

    mutating func nalUnits(from payload: [UInt8]) -> [[UInt8]] {
        guard let first = payload.first else { return [] }
        let type = first & 0x1F
        switch type {
        case 1...23:
            return [payload]
        case 24: // STAP-A
            var units: [[UInt8]] = []
            var index = 1
            while index + 2 <= payload.count {
                let size = Int(payload[index]) << 8 | Int(payload[index + 1])
                index += 2
                guard size > 0, index + size <= payload.count else { break }
                units.append(Array(payload[index..<(index + size)]))
                index += size
            }
            return units
        case 28: // FU-A
            guard payload.count > 2 else { return [] }
            let header = payload[1]
            let isStart = header & 0x80 != 0
            let isEnd = header & 0x40 != 0
            if isStart {
                fragment = [(first & 0xE0) | (header & 0x1F)] + payload[2...]
            } else if fragment != nil {
                fragment?.append(contentsOf: payload[2...])
            }
            if isEnd, let unit = fragment {
                fragment = nil
                return [unit]
            }
            return []
        default:
            return []
        }
    }

    static func type(of nal: [UInt8]) -> UInt8 { (nal.first ?? 0) & 0x1F }
}
