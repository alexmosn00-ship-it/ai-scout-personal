import AVFoundation
import Foundation
import MediaPlayer
import Speech

/// Voice output seam (SPEC §7). All spoken text is Russian (AGENTS.md).
@MainActor
protocol SpeechSynthesizing: AnyObject {
    func speak(_ text: String)
    func stop()
}

/// Native iOS speech (`AVSpeechSynthesizer`, ru-RU), no cloud voice
/// (SPEC §7 "avoid permanent cloud voice sessions").
///
/// Audio goes wherever iOS routes media — to the CY03 speakers when they
/// are connected as a Bluetooth A2DP headset (research §4.3); no custom
/// protocol is needed. Other audio is ducked while speaking.
@MainActor
final class TTSService: SpeechSynthesizing {
    private let synthesizer = AVSpeechSynthesizer()
    var isEnabled = true

    func speak(_ text: String) {
        guard isEnabled, !text.isEmpty else { return }
        AudioSessionManager.shared.activateForSpeech()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}

/// One place that owns the shared `AVAudioSession` configuration.
///
/// - Speech output: `.playback` + `.spokenAudio`, ducking others; A2DP
///   output to the glasses is automatic.
/// - Listening (push-to-talk): `.playAndRecord` with `.allowBluetoothA2DP`
///   so output stays on the glasses while the PHONE microphone records
///   (HFP would drop output quality — DECISIONS D-17).
/// - Background keep-alive: a silent looping engine keeps the app running
///   with the screen locked while scanning (DECISIONS D-05).
@MainActor
final class AudioSessionManager {
    static let shared = AudioSessionManager()

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var keepAliveRunning = false

    func activateForSpeech() {
        let session = AVAudioSession.sharedInstance()
        guard session.category != .playAndRecord else { return } // listening: keep
        try? session.setCategory(.playback, mode: .spokenAudio,
                                 options: [.duckOthers, .mixWithOthers])
        try? session.setActive(true)
    }

    func activateForListening() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default,
                                 options: [.allowBluetoothA2DP, .defaultToSpeaker, .duckOthers])
        try? session.setActive(true)
    }

    func endListening() {
        activateForSpeechCategoryReset()
    }

    private func activateForSpeechCategoryReset() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
        try? session.setActive(true)
    }

    /// Plays silence in a loop so iOS keeps the app alive in background
    /// (UIBackgroundModes: audio). Only while scanning.
    func startKeepAlive() {
        guard !keepAliveRunning else { return }
        activateForSpeech()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return }
        buffer.frameLength = 44_100 // one second of zeros
        if engine.attachedNodes.contains(player) == false {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
        }
        engine.mainMixerNode.outputVolume = 0
        do {
            try engine.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            player.play()
            keepAliveRunning = true
        } catch {
            keepAliveRunning = false
        }
    }

    func stopKeepAlive() {
        guard keepAliveRunning else { return }
        player.stop()
        engine.stop()
        keepAliveRunning = false
    }
}

/// Push-to-talk Russian speech recognition (SPEC §7 voice commands).
/// On-device recognition is required when the OS supports it for ru-RU,
/// so no audio leaves the phone.
@MainActor
final class VoiceCommandListener: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var lastTranscript = ""

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var onCommand: ((VoiceCommand?) -> Void)?
    private var stopWork: DispatchWorkItem?

    /// Asks for microphone + speech permission (first use).
    static func requestPermissions() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        let microphone = await AVAudioApplication.requestRecordPermission()
        return speech && microphone
    }

    /// Listens for up to `seconds`, then reports the parsed command (nil
    /// when nothing matched).
    func listen(seconds: TimeInterval = 4, onCommand: @escaping (VoiceCommand?) -> Void) {
        guard !isListening, let recognizer, recognizer.isAvailable else {
            onCommand(nil)
            return
        }
        self.onCommand = onCommand
        AudioSessionManager.shared.activateForListening()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            finish()
            return
        }
        isListening = true
        lastTranscript = ""
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    self.lastTranscript = result.bestTranscription.formattedString
                    if VoiceCommandParser.parse(self.lastTranscript) != nil || result.isFinal {
                        self.finish()
                    }
                } else if error != nil {
                    self.finish()
                }
            }
        }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.finish() }
        }
        stopWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func finish() {
        guard isListening || onCommand != nil else { return }
        stopWork?.cancel()
        stopWork = nil
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        isListening = false
        AudioSessionManager.shared.endListening()
        let callback = onCommand
        onCommand = nil
        callback?(VoiceCommandParser.parse(lastTranscript))
    }
}

/// Maps the glasses' Bluetooth media buttons (AVRCP play/pause/next/
/// previous — the touch panel on most CY03 units) to app commands
/// (DECISIONS D-18). Works while the app owns "now playing", which the
/// scanning keep-alive provides.
@MainActor
final class RemoteButtonHandler {
    private var targets: [(MPRemoteCommand, Any)] = []

    func activate(_ handler: @escaping (VoiceCommand) -> Void) {
        deactivate()
        let center = MPRemoteCommandCenter.shared()
        let mapping: [(MPRemoteCommand, VoiceCommand)] = [
            (center.togglePlayPauseCommand, .analyze),
            (center.playCommand, .analyze),
            (center.pauseCommand, .analyze),
            (center.nextTrackCommand, .save),
            (center.previousTrackCommand, .repeatLast),
        ]
        for (command, action) in mapping {
            command.isEnabled = true
            let target = command.addTarget { _ -> MPRemoteCommandHandlerStatus in
                Task { @MainActor in handler(action) }
                return .success
            }
            targets.append((command, target))
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: "AI Scout",
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
        ]
    }

    func deactivate() {
        for (command, target) in targets {
            command.removeTarget(target)
        }
        targets.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
