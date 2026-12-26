# AI Scout — Deferred Test Plan

> All code for Phases 3–8 was written on Windows **without compiling or
> running anything**. Every check below was deferred and *assumed to pass*
> while building. Run them in order: the **IMPORTANT** block first, because
> everything else depends on it.
>
> Result column: ☐ not run · ◐ partly checked · ✅ pass · ❌ fail (write what happened).

## IMPORTANT — run first

| ID | Check | How | Result |
|---|---|---|---|
| **T-00** | **The project compiles** (app + tests) | GitHub → Actions → "iOS CI (manual)" → Run workflow, or on a Mac: `cd ios && xcodegen generate && xcodebuild test -scheme AIScout -destination 'platform=iOS Simulator,name=iPhone 14'` | ☐ |
| **T-01** | **All unit tests pass** (old 52 + the new ones below) | same run | ✅ 2026-12-26: 156/156 after running Vision CPU-only in the simulator (2 pipeline tests had failed) |
| **T-02** | App launches on the simulator, all four tabs open, Settings → «Ключи API» saves and re-shows values | Xcode → Run | ✅ 2026-12-26 on the owner's iPhone 14 (iOS 27.2.1) |
| **T-03** | Photo picker path end-to-end: «Проверка распознавания» → photo of a LEGO box / product with barcode → observation appears in «Находки», detail screen opens | simulator | ✅ 2026-12-26 on iPhone. Bug found: the picked photo was re-ingested and re-announced every time the tab reappeared (`.task(id:)`), fixed — re-check once |

Likely compile issues to look at first if T-00 fails: Swift concurrency
isolation (`@MainActor` on `ImageCapturing`, `MarketplaceClient`,
`OpportunityPipeline`), SwiftData `#Predicate` on `isPricePending`, and the
`AVAudioApplication` API (iOS 17).

## Unit tests (written, never run)

| File | Covers |
|---|---|
| `GlassesProtocolTests.swift` | EyeVue datagrams/CRC/decoder, battery/SSID/project/device-info parsers, AA15 photo assembler, media manifests (JSON/XML), RTSP head/SDP/RTP, H.264 FU-A/STAP-A |
| `IdentificationAndPricingTests.swift` | GTIN checksum, price tags, model codes, LEGO set numbers, confidence ladder, cloud reply parsing, eBay/BrickLink parsing, OAuth1 (RFC 5849 vector), aggregation/outliers, risk, costs, budget, query building |
| `VoiceTests.swift` | Russian command parser (incl. number words), announcer rules/text, pipeline smoke tests (manual capture answers, save/pause commands) |
| `LocalizationTests.swift` | + every pipeline/voice/category/risk key resolves, format placeholders intact |
| Updated | `BluetoothServiceTests` (removed `liveCaptureActive`), `ModelsRoundTripTests` (BrickLink default on, D-13 potential-profit rule) |

## Hardware — CY03 glasses (needs the real device)

The protocol is ported from a reverse-engineered open-source app for the
same glasses family; none of it is confirmed on **your** unit.

| ID | Check | Expected | Result |
|---|---|---|---|
| **HW-01** ⚠ | Settings → «Подключить»: glasses found and connected | connection state shows connected, battery %, model (e.g. TK8), firmware shown. If not found: note the BLE name the glasses advertise (D-25) | ☐ |
| **HW-02** ⚠ | Battery refresh and media count | numbers match the official app | ☐ |
| **HW-03** ⚠ | «Проанализировать сейчас» without the stream (BLE AI photo) | small photo arrives within 8 s, observation created | ☐ |
| **HW-04** ⚠ | «Включить видеопоток» | glasses start Wi-Fi; after joining (D-03) the «Выключить видеопоток» button appears and the capture indicator turns on | ❌ 2026-12-26: «noSSID» — no SSID reply from the glasses. Now falls back to manual join + glasses log; re-test |
| **HW-05** ⚠ | Internet while joined to the glasses' Wi-Fi | eBay lookups still work over cellular, or are marked «отложен» and complete after stopping the stream (D-01/D-32) | ☐ |
| **HW-06** ⚠ | «Забрать фото с очков» | new photos downloaded once (second sync gets 0) and analysed | ❌ 2026-12-26: runs to the end, «0 photos» (errors were swallowed). Now reports the reason + logs the file list; re-test |
| **HW-07** ⚠ | Glasses buttons/touch while scanning | play/pause → analyse, next → save, previous → repeat (D-18). Note what each gesture actually does | ☐ blocked by HW-04 (scanning showed the live-video error; glasses made shutter sounds = BLE photo fallback) |
| **HW-08** ⚠ | Locked phone, 30 min scanning | app keeps capturing and speaking; note battery drop of phone and glasses (D-05) | ☐ |
| **HW-09** | Speech through the glasses' speakers | Russian voice, understandable outdoors | ✅ 2026-12-26: Russian voice from the glasses |
| **HW-10** | Push-to-talk: «проанализируй», «сохрани», «цена пятнадцать», «пауза» | each works; transcript shown under the button | ✅ 2026-12-26 (iPhone mic) |
| **HW-11** | Glasses battery ≤ 20 % | Wi-Fi refused → app falls back to BLE photos, no crash | ☐ |
| **HW-12** | «Фото в полном качестве (на очки)» | photo appears in the glasses' memory (picked up by HW-06) | ✅ 2026-12-26: photo appears on the glasses |

## APIs (needs keys; each costs nothing or < €0.01)

| ID | Check | Expected | Result |
|---|---|---|---|
| **API-01** | eBay keys entered → item with barcode or "Canon AE-1" text | price «по объявлениям», 3+ comparables, marketplace eBay | ☐ |
| **API-02** | BrickLink keys → LEGO box with a set number | price «по продажам» (sold), marketplace BrickLink | ☐ |
| **API-03** ⚠ | OpenAI key → «Проверить через облако» on an unclear item | identification becomes «облачная проверка»; Dashboard budget increases by ~€0.001. **Check model name and prices on openai.com** (D-10) | ☐ |
| **API-04** | Set budget to €0 → cloud check | refused, «Бюджет исчерпан» on Dashboard | ☐ |
| **API-05** | Airplane mode → capture item with barcode | «поиск цены отложен»; after airplane mode off → price appears and is announced | ☐ |
| **API-06** ⚠ | OpenAI key, «Источник цен» = «Только OpenAI» (or combined without eBay keys) → item with a clear name | price «оценка, не подтверждено», marketplace OpenAI, voice says «оценка ИИ»; Dashboard spend +≈€0.013; compare with the OpenAI usage page (D-33) | ☐ |
| **API-07** | Combined mode with eBay keys → unclear branded item | identification «облачная проверка», then price from eBay (not OpenAI) | ☐ |

## Field test

See [FIELD-TEST.md](FIELD-TEST.md) — Phase 8, the last MVP criterion.
