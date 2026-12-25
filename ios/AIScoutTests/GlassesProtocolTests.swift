import XCTest
@testable import AIScout

/// Pure byte-level tests for the CY03/EyeVue protocol port. They prove the
/// code matches the reverse-engineered format; whether the format matches
/// the owner's real glasses is checked on hardware (TEST-PLAN HW-01…HW-04).
final class EyeVueProtocolTests: XCTestCase {
    func testDatagramLayoutAndChecksum() {
        let packet = [UInt8](EyeVueProtocol.takeStreamedPhoto())
        // AB 55 | len 00 03 | cmd 22 | payload 31 | crc (22+31)&FF = 53
        XCTAssertEqual(packet, [0xAB, 0x55, 0x00, 0x03, 0x22, 0x31, 0x53])
        XCTAssertEqual([UInt8](EyeVueProtocol.endWifiKeepFiles()),
                       [0xAB, 0x55, 0x00, 0x04, 0x44, 0x30, 0x01, 0x75])
    }

    func testParseRoundTripAndRejectsBadCRC() {
        let frame = EyeVueProtocol.parse([UInt8](EyeVueProtocol.startLiveHotspot()))
        XCTAssertEqual(frame, EyeVueFrame(command: 0x67, payload: [0x30]))

        var corrupted = [UInt8](EyeVueProtocol.startLiveHotspot())
        corrupted[corrupted.count - 1] ^= 0xFF
        XCTAssertNil(EyeVueProtocol.parse(corrupted))
        XCTAssertNil(EyeVueProtocol.parse([0xAC, 0x55, 0x00]))
    }

    func testDecoderReassemblesSplitAndConcatenatedFrames() {
        let reply = inbound(command: EyeVueProtocol.cmdReceiveBattery, payload: [0x01, 0x4B])
        let other = inbound(command: EyeVueProtocol.cmdGetMediaCount, payload: [0x00, 0x07])
        var decoder = EyeVueFrameDecoder()
        // Garbage, then the first frame split across two notifications.
        XCTAssertEqual(decoder.append(Data([0x00, 0x13] + reply.prefix(3))), [])
        let frames = decoder.append(Data(reply.dropFirst(3) + other))
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(EyeVueProtocol.battery(from: frames[0]), EyeVueBattery(percent: 75, isCharging: true))
        XCTAssertEqual(EyeVueProtocol.mediaCount(from: frames[1]), 7)
    }

    func testBatteryReplyFormats() {
        // 0x17 reply: decimal digits in the low nibbles.
        let digits = EyeVueFrame(command: EyeVueProtocol.cmdGetBattery, payload: [0x08, 0x05, 0x00])
        XCTAssertEqual(EyeVueProtocol.battery(from: digits), EyeVueBattery(percent: 85, isCharging: false))
        XCTAssertNil(EyeVueProtocol.battery(from: EyeVueFrame(command: 0x01, payload: [1, 2])))
    }

    func testHotspotSSIDProjectAndRefusal() {
        let ssid = EyeVueFrame(command: EyeVueProtocol.cmdReceiveWifiInfo,
                               payload: Array("CY03_ABC123\0".utf8))
        XCTAssertEqual(EyeVueProtocol.hotspotSSID(from: ssid), "CY03_ABC123")

        let project = EyeVueFrame(command: EyeVueProtocol.cmdGetCustomer,
                                  payload: Array("TK8".utf8) + [0, 0, 0, 0, 0])
        XCTAssertEqual(EyeVueProtocol.project(from: project), "TK8")

        XCTAssertTrue(EyeVueProtocol.isWifiRefusal(EyeVueFrame(command: EyeVueProtocol.cmdAppLive, payload: [0])))
        XCTAssertFalse(EyeVueProtocol.isWifiRefusal(EyeVueFrame(command: EyeVueProtocol.cmdAppLive, payload: [1])))
    }

    func testDeviceInfo() {
        let frame = EyeVueFrame(command: EyeVueProtocol.cmdGetDeviceInfo, payload: [1, 2, 3, 0, 0, 0, 9])
        XCTAssertEqual(EyeVueProtocol.deviceInfo(from: frame),
                       EyeVueDeviceInfo(bluetoothVersion: "1.2.3", cameraVersion: nil, deviceVersion: 9))
    }

    private func inbound(command: UInt8, payload: [UInt8]) -> [UInt8] {
        var bytes = [UInt8](EyeVueProtocol.datagram(command: command, payload: payload))
        bytes[0] = EyeVueProtocol.inboundSOF
        return bytes
    }
}

