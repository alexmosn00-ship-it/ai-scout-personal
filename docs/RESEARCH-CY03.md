# Phase 1 Research — CY03 Smart Glasses Feasibility

> Source: `researcher` subagent, read-only. Primary sources: FCC filings, reverse-engineered Eyevue protocol, open-source CyanBridge implementation.
> Keep this document updated as new evidence appears.

## 1. What the CY03 is

The **CY03** is a generic white-label "AI camera smart glasses" model name produced by many Shenzhen OEM/ODM factories — **not a single-vendor product**. There is no official vendor protocol documentation; everything developer-facing is reverse-engineered.

**Only verifiable certified unit:** FCC ID `2BOOX-CY03`, applicant **Dongguan Chengxing Electronic Technology Co., Ltd** (Dongguan, China). Series models CY05/CY08/CY09 share the same circuit. It is a composite device: **Classic Bluetooth BR/EDR + 2.4 GHz Wi-Fi 802.11b/g/n**.

- FCC record: https://fccid.io/2BOOX-CY03
- DSS (BT) report: https://fccid.io/m/5450587fe3816c21a9a8a53c77f6c25e2bbbc58635c548021a302075eb599b33.pdf
- DTS (Wi-Fi) report: https://fccid.io/m/e04b1057558ec78e1522ceeef1d87a562e38e5e17bab58c1fa1dedc4cb3461e6.pdf

**Chipset (B2B listing / community evidence, not in FCC filing):**
- Bluetooth SoC: JL7018 (Jieli)
- Camera/video chip: DH98562 (Novatek)
- Camera sensor: Sony IMX219 (marketing) — but reverse-engineered code recognizes OV13855 / IMX386; **sensor varies by build, verify your unit**.
- Battery 290 mAh, 4 GB onboard storage, 1080p video / 8 MP photo (marketing).

**Companion app:** EyeVue by Shenzhen Dahan Technology (App Store / Google Play `com.eyevue.glassapp`) — AI Q&A, translation, object recognition, media capture/sync.

**Protocol family:** "EyeVue" family — models CY02/CY03/AG19/M89-S.

## 2. Interface status

| Interface | Status | Notes |
|---|---|---|
| Classic BT BR/EDR (audio + calls) | CONFIRMED | GFSK / π/4-DQPSK / 8DPSK, 79 ch (FCC DSS) |
| BLE GATT control (custom protocol) | CONFIRMED (reverse-engineered) | frames `0xAB 0x55 …` out / `0xAC 0x55` in, 128-bit UUIDs |
| Remote photo capture ("AI photo") | CONFIRMED | BLE cmd → JPEG streamed over BLE; **~320×180 only** |
| Full-res photo (manual shutter) | CONFIRMED | cmd `22 30` saves onboard; sync later over Wi-Fi |
| Video recording (1080p) | CONFIRMED | button / BLE start-stop |
| Audio recording (Opus) | CONFIRMED | onboard, sync via Wi-Fi |
| **Continuous live camera stream** | **CONFIRMED** | **RTSP H.264 over Wi-Fi**, see §3 |
| Media sync | CONFIRMED | Wi-Fi HTTP server `/files/media.config` + `/files/<name>`; iOS uses `manifest.json` + `NEHotspotConfigurationManager` |
| Audio playback to glasses | CONFIRMED (functional) | A2DP + HFP via classic BT |
| Battery / media count / storage / Wi-Fi info / version | CONFIRMED | BLE commands |
| Official SDK / public docs | NOT AVAILABLE | vendor QCSDK proprietary, no public docs |
| Exact sensor / full-res photo size | UNKNOWN | varies per build |
| Live-preview resolution on this unit | UNKNOWN | 1600×1200 observed on E09 (T-series); CY03 reports project `TK8` |
| BLE vs classic SPP control link | UNKNOWN | code says BLE GATT; FCC certifies only classic BR/EDR + Wi-Fi |

## 3. Critical answer — continuous video stream

**YES, a continuous real-time stream exists — but it is RTSP (H.264) over Wi-Fi, NOT BLE/CoreBluetooth, and NOT an iOS `AVCaptureDevice`.**

- Start sequence (reverse-engineered): BLE `0x67` (live cmd, param `0x30`=AP / `0x31`=P2P) → glasses report Wi-Fi SSID → phone joins glasses hotspot (default password `12345678`) → HTTP live trigger → play RTSP stream.
- Stream: **continuous H.264 (+ optional AAC audio)**, RTP over TCP (RTSP-interleaved) or UDP; SPS/PPS in-band, IDR ~every 1.3 s. Observed **1600×1200**.
- References:
  - https://github.com/FerSaiyan/Alternative-HeyCyan-App-and-SDK (Apache-2.0)
  - `EYEVUE_LIVE_PREVIEW.md`, `LIVE_STREAM_INTEGRATION.md`, `WIFI_TRANSFER_ARCHITECTURE.md`, `EyevueProtocol.kt`, `EyevueLiveConnection.kt` in that repo
  - https://github.com/thetopham/manfred/blob/main/docs/hardware/eyevue-e09.md

