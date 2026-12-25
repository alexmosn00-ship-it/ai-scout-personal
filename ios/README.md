# AI Scout — iOS application

Native SwiftUI app (personal tool, iPhone 14) that pairs with CY03 smart
glasses to spot underpriced resale items. This directory contains the
**Phase 2 foundation scaffold** plus the **Phase 3 on-device image
processing** layer: Vision OCR + barcode detection behind a blur gate, and
perceptual-hash duplicate detection — all local, no cloud, no model
downloads. A photo-picker dev hook on the Live Scanning screen exercises
it on the simulator (no CY03 hardware needed).

The CY03 capture pipeline (RTSP/BLE photo/Wi-Fi sync), Core ML product
identification, marketplace pricing and cloud AI are **deliberately not
implemented yet** — they arrive in Phases 4–7 (see
[`../docs/SPEC.md`](../docs/SPEC.md) §12 and
[`../docs/RESEARCH-CY03.md`](../docs/RESEARCH-CY03.md)).

## Requirements (macOS only)

- macOS with **Xcode 15+** (Swift 5.9+ toolchain). The project is generated,
  built and tested on a Mac only — the repo is currently authored from a
  Windows machine, so the code here is written to compile cleanly but has not
  been built in this environment.
- **XcodeGen**: `brew install xcodegen`

No Swift Package / CocoaPod dependencies yet. `MobileVLCKit` (RTSP client)
is introduced in Phase 3 when the capture pipeline is built.

## Generate, build, run

```bash
cd ios
xcodegen generate   # writes AIScout.xcodeproj and AIScout/Support/Info.plist
open AIScout.xcodeproj
```

In Xcode: scheme **AIScout**, destination **iPhone 14** (or any iPhone
simulator), ⌘R.

Command line:

```bash
xcodebuild -project AIScout.xcodeproj -scheme AIScout \
  -destination 'platform=iOS Simulator,name=iPhone 14' build

xcodebuild test -project AIScout.xcodeproj -scheme AIScout \
  -destination 'platform=iOS Simulator,name=iPhone 14'
```

### Real device (iPhone 14)

1. Xcode → target **AIScout** → *Signing & Capabilities* → select your
   personal team (bundle id placeholder: `com.personal.aiscout`).
2. Run. The first Bluetooth scan triggers the
   `NSBluetoothAlwaysUsageDescription` prompt (Russian).

## Never commit generated files

`AIScout.xcodeproj` is a **build artifact** of XcodeGen and is git-ignored
(`*.xcodeproj` in the repo `.gitignore`). Edit `project.yml`, then re-run
`xcodegen generate`. The generated `AIScout/Support/Info.plist` is
deterministic; committing it is harmless, but `xcodegen` rewrites it.

## Layout

```
ios/
├── project.yml                 # XcodeGen manifest (single source of truth)
├── AIScout/
│   ├── App/
│   │   ├── AIScoutApp.swift        # @main entry, model container wiring
│   │   ├── AppEnvironment.swift    # composition root: store, settings, session
│   │   └── RootTabView.swift       # 4-screen TabView (SPEC §10)
│   ├── Models/
│   │   ├── ProfitCalculator.swift      # SPEC §6 math, division-by-zero guard
│   │   ├── OpportunityEvaluator.swift  # SPEC §8 decision ladder + thresholds
│   │   ├── AppSettings.swift           # settings row (thresholds, budget, prefs)
│   │   ├── ProductObservation.swift    # detection event + decision snapshot
│   │   ├── ProductIdentification.swift # category/brand/model/SKU/confidence
│   │   ├── PriceEstimate.swift         # resale price + evidence kind + risk
│   │   ├── ScanSession.swift           # one scanning outing
│   │   ├── ImageProcessing.swift       # Level 1 results: OCR lines, barcodes
│   │   └── FrameFilter.swift           # keep/reject rules + duplicate window
│   ├── Views/
│   │   ├── DashboardView.swift        # connection, session, stats, budget
│   │   ├── LiveScanningView.swift     # scanning state + Phase 3 photo-picker dev hook
│   │   ├── DiscoveriesView.swift      # observations list with price/profit
│   │   ├── SettingsView.swift         # thresholds, budget, AI mode, device…
│   │   └── Components/RecommendationBadge.swift
│   ├── Services/
│   │   ├── LocalImageProcessor.swift  # Phase 3: blur gate + Vision OCR/barcodes + aHash
│   │   ├── BluetoothService.swift     # CoreBluetooth STUB + device state
│   │   ├── CaptureService.swift       # Phase 3+ seam (RTSP/BLE photo/Wi-Fi sync)
│   │   ├── PriceService.swift         # Phase 5 seam (eBay/BrickLink/Cardmarket)
│   │   └── TTSService.swift           # Phase 7 seam (ru-RU speech, A2DP)
│   ├── Utilities/
│   │   ├── L10n.swift                 # Russian strings helper + key mapping
│   │   ├── Fmt.swift                 # money/percent/time formatting (ru)
│   │   ├── ImageCache.swift           # on-device photo store (SPEC §11)
│   │   ├── ImageQuality.swift         # variance-of-Laplacian blur gate
│   │   ├── PerceptualHash.swift       # aHash + Hamming distance (dedup)
│   │   └── DataCleanup.swift          # delete history (SPEC §11)
│   └── Resources/ru.lproj/Localizable.strings   # ALL user-facing strings
└── AIScoutTests/                # logic-only unit tests (run on macOS)
    ├── ProfitCalculatorTests.swift
    ├── OpportunityEvaluatorTests.swift
    ├── ModelsRoundTripTests.swift
    ├── AppSettingsTests.swift
    ├── AppEnvironmentTests.swift
    ├── BluetoothServiceTests.swift
    ├── LocalizationTests.swift
    ├── FormattingTests.swift
    ├── PerceptualHashTests.swift       # aHash bits, distance, thresholds
    ├── ImageQualityTests.swift         # blur gate on synthetic images
    ├── LocalImageProcessorTests.swift  # result formatting + gate short-circuit
    ├── FrameFilterTests.swift          # keep/reject rules, duplicate window
    ├── ImageCacheTests.swift           # store / resolve / delete cached images
    └── SyntheticImages.swift           # deterministic test-image factory
```