final class EyeVuePhotoAssemblerTests: XCTestCase {
    /// A fake "JPEG": SOI, filler, EOI.
    private func jpeg(size: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0x11, count: size)
        bytes[0] = 0xFF; bytes[1] = 0xD8
        bytes[size - 2] = 0xFF; bytes[size - 1] = 0xD9
        return bytes
    }

    private func be32(_ value: Int) -> [UInt8] {
        [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    private func chunks(_ image: [UInt8]) -> [Data] {
        stride(from: 0, to: image.count, by: EyeVuePhotoAssembler.chunkBytes).map { address in
            let end = min(address + EyeVuePhotoAssembler.chunkBytes, image.count)
            return EyeVuePhotoAssembler.buildFrame(command: EyeVuePhotoAssembler.cmdData,
                                                   payload: be32(address) + image[address..<end])
        }
    }

    func testCompleteTransferOutOfOrder() {
        let image = jpeg(size: 1_200) // 3 chunks
        var assembler = EyeVuePhotoAssembler()
        XCTAssertNil(assembler.append(EyeVuePhotoAssembler.buildFrame(
            command: EyeVuePhotoAssembler.cmdStart, payload: be32(image.count))))
        let parts = chunks(image)
        XCTAssertNil(assembler.append(parts[2]))
        XCTAssertNil(assembler.append(parts[0]))
        XCTAssertEqual(assembler.append(parts[1]), .complete(Data(image)))
        XCTAssertFalse(assembler.isReceiving)
    }

    func testCompleteWithoutStartFrame() {
        let image = jpeg(size: 700)
        var assembler = EyeVuePhotoAssembler()
        let parts = chunks(image)
        XCTAssertNil(assembler.append(parts[0]))
        XCTAssertEqual(assembler.append(parts[1]), .complete(Data(image)))
    }

    func testEndFrameWithHoles() {
        let image = jpeg(size: 2_000) // 5 chunks
        var assembler = EyeVuePhotoAssembler()
        _ = assembler.append(EyeVuePhotoAssembler.buildFrame(command: EyeVuePhotoAssembler.cmdStart,
                                                              payload: be32(image.count)))
        let parts = chunks(image)
        _ = assembler.append(parts[0])
        let end = EyeVuePhotoAssembler.buildFrame(command: EyeVuePhotoAssembler.cmdEnd, payload: [])
        // Less than half arrived → nothing usable.
        XCTAssertEqual(assembler.append(end), .incomplete(nil))
    }

    func testRejectsCorruptFrames() {
        var frame = [UInt8](EyeVuePhotoAssembler.buildFrame(command: EyeVuePhotoAssembler.cmdStart, payload: be32(100)))
        frame[5] ^= 0x01
        XCTAssertNil(EyeVuePhotoAssembler.parseFrame(frame))
    }
}

final class EyeVueMediaProfileTests: XCTestCase {
    func testFamilySelection() {
        XCTAssertTrue(EyeVueMediaProfile.forProject("TK8").isTSeries)
        XCTAssertEqual(EyeVueMediaProfile.forProject("TK8").baseIP, "192.168.169.1")
        XCTAssertFalse(EyeVueMediaProfile.forProject("SK1").isTSeries)
        XCTAssertFalse(EyeVueMediaProfile.forProject(nil).isTSeries)
        XCTAssertNil(EyeVueMediaProfile.forProject("TK8").liveTriggerURL)
        XCTAssertNotNil(EyeVueMediaProfile.forProject("ABC").liveTriggerURL)
    }

    func testJSONManifestKeepsJPEGsOnly() {
        let json = #"{"info":[{"files":[{"name":"/DCIM/IMG_0001.JPG","size":"1234","createtimestr":"20261225"},{"name":"VID_0001.MP4","size":99}]}]}"#
        let items = EyeVueMediaProfile.forProject("TK8").parseManifest(Data(json.utf8))
        XCTAssertEqual(items, [EyeVueMediaItem(remoteName: "DCIM/IMG_0001.JPG", sizeBytes: 1234, timecode: 20261225)])
        XCTAssertEqual(items.first?.fileName, "IMG_0001.JPG")
    }

    func testXMLManifest() {
        let xml = """
        <LIST><ALLFile><File><NAME>A:\\DCIM\\100HUNTI\\IMG_0002.JPG</NAME><SIZE>2048</SIZE><TIMECODE>77</TIMECODE></File>
        <File><NAME>MOV_1.MOV</NAME><SIZE>1</SIZE></File></ALLFile></LIST>
        """
        let items = EyeVueMediaProfile.forProject("SK1").parseManifest(Data(xml.utf8))
        XCTAssertEqual(items.map(\.remoteName), ["DCIM/100HUNTI/IMG_0002.JPG"])
        XCTAssertEqual(items.first?.sizeBytes, 2048)
    }
}

final class RTSPSupportTests: XCTestCase {
    func testResponseHeadAndSession() {
        let head = "RTSP/1.0 200 OK\r\nCSeq: 3\r\nSession: 12345678;timeout=60\r\n"
        let parsed = RTSPResponse.parseHead(head)
        XCTAssertEqual(parsed?.status, 200)
        let response = RTSPResponse(statusCode: 200, headers: parsed?.headers ?? [:], body: Data())
        XCTAssertEqual(response.sessionID, "12345678")
        XCTAssertNil(RTSPResponse.parseHead("HTTP/1.1 200 OK\r\n"))
    }

    func testSDPVideoTrack() {
        let sps = Data([0x67, 0x42, 0x00, 0x1F]).base64EncodedString()
        let pps = Data([0x68, 0xCE, 0x3C, 0x80]).base64EncodedString()
        let sdp = """
        v=0\r
        m=audio 0 RTP/AVP 97\r
        a=control:track2\r
        m=video 0 RTP/AVP 96\r
        a=rtpmap:96 H264/90000\r
        a=fmtp:96 packetization-mode=1;sprop-parameter-sets=\(sps),\(pps)\r
        a=control:track1\r
        """
        let track = SDPVideoTrack.parse(sdp)
        XCTAssertEqual(track?.control, "track1")
        XCTAssertEqual(track?.payloadType, 96)
        XCTAssertEqual(track?.sps, Data([0x67, 0x42, 0x00, 0x1F]))
        XCTAssertEqual(SDPVideoTrack.resolve(control: "track1", base: "rtsp://192.168.169.1/h264"),
                       "rtsp://192.168.169.1/h264/track1")
        XCTAssertEqual(SDPVideoTrack.resolve(control: "*", base: "rtsp://x/y"), "rtsp://x/y")
    }

    func testRTPHeader() {
        let bytes: [UInt8] = [0x80, 0xE0, 0x00, 0x05, 0, 0, 0, 9, 1, 2, 3, 4, 0x65, 0xAA]
        let packet = RTPPacket.parse(bytes)
        XCTAssertEqual(packet?.payloadType, 96)
        XCTAssertEqual(packet?.marker, true)
        XCTAssertEqual(packet?.sequence, 5)
        XCTAssertEqual(packet?.payload, [0x65, 0xAA])
        XCTAssertNil(RTPPacket.parse([0x40] + [UInt8](repeating: 0, count: 11)))
    }

    func testDepacketizerSingleStapAndFU() {
        var depacketizer = H264Depacketizer()
        XCTAssertEqual(depacketizer.nalUnits(from: [0x41, 1, 2]), [[0x41, 1, 2]])

        let stap: [UInt8] = [0x18, 0x00, 0x02, 0x67, 0x42, 0x00, 0x02, 0x68, 0xCE]
        XCTAssertEqual(depacketizer.nalUnits(from: stap), [[0x67, 0x42], [0x68, 0xCE]])

        // IDR (type 5, NRI 3) split into three FU-A fragments.
        XCTAssertEqual(depacketizer.nalUnits(from: [0x7C, 0x85, 0xA1]), [])
        XCTAssertEqual(depacketizer.nalUnits(from: [0x7C, 0x05, 0xA2]), [])
        let units = depacketizer.nalUnits(from: [0x7C, 0x45, 0xA3])
        XCTAssertEqual(units, [[0x65, 0xA1, 0xA2, 0xA3]])
        XCTAssertEqual(H264Depacketizer.type(of: units[0]), 5)
    }
}

extension EyeVuePhotoAssemblerTests {
    func testTrailingZeroPaddingAfterEOIIsTrimmed() {
        // Known firmware quirk: 0x00 bytes after FF D9.
        var padded = [UInt8](repeating: 0x11, count: 600)
        padded[0] = 0xFF; padded[1] = 0xD8
        padded[595] = 0xFF; padded[596] = 0xD9
        padded[597] = 0; padded[598] = 0; padded[599] = 0
        XCTAssertEqual(EyeVuePhotoAssembler.jpegEnd(padded, 600), 597)
        XCTAssertNil(EyeVuePhotoAssembler.jpegEnd([UInt8](repeating: 0x11, count: 10), 10))
    }
}