### Practical caveats for AI Scout

1. **Streaming occupies the phone's Wi-Fi.** While joined to the glasses AP/P2P link, normal internet may be unavailable → cloud price lookups must be batched before/after streaming, or run local-only during streaming.
2. **iOS needs an RTSP client.** AVFoundation does not play RTSP natively. Use MobileVLCKit, FFmpeg, or a custom RTSP/RTP client to decode H.264 into `CVPixelBuffer` for Vision/Core ML.
3. **BLE "AI photo" is only ~320×180** — too low-res for reliable barcode/OCR. Use the live stream (1600×1200) or full-res photo sync for identification.

## 4. Recommended Phase 2 integration approach

1. **CoreBluetooth (BLE GATT)** for control — implement Eyevue frame protocol (`0xAB55…`/`0xAC55…`, CRC = `(cmd + Σpayload) & 0xFF`): connection state, battery, media counts, volume, version, photo/video/live/sync triggers.
2. **Two-tier capture:**
   - Primary/live: Wi-Fi RTSP (1600×1200) → decode (MobileVLCKit/FFmpeg) → `CVPixelBuffer` → Vision (OCR/barcode) + Core ML. Join glasses AP via `NEHotspotConfigurationManager`.
   - Fallback: periodic BLE "AI photo" (~320×180) for lightweight classification.
   - High-quality stills: button full-res photo → Wi-Fi HTTP sync (`/files/media.config` → `/files/<name>`).
3. **Audio output (TTS):** classic BT A2DP via standard iOS `AVAudioSession`/AVFoundation — no custom protocol.
4. **Status:** poll BLE battery/media commands.
5. **Caution:** protocol is reverse-engineered, varies per firmware (CY03 = `TK8`/T-series). Validate command bytes against the actual unit. Known JPEG padding bug: trailing `0x00` after `FF D9`.

## 5. Network topology & real-time decision architecture (DECISION)

The apparent conflict — "streaming occupies the phone's Wi-Fi, so no internet" — is resolved by two facts:

1. **The phone's internet does not have to come from Wi-Fi.** The iPhone 14 has cellular (LTE/5G). While Wi-Fi is occupied by the glasses, the phone can still reach the internet via cellular.
2. **The live command has two modes** (reverse-engineered `0x67`):
   - **AP (param 0x30):** glasses create the hotspot, phone joins it → phone Wi-Fi occupied, internet only via cellular (needs Wi-Fi Assist or explicit cellular fallback).
   - **P2P (param 0x31):** phone creates the hotspot, glasses join it → phone keeps full internet (cellular) while the glasses stream over the phone's local Wi-Fi. **This is the clean mode for AI Scout.**

> ⚠️ P2P-mode behavior and hotspot+cellular coexistence must be verified on the user's actual CY03 unit (Phase 1 already flagged this as "verify per-unit"). Add this to the Phase 2 on-device checklist.

### Three-layer decision pipeline

Decisions are not all made in real time over the network. Layers:

1. **Immediate — local (no network):** Vision (object detect, OCR, barcode) + Core ML classification + a **local price cache** of previously seen items. High-confidence match to a known-valuable item → notify instantly.
2. **Real-time — cellular (only when needed):** a cloud price lookup fires on a trigger ("not in cache" OR "potentially high-value / uncertain"), never per frame. Keeps the €5/month budget viable.
3. **Deferred — batched:** when the network is unavailable or to save cost, observations are queued and marketplace lookups run as a batch when connectivity returns; results feed the local cache.

### Rule

> Real-time ≠ cloud-in-real-time. **Detection and triage are always local and instant; price checking is pointwise via cellular (P2P mode) or batched**, with the local price cache as the first tier. Spec §8 thresholds (profit > €15 / ROI > 100% → high priority; uncertain → inspect closer) apply at any layer.

## 6. Licensing

- Vendor QCSDK / `glasses_sdk_*.aar`: proprietary, no public docs/license. Avoid depending on it.
- CyanBridge (main reference): **Apache-2.0** (https://github.com/FerSaiyan/Alternative-HeyCyan-App-and-SDK). Embeds third-party SDKs (e.g., GPL-3.0 MoYoung SDK) — keep separate if copied.
- Other references (all community/unofficial, no vendor guarantee):
  - https://github.com/sctg-development/ai-smart-glasses-e09
  - https://github.com/sctg-development/ai-smart-glasses-e09-reverse
  - https://github.com/thetopham/manfred
  - https://github.com/battlesbudz/jarvis-os/commit/91cb9e5ca1cc17defa4ba482f6d5f784db68f0c2

## Bottom line

The spec's caution is answerable in the affirmative: **the CY03 CAN stream continuous H.264 video, but only over Wi-Fi/RTSP (not BLE)**, at the cost of occupying the phone's Wi-Fi. Plan AI Scout around either:
- the Wi-Fi RTSP stream (local-only inference during streaming), or
- periodic low-res BLE photo capture,

with full-res photo sync over Wi-Fi when high-detail OCR/barcodes are required.