## Design decisions (Phase 2)

1. **Deployment target iOS 17.0, not 16.0.** SwiftData — the storage layer the
   spec prefers — requires iOS 17, and the only target device (iPhone 14)
   runs iOS 17+. The model layer is isolated under `Models/`, so a port to
   Core Data/SQLite is contained if iOS 16 ever matters.
2. **Swift 5 language mode** (`SWIFT_VERSION 5.0`) built with the Swift 5.9+
   toolchain (Xcode 15+). `"5.9"` is not a valid `SWIFT_VERSION` value.
3. **Russian UI via a single strings file.** User-facing text is Russian
   (AGENTS.md); code and comments are English. All keys live in
   `Resources/ru.lproj/Localizable.strings`; the project's development
   language is `ru`, so the app shows Russian on any device language.
   `LocalizationTests` verifies key coverage; adding a new key requires
   adding the string in the same change.
4. **Spec thresholds encoded once and tested.** `OpportunityThresholds`
   (ignore < €5, low ≤ €15, high-priority ROI > 100 %, uncertain confidence
   < 0.6) and the €5/month budget live in `AppSettings`; the pure decision
   math (`ProfitCalculator`, `OpportunityEvaluator`) is unit-tested with
   boundary cases.
5. **Decision ladder interpretation (SPEC §8).** The rules are evaluated in
   this order: uncertain identification → *inspect closer*; profit < €5 →
   *ignore*; ROI > 100 % → *high priority* (the spec lists the ROI rule last,
   so it promotes anything above the ignore gate — the €5 gate stays hard);
   profit > €15 → *notify*; otherwise *low priority*.
6. **Honest placeholders.** The CoreBluetooth manager reports real system
   Bluetooth state but implements no CY03 protocol (TODO-marked, referencing
   the reverse-engineered EyeVue frames). Continuous capture is shown as OFF
   until the capture pipeline exists — the spec requires never implying a live stream exists.
   "Manual capture" records a real `ProductObservation` so the UI is wired to
   the data layer end-to-end.

## Design decisions (Phase 3 — local image processing)

1. **Quality gate before recognition (SPEC §4 Level 1).** Every frame is
   scored with the variance of the Laplacian on a grayscale downsample
   (longest side ≤ 256 px). Frames below `ImageQuality.usableThreshold`
   (60, on the 0–255 pixel scale — an empirical constant, to be validated
   against real CY03 captures in Phase 8) skip OCR/barcodes entirely and
   return `didRunRecognition == false`, so the UI can say "too blurry"
   honestly instead of showing empty results.
2. **One Vision pass.** `VNRecognizeTextRequest` (`.accurate`, ru-RU +
   en-US, confidence ≥ 0.5) and `VNDetectBarcodesRequest` (EAN-13/8,
   UPC-E, Code 128/39, QR, DataMatrix) run through a single
   `VNImageRequestHandler`. "ru-RU" needs the accurate recognizer
   (supported since iOS 16, revision 3); the processor still filters its
   language list against `supportedRecognitionLanguages()` because
   `perform()` throws on unsupported languages.
