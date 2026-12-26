import Foundation
import Network
import NetworkExtension

/// Why the phone could not get onto the glasses' hotspot.
enum GlassesWiFiError: Error, Equatable {
    case notConnected
    case refused
    /// Kept for callers that distinguish it; `open` now turns a missing
    /// SSID into `joinFailed(ssid: "")` so the user can join by hand.
    case noSSID
    /// The system join failed (e.g. Hotspot Configuration entitlement not
    /// available on a free developer account — DECISIONS D-03). The user
    /// must join manually with the shown SSID/password.
    case joinFailed(ssid: String)
    /// Joined, but the glasses did not answer on their address.
    case unreachable
}

/// An open hotspot session; `close()` must always follow.
struct GlassesHotspotLink: Equatable {
    var ssid: String
    var profile: EyeVueMediaProfile
}

/// Gets the phone onto the glasses' own Wi-Fi (AP mode, DECISIONS D-01):
/// BLE start command → SSID → `NEHotspotConfiguration` join → reachability
/// check. While joined, iOS keeps cellular data for internet traffic only
/// when the Wi-Fi has no internet *and* Wi-Fi Assist allows it, so cloud
/// lookups are deferred until the link closes (`PriceEngine` queue).
@MainActor
final class GlassesWiFi {
    private let bluetooth: BluetoothService
    private let session: URLSession
    private var joinedSSID: String?

    init(bluetooth: BluetoothService) {
        self.bluetooth = bluetooth
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 4
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    /// Opens the hotspot for live video (`live == true`) or media sync.
    func open(live: Bool) async throws -> GlassesHotspotLink {
        let profile = EyeVueMediaProfile.forProject(bluetooth.deviceInfo.project)
        let log = GlassesLog.shared
        log.add("wifi: open \(live ? "live" : "media"), project \(bluetooth.deviceInfo.project ?? "?"), base \(profile.baseIP)")
        let ssid: String
        switch await bluetooth.startHotspot(live: live) {
        case let .ssid(name):
            ssid = name
        case .refused:
            log.add("wifi: glasses refused (battery low or busy)")
            throw GlassesWiFiError.refused
        case .noAnswer:
            // HW-04 on the owner's CY03: no SSID frame arrives. The hotspot
            // may still be up — if the phone is already on it, carry on;
            // otherwise ask the user to join it by hand (name unknown).
            if await reach(profile: profile, live: live, attempts: 3) {
                log.add("wifi: no SSID reply, but glasses reachable — already joined")
                return GlassesHotspotLink(ssid: "", profile: profile)
            }
            log.add("wifi: no SSID reply and glasses not reachable → manual join")
            throw GlassesWiFiError.joinFailed(ssid: "")
        case .notConnected:
            throw GlassesWiFiError.notConnected
        }

        do {
            try await join(ssid: ssid)
            log.add("wifi: joined «\(ssid)»")
        } catch {
            // No Hotspot Configuration entitlement (free signing) or the
            // join was declined: maybe the user already joined by hand.
            log.add("wifi: system join failed: \(error)")
            if await reach(profile: profile, live: live, attempts: 3) {
                return GlassesHotspotLink(ssid: ssid, profile: profile)
            }
            throw GlassesWiFiError.joinFailed(ssid: ssid)
        }

        guard await reach(profile: profile, live: live, attempts: 20) else {
            log.add("wifi: joined but glasses did not answer at \(profile.baseIP)")
            close()
            throw GlassesWiFiError.unreachable
        }
        return GlassesHotspotLink(ssid: ssid, profile: profile)
    }

    /// Ends Wi-Fi mode on the glasses and leaves their network.
    func close() {
        bluetooth.endHotspot()
        if let ssid = joinedSSID {
            NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
            joinedSSID = nil
        }
    }

    // MARK: - Internals

    private func join(ssid: String) async throws {
        let configuration = NEHotspotConfiguration(ssid: ssid,
                                                   passphrase: EyeVueMediaProfile.hotspotPassword,
                                                   isWEP: false)
        configuration.joinOnce = true
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NEHotspotConfigurationManager.shared.apply(configuration) { error in
                if let error = error as NSError?,
                   !(error.domain == NEHotspotConfigurationErrorDomain
                     && error.code == NEHotspotConfigurationError.alreadyAssociated.rawValue) {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        joinedSSID = ssid
    }

    /// Polls the glasses until they answer. T-series live mode has no HTTP
    /// check page, so the RTSP port itself is probed.
    private func reach(profile: EyeVueMediaProfile, live: Bool, attempts: Int) async -> Bool {
        if live && profile.liveTriggerURL == nil {
            for _ in 0..<attempts {
                if await Self.probeTCP(host: profile.baseIP, port: 554) {
                    GlassesLog.shared.add("wifi: RTSP port 554 open at \(profile.baseIP)")
                    return true
                }
                try? await Task.sleep(for: .seconds(1))
            }
            GlassesLog.shared.add("wifi: RTSP port 554 closed at \(profile.baseIP) (\(attempts) tries)")
            return false
        }
        let url = live ? (profile.liveTriggerURL ?? profile.manifestURL) : profile.manifestURL
        for _ in 0..<attempts {
            if let (data, response) = try? await session.data(from: url),
               (response as? HTTPURLResponse)?.statusCode == 200 {
                let body = String(decoding: data.prefix(256), as: UTF8.self)
                // A home router on the same address answers with HTML.
                if !body.lowercased().contains("<html") {
                    GlassesLog.shared.add("wifi: \(url.absoluteString) answered (\(data.count) B)")
                    return true
                }
                GlassesLog.shared.add("wifi: \(url.absoluteString) is a web page, not the glasses")
            }
            try? await Task.sleep(for: .seconds(1))
        }
        GlassesLog.shared.add("wifi: no answer from \(url.absoluteString) (\(attempts) tries)")
        return false
    }

    /// True when a TCP connection to host:port opens within ~2 s.
    static func probeTCP(host: String, port: UInt16) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let result: Bool = await withCheckedContinuation { continuation in
            let gate = ProbeGate()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: gate.finish(true, continuation)
                case .failed, .cancelled: gate.finish(false, continuation)
                default: break
                }
            }
            connection.start(queue: .global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                gate.finish(false, continuation)
            }
        }
        connection.cancel()
        return result
    }

    /// Downloads one file from the glasses while the hotspot is open.
    func download(_ url: URL) async -> Data? {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                GlassesLog.shared.add("wifi: GET \(url.lastPathComponent) → HTTP \(status)")
                return nil
            }
            return data
        } catch {
            GlassesLog.shared.add("wifi: GET \(url.lastPathComponent) failed: \(error.localizedDescription)")
            return nil
        }
    }
}

/// Resumes a probe continuation exactly once (callbacks race the timeout).
private final class ProbeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func finish(_ value: Bool, _ continuation: CheckedContinuation<Bool, Never>) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        continuation.resume(returning: value)
    }
}
