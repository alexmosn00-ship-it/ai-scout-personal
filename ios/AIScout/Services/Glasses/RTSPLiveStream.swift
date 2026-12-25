import CoreMedia
import CoreVideo
import Foundation
import Network
import VideoToolbox

/// Decodes H.264 KEYFRAMES ONLY into pixel buffers (DECISIONS D-06).
///
/// The glasses send an IDR frame roughly every 1.3 s (research §3). AI
/// Scout analyses one still every ~2 s, so decoding the P-frames in between
/// would burn battery for frames nobody looks at. Keyframes decode without
/// references, so each one is a complete, fresh picture.
final class H264KeyframeDecoder {
    private var sps: [UInt8]?
    private var pps: [UInt8]?
    private var format: CMVideoFormatDescription?
    private var session: VTDecompressionSession?
    private let lock = NSLock()
    private var latest: (buffer: CVPixelBuffer, at: Date)?

    deinit {
        if let session { VTDecompressionSessionInvalidate(session) }
    }

    func setParameterSets(sps: Data?, pps: Data?) {
        if let sps { self.sps = [UInt8](sps) }
        if let pps { self.pps = [UInt8](pps) }
    }

    /// Feeds the NAL units of one access unit.
    func decode(accessUnit nals: [[UInt8]]) {
        var slices: [[UInt8]] = []
        for nal in nals {
            switch H264Depacketizer.type(of: nal) {
            case 7: if nal != sps { sps = nal; invalidate() }
            case 8: if nal != pps { pps = nal; invalidate() }
            case 5: slices.append(nal)          // IDR slice
            default: break                      // P/B slices, SEI: skipped
            }
        }
        guard !slices.isEmpty, prepareSession(), let session, let format else { return }

        var avcc = Data()
        for slice in slices {
            var length = UInt32(slice.count).bigEndian
            avcc.append(Data(bytes: &length, count: 4))
            avcc.append(contentsOf: slice)
        }
        guard let sample = Self.sampleBuffer(avcc, format: format) else { return }
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [],
                                          infoFlagsOut: nil) { [weak self] status, _, image, _, _ in
            guard status == noErr, let image, let self else { return }
            self.lock.lock()
            self.latest = (image, Date())
            self.lock.unlock()
        }
    }

    /// The newest decoded keyframe if it is not older than `maxAge`.
    func latestFrame(maxAge: TimeInterval) -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        guard let latest, Date().timeIntervalSince(latest.at) <= maxAge else { return nil }
        return latest.buffer
    }

    // MARK: - Internals

    private func invalidate() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        format = nil
    }

    private func prepareSession() -> Bool {
        if session != nil { return true }
        guard let sps, let pps else { return false }
        var description: CMFormatDescription?
        let status: OSStatus = sps.withUnsafeBufferPointer { spsPointer in
            pps.withUnsafeBufferPointer { ppsPointer in
                let pointers = [spsPointer.baseAddress!, ppsPointer.baseAddress!]
                let sizes = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2,
                    parameterSetPointers: pointers, parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4, formatDescriptionOut: &description)
            }
        }
        guard status == noErr, let description else { return false }
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        ]
        var newSession: VTDecompressionSession?
        let created = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault, formatDescription: description,
            decoderSpecification: nil, imageBufferAttributes: attributes as CFDictionary,
            outputCallback: nil, decompressionSessionOut: &newSession)
        guard created == noErr, let newSession else { return false }
        format = description
        session = newSession
        return true
    }

    private static func sampleBuffer(_ data: Data, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        let length = data.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                                                 blockLength: length, blockAllocator: kCFAllocatorDefault,
                                                 customBlockSource: nil, offsetToData: 0,
                                                 dataLength: length, flags: 0,
                                                 blockBufferOut: &block) == noErr,
              let block else { return nil }
        let copied = data.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: length)
        }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        var size = length
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block,
                                        formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 0, sampleTimingArray: nil,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size,
                                        sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }
}

/// Minimal RTSP client for the glasses' live stream (DECISIONS D-02):
/// DESCRIBE → SETUP (RTP over the RTSP TCP connection, interleaved 0-1) →
/// PLAY → read interleaved RTP → H.264 depacketize → keyframe decode.
/// No third-party dependency; only the video track is set up.
final class RTSPLiveStream: @unchecked Sendable {
    enum Status: Equatable {
        case idle, connecting, playing
        case failed(String)
    }

    let url: URL
    let decoder = H264KeyframeDecoder()

    private let queue = DispatchQueue(label: "com.personal.aiscout.rtsp")
    private var connection: NWConnection?
    private var task: Task<Void, Never>?
    private var buffer: [UInt8] = []
    private var position = 0
    private var cseq = 0
    private var sessionID: String?
    private let statusLock = NSLock()
    private var _status: Status = .idle

    var status: Status {
        statusLock.lock(); defer { statusLock.unlock() }
        return _status
    }

    init(url: URL) {
        self.url = url
    }