3. **aHash over pHash for dedup.** 8×8 mean-relative bits (64-bit hash) +
   Hamming distance with a named `likelyDuplicateMaxDistance` of 8: pure
   Swift, deterministic, brightness-tolerant, cheap per frame. Revisit pHash
   in Phase 8 only if field tests show false negatives.
4. **Processor is a `Sendable` stateless struct.** All pixel work (quality,
   hash, Vision) runs on a dedicated background serial queue behind
   `withCheckedThrowingContinuation`, so the public API is a nonisolated
   `async` function that never blocks the main actor. UIImage input maps
   EXIF orientation so Vision sees upright text.
5. **Photo-picker dev hook, not fake capture.** Live Scanning gains a
   clearly-labeled debug section (PhotosPicker → pipeline result: quality,
   OCR text, barcodes, hash). It exists because Vision works on the
   simulator; it is NOT the CY03 capture path, and the capture indicator
   stays OFF until that ships. Vision recognition itself is deliberately
   not unit-tested (flaky on tiny synthetic images) — only the pure logic
   (labels, joining, dedup, reading order, gate short-circuit) is covered.
6. **One ingest path for every source.** `AppEnvironment.ingest(_:)` is
   the single entry for frames from any `ImageCapturing` source and from
   the photo-picker hook (as `.manual`). `FrameFilter` decides keep vs.
   reject: blurry → always rejected; automatic sources are also rejected
   when they duplicate one of the last 30 kept frames (`DuplicateFilter`,
   reset per session) or carry no text and no barcode. Manual captures are
   deliberate, so they skip the duplicate/no-signal checks. Rejected frames
   leave nothing on disk.
7. **Image cache.** Kept frames are re-encoded to JPEG (drops EXIF/GPS) and
   written to `Application Support/ImageCache/<observation-id>.jpg`,
   excluded from backup and file-protected. The observation stores only the
   file name. "Delete all history" removes the DB rows first, then every
   cached file.
8. **Periodic capture loop.** Turning on Scanning starts a main-actor task
   that calls `captureStill()` every 2 s. With the current stub capture it
   receives nothing and idles; the capture indicator follows
   `isContinuousCaptureAvailable`, so it stays OFF until a real CY03
   source exists.

## Seams for later phases

| Module (file) | Protocol / type | Phase |
|---|---|---|
| `BluetoothService` — EyeVue GATT protocol, battery/media/version polling, photo/live triggers | `BluetoothService` (class; system BT state live, protocol TODO) | 3 |
| `CaptureService` — RTSP H.264 via MobileVLCKit (primary), BLE "AI photo" (fallback), full-res Wi-Fi sync | `ImageCapturing` + `CapturedImage` | 3 |
| `PriceService` — eBay / BrickLink / Cardmarket comparables, budget-capped, cached | `PriceEstimating` + `PriceQuery`/`PriceComparable` | 5 |
| `TTSService` — ru-RU speech, routed to CY03 over A2DP (no custom protocol) | `SpeechSynthesizing` | 7 |

Architecture context: P2P live mode (phone hotspot + cellular) and the
three-layer decision pipeline (local instant / pointwise cellular / batched)
are decided in `../docs/RESEARCH-CY03.md` §5. The scaffold anticipates those
boundaries (`CaptureService`, `PriceService`, `PriceEstimate.evidenceKind`,
`AppSettings.aiMode`) without implementing the pipeline.

## On-device checklist (when hardware work starts)

From Phase 1 research — run against the actual CY03 unit:

- [ ] Verify P2P live mode (BLE `0x67 0x31`): phone hotspot + cellular
      internet while the glasses stream; confirm hotspot/cellular
      coexistence on this unit.
- [ ] Read the vendor 128-bit BLE service/characteristic UUIDs off the unit.
- [ ] Validate Eyevue command bytes (CY03 reports project `TK8`/T-series;
      firmware varies).
- [ ] Known JPEG quirk: trailing `0x00` bytes after `FF D9` on BLE photo
      transfer.

## Tests

Logic-only, no UI automation: profit/ROI math (with the division-by-zero
guard), the §8 threshold ladder including exact boundaries, SwiftData model
round-trips and cascade deletes against an in-memory store, settings
defaults + persistence across contexts, history deletion, Bluetooth
system-state mapping, Russian string coverage, and the ru-EUR formatters.
Phase 3 adds: aHash determinism/bit semantics/Hamming thresholds, the blur
gate on in-memory synthetic images (solid vs checkerboard/noise, exact
Laplacian variance), barcode/OCR result formatting, and the quality-gate
short-circuit. Test images are generated in code (`SyntheticImages`) — no
bundled assets, no real-world OCR fixtures (Vision execution is exercised
manually via the photo-picker hook instead).

Run with ⌘U in Xcode or the `xcodebuild test` command above — **on macOS**
(this repo is currently authored on Windows, which has no Xcode).
