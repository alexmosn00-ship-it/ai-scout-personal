import Foundation

/// Voice output seam (Phase 7). All spoken text must be Russian (AGENTS.md);
/// spec examples map to keys in Localizable.strings when implemented.
protocol SpeechSynthesizing: AnyObject {
    func speak(_ text: String)
    func stop()
}

/// Phase 2 stub. Phase 7 plan: native iOS `AVSpeechSynthesizer` with a ru-RU
/// voice, routed to the CY03 over classic Bluetooth A2DP/HFP — no custom
/// protocol needed (docs/RESEARCH-CY03.md §4.3).
final class TTSService: SpeechSynthesizing {
    func speak(_ text: String) {
        // TODO(Phase 7).
    }

    func stop() {
        // TODO(Phase 7).
    }
}