    func start() {
        guard task == nil else { return }
        task = Task.detached(priority: .userInitiated) { [weak self] in
            await self?.run()
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        connection?.cancel()
        connection = nil
        setStatus(.idle)
    }

    // MARK: - Session

    private func run() async {
        setStatus(.connecting)
        do {
            try await connect()
            let describe = try await request("DESCRIBE", url.absoluteString,
                                             headers: ["Accept": "application/sdp"])
            guard describe.statusCode == 200 else { throw StreamError.status("DESCRIBE \(describe.statusCode)") }
            let sdp = String(decoding: describe.body, as: UTF8.self)
            guard let track = SDPVideoTrack.parse(sdp) else { throw StreamError.status("no video track") }
            decoder.setParameterSets(sps: track.sps, pps: track.pps)

            let base = describe.headers["content-base"] ?? url.absoluteString
            let trackURL = SDPVideoTrack.resolve(control: track.control, base: base)
            let setup = try await request("SETUP", trackURL,
                                          headers: ["Transport": "RTP/AVP/TCP;unicast;interleaved=0-1"])
            guard setup.statusCode == 200, let session = setup.sessionID else {
                throw StreamError.status("SETUP \(setup.statusCode)")
            }
            sessionID = session
            let play = try await request("PLAY", base, headers: ["Range": "npt=0.000-"])
            guard play.statusCode == 200 else { throw StreamError.status("PLAY \(play.statusCode)") }
            setStatus(.playing)
            try await readLoop(base: base)
        } catch is CancellationError {
            setStatus(.idle)
        } catch {
            setStatus(.failed(String(describing: error)))
        }
        connection?.cancel()
        connection = nil
    }

    private func readLoop(base: String) async throws {
        var depacketizer = H264Depacketizer()
        var accessUnit: [[UInt8]] = []
        var lastKeepAlive = Date()
        while !Task.isCancelled {
            if Date().timeIntervalSince(lastKeepAlive) > 20 {
                lastKeepAlive = Date()
                try await sendRequest("GET_PARAMETER", base, headers: [:])
            }
            try await fill(1)
            if buffer[position] == 0x24 { // "$" interleaved frame
                try await fill(4)
                let channel = buffer[position + 1]
                let length = Int(buffer[position + 2]) << 8 | Int(buffer[position + 3])
                try await fill(4 + length)
                let packet = Array(buffer[(position + 4)..<(position + 4 + length)])
                consume(4 + length)
                guard channel == 0, let rtp = RTPPacket.parse(packet) else { continue }
                accessUnit.append(contentsOf: depacketizer.nalUnits(from: rtp.payload))
                if rtp.marker {
                    decoder.decode(accessUnit: accessUnit)
                    accessUnit.removeAll(keepingCapacity: true)
                }
            } else {
                // A reply to a keep-alive; read and drop it.
                _ = try await readResponse()
            }
        }
    }

    // MARK: - RTSP messages

    private func request(_ method: String, _ target: String,
                         headers: [String: String]) async throws -> RTSPResponse {
        try await sendRequest(method, target, headers: headers)
        return try await readResponse()
    }

    private func sendRequest(_ method: String, _ target: String, headers: [String: String]) async throws {
        cseq += 1
        var text = "\(method) \(target) RTSP/1.0\r\nCSeq: \(cseq)\r\nUser-Agent: AIScout\r\n"
        if let sessionID { text += "Session: \(sessionID)\r\n" }
        for (name, value) in headers { text += "\(name): \(value)\r\n" }
        text += "\r\n"
        try await send(Data(text.utf8))
    }

    private func readResponse() async throws -> RTSPResponse {
        let terminator: [UInt8] = [13, 10, 13, 10]
        var end: Int?
        while end == nil {
            end = Self.find(terminator, in: buffer, from: position)
            if end == nil { try await receiveMore() }
        }
        let headEnd = end! + 4
        let head = String(decoding: buffer[position..<end!], as: UTF8.self)
        consume(headEnd - position)
        guard let parsed = RTSPResponse.parseHead(head) else { throw StreamError.status("bad response") }
        let length = Int(parsed.headers["content-length"] ?? "0") ?? 0
        try await fill(length)
        let body = Data(buffer[position..<(position + length)])
        consume(length)
        return RTSPResponse(statusCode: parsed.status, headers: parsed.headers, body: body)
    }

    // MARK: - Transport

    private enum StreamError: Error {
        case status(String)
        case closed
    }

    private func connect() async throws {
        guard let host = url.host else { throw StreamError.status("no host") }
        let port = NWEndpoint.Port(rawValue: UInt16(url.port ?? 554)) ?? 554
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        self.connection = connection
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = ResumeOnce()
            connection.stateUpdateHandler = { state in
                guard !once.done else { return }
                switch state {
                case .ready:
                    once.done = true
                    continuation.resume()
                case let .failed(error):
                    once.done = true
                    continuation.resume(throwing: error)
                case .cancelled:
                    once.done = true
                    continuation.resume(throwing: CancellationError())
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    private func send(_ data: Data) async throws {
        guard let connection else { throw StreamError.closed }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    private func receiveMore() async throws {
        guard let connection else { throw StreamError.closed }
        let chunk: Data = try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(throwing: StreamError.closed)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
        buffer.append(contentsOf: chunk)
    }

    /// Ensures at least `count` unread bytes are buffered.
    private func fill(_ count: Int) async throws {
        while buffer.count - position < count {
            try Task.checkCancellation()
            try await receiveMore()
        }
    }

    private func consume(_ count: Int) {
        position += count
        if position > 512 * 1024 {
            buffer.removeFirst(position)
            position = 0
        }
    }

    private func setStatus(_ status: Status) {
        statusLock.lock()
        _status = status
        statusLock.unlock()
    }

    static func find(_ pattern: [UInt8], in bytes: [UInt8], from start: Int) -> Int? {
        guard bytes.count - start >= pattern.count else { return nil }
        var index = start
        while index <= bytes.count - pattern.count {
            if bytes[index] == pattern[0] && Array(bytes[index..<(index + pattern.count)]) == pattern {
                return index
            }
            index += 1
        }
        return nil
    }
}

/// Guards a continuation against double resume from repeated callbacks
/// (all callbacks arrive on the stream's serial queue).
private final class ResumeOnce: @unchecked Sendable {
    var done = false
}
