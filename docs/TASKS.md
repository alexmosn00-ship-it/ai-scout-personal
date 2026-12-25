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
> - ~~**Phase 3:** `DataCleanup` must also delete cached image FILES (now only DB rows) before real image capture ships (§11 privacy).~~ Done in Phase 3 (`ImageCache.removeAll()`).
> - **Phase 6:** confirm intended behavior that ROI > 100% promotes items within the €5–15 band (currently `.highPriority`).
> - **(nice-to-have)** store-reset fallback instead of `fatalError` on corrupted SwiftData store (`AppEnvironment`).
> - Build is Mac-only (no Xcode here): run `brew install xcodegen && cd ios && xcodegen generate && open AIScout.xcodeproj`.
>
> **Status: DONE.** Builds and runs on Mac (Xcode), 52/52 tests pass. On-device P2P checklist deferred to CY03 hardware testing.

## Phase 3 - Local image processing (current)

- [x] Vision OCR (`VNRecognizeTextRequest`) - read labels, price tags, printed text. (`.accurate`, ru-RU + en-US filtered against `supportedRecognitionLanguages()`.)
- [x] Vision barcode detection (`VNDetectBarcodesRequest`) - read barcodes / QR codes. (EAN-13/8, UPC-E, Code 128/39, QR, DataMatrix in one Vision pass with OCR.)
- [x] Image-quality filter - variance of Laplacian (`ImageQuality.usableThreshold`), blurry frames skip recognition.
- [x] Duplicate detection (perceptual hash) - aHash 8×8 + Hamming distance (`PerceptualHash`); applying it to live capture dedup lands with CY03 capture wiring.
- [x] `LocalImageProcessor` wired to the `ImageCapturing` seam: `AppEnvironment.ingest(_:)` runs decode → quality gate → OCR/barcodes → aHash → `FrameFilter` (blurry / duplicate / no-signal) → kept frames become a `ProductObservation` (OCR text, barcode payloads, hash, cached image). The Scanning toggle drives a periodic capture loop (every 2 s); the photo-picker dev hook uses the same path as a manual capture.
- [x] Live-capture dedup: `DuplicateFilter` (last 30 kept hashes, reset per session) applies to automatic sources; manual captures are always kept unless blurry.
- [x] Cached images (SPEC §11): `ImageCache` in Application Support, excluded from backup, file-protected, EXIF stripped by JPEG re-encode; only kept frames are written. `DataCleanup` now also deletes all cached image files (closes the Phase 2 reviewer follow-up).
- [x] Capture indicator reads `ImageCapturing.isContinuousCaptureAvailable` (still OFF — no CY03 source yet).
- [x] Unit tests: OCR/barcode result formatting + duplicate-hash logic (+ blur gate, + localization keys, + frame filter, + image cache, + ingest pipeline and scan loop).
- [ ] Build + run tests on macOS (manual CI workflow) — code authored on Windows, not compiled yet.
- [ ] CY03 frame source behind `ImageCapturing` (EyeVue BLE protocol, RTSP via MobileVLCKit, Wi-Fi photo sync) — moved to its own hardware track: needs the physical glasses to verify.

> **Status note:** algorithm layer done (code authored on Windows; build/tests must run on macOS via `xcodegen generate` + `xcodebuild test`, or the manual CI workflow). Manual verification path: Live Scanning → «Проверка распознавания» → pick a photo from the library (works on the simulator; Vision needs no hardware). No CY03/hardware assumptions made.

> **Scope note:** Core ML classification is deferred to Phase 4 (product identification). Phase 3 = Vision OCR/barcode + filtering + dedup, no model download required.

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
