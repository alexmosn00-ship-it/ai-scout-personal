# AI Scout — Persistent Task List

> Maintained by the ORCHESTRATOR. Keep status up to date as work progresses.

## Phase 1 — CY03 hardware feasibility

- [x] Research CY03 smart-glasses interfaces (Bluetooth, photo capture/sync, video, audio).
- [x] Determine whether a continuous third-party video stream is available.
- [x] Document actual available interfaces and integration approach.

> **Result (see docs/RESEARCH-CY03.md):**
> CY03 = white-label AI camera glasses (FCC ID 2BOOX-CY03, Dongguan Chengxing). Composite device: Classic BT BR/EDR + Wi-Fi. Control via reverse-engineered BLE "EyeVue" protocol; media sync over Wi-Fi HTTP; audio A2DP/HFP.
> **Continuous video stream EXISTS — RTSP H.264 (1600×1200) over Wi-Fi, NOT BLE, NOT AVCaptureDevice.** iOS needs an RTSP client (MobileVLCKit/FFmpeg). Streaming occupies phone Wi-Fi → run local-only during streaming. BLE "AI photo" is only ~320×180. Reference impl: CyanBridge (Apache-2.0).

## Phase 2 — Native iOS application foundation

- [x] Create Xcode project scaffold (SwiftUI lifecycle, iPhone 14 target, iOS 17 via XcodeGen).
- [x] Establish module/folder structure and app entry point.
- [x] SwiftData data models (Observation, Identification, PriceEstimate, Session, AppSettings).
- [x] Four screen skeletons (TabView): Dashboard, Live Scanning, Discoveries, Settings.
- [x] Settings: notification thresholds (§8), API budget (§9), AI mode, voice, marketplace prefs, device connection.
- [x] CoreBluetooth connection manager stub + CY03 device-status state.
- [x] Persist settings/thresholds locally.
- [x] Unit tests for models and threshold/ROI logic (8 test files, logic-only).
- [ ] On-device checklist (user hardware): confirm P2P live mode + hotspot/cellular coexistence on the actual CY03.

> **Architecture decision (see docs/RESEARCH-CY03.md §5):** P2P live mode + three-layer decision pipeline (local instant / pointwise cellular / batched). RTSP client = MobileVLCKit (added when the capture pipeline is built; not part of the foundation scaffold).
>
> **Reviewer verdict: Approve.** Follow-ups carried forward:
> - **Phase 3:** `DataCleanup` must also delete cached image FILES (now only DB rows) before real image capture ships (§11 privacy).
> - **Phase 6:** confirm intended behavior that ROI > 100% promotes items within the €5–15 band (currently `.highPriority`).
> - **(nice-to-have)** store-reset fallback instead of `fatalError` on corrupted SwiftData store (`AppEnvironment`).
> - Build is Mac-only (no Xcode here): run `brew install xcodegen && cd ios && xcodegen generate && open AIScout.xcodeproj`.

## Phase 3 — Local image processing

- [ ] (pending)

## Phase 4 — Product identification

- [ ] (pending)

## Phase 5 — Marketplace price research

- [ ] (pending)

## Phase 6 — Profit calculation

- [ ] (pending)

## Phase 7 — Voice notifications

- [ ] (pending)

## Phase 8 — Real-world testing

- [ ] (pending)
