# AI Scout — Decision Log (forks to review)

> Every fork the implementation hit while building Phases 3–8 without the
> owner available. Each entry records the question, the option chosen and
> why, the alternatives, and **where to change it** if you decide otherwise.
>
> Status legend: **OPEN** — chosen by the implementer, waiting for your
> review · **CONFIRMED** — reviewed by you · **CHANGED** — you picked another
> option (note which).
>
> Entries marked ⚠ depend on hardware/API facts that are not verified yet —
> see docs/TEST-PLAN.md.

## Summary

> 2026-12-25: the owner kept every choice not marked otherwise (CONFIRMED).
> D-17 and D-18 are still under discussion; D-10 answered below.

| ID | Area | Question (short) | Chosen | Status |
|---|---|---|---|---|
| D-01 ⚠ | CY03 | iPhone network mode for live video | Glasses' own hotspot (AP) | CONFIRMED |
| D-02 | CY03 | How to decode the RTSP stream | Own RTSP client + VideoToolbox | CONFIRMED |
| D-03 ⚠ | CY03 | Joining the glasses' Wi-Fi | Manual join (no paid Apple account) | CONFIRMED |
| D-04 | CY03 | Default capture source | Live stream; BLE photo as fallback | CONFIRMED |
| D-05 ⚠ | App | Keep scanning with the phone locked | Background audio + BLE modes, silent keep-alive | CONFIRMED |
| D-06 | CY03 | Which video frames to analyse | Keyframes (IDR) only | CONFIRMED |
| D-07 | Phase 4 | Local text understanding | Rule-based brand/keyword/regex lists | CONFIRMED |
| D-08 | Phase 4 | Local image model | Built-in `VNClassifyImageRequest` | CONFIRMED |
| D-09 | Phase 4 | Confidence values | Fixed ladder (0.85 / 0.75 / 0.45 / ≤0.35) | CONFIRMED |
| D-10 ⚠ | Phase 4 | Cloud model and its prices | `gpt-4.1-mini`, €0.40 / €1.60 per 1M tokens, photo ≤ 768 px | CONFIRMED |
| D-11 | Phase 5 | eBay data source | Browse API, active listings, EBAY_DE | CONFIRMED |
| D-12 | Phase 5 | Asking price → expected sale price | × 0.85 | CONFIRMED |
| D-13 | Phase 6 | Purchase price usually unknown | Judge on potential profit; say "worth buying up to …" | CONFIRMED |
| D-14 | Phase 6 | Fee/shipping defaults | eBay 0 % (private seller), BrickLink 6 %, shipping €4.50 | CHANGED |
| D-15 | Phase 4 | When to re-check a confident item in the cloud | Expected resale ≥ €100 | CONFIRMED |
| D-16 | Phase 5 | BrickLink on by default? | Yes (needs keys to do anything) | CONFIRMED |
| D-17 ⚠ | Phase 7 | Which microphone for voice commands | iPhone mic, push-to-talk | OPEN |
| D-18 ⚠ | Phase 7 | Glasses buttons | Play/pause = analyse, next = save, previous = repeat | OPEN |
| D-19 | Phase 7 | What is spoken | Only notify / high priority / inspect closer | CONFIRMED |
| D-20 | Phase 7 | "Inspect closer" spam | Only for items hinting at value, max once per 30 s | CONFIRMED |
| D-21 | Phase 4 | Which uncertain items go to the cloud | Brand, barcode or valuable category, or manual capture | CONFIRMED |
| D-22 | Phase 5 | Cardmarket | Not implemented (API needs approval) | CONFIRMED |
| D-23 | Phase 6 | ROI > 100 % but profit only €5–15 | High priority | CONFIRMED |
| D-24 | Phase 4 | Optional Claude API | Not integrated (OpenAI only) | CONFIRMED |
| D-25 ⚠ | CY03 | Which BLE device is "the glasses" | Name prefix list + remembered device | CONFIRMED |
| D-26 | Phase 5 | What gets a price lookup | Only specific identities (set no., barcode, brand) | CONFIRMED |
| D-27 | Phase 4 | Reuse of cloud answers | Same scene (hash distance ≤ 6) reuses the earlier answer | CONFIRMED |
| D-28 | Phase 5 | Price cache lifetime | 7 days | CONFIRMED |
| D-29 | Phase 5 | Foreign-currency listings | Ignored (EUR only) | CONFIRMED |
| D-30 | Phase 6 | Profit margin behind "worth buying up to" | The notify threshold (€15) | CONFIRMED |
| D-31 | Phase 7 | Manual "analyse" with a boring result | Always answer by voice | CONFIRMED |
| D-32 | Phase 5 | Lookups while on the glasses' Wi-Fi | Defer and retry automatically | CONFIRMED |
| D-33 | Phase 5 | Price source | Switchable: eBay/BrickLink only, OpenAI web search only, or combined (default) | CHOSEN BY OWNER |

---

## CY03 hardware and capture

### D-01 ⚠ Network mode for live video — glasses' hotspot (AP)
- **Question.** RESEARCH-CY03 §5 planned "P2P live mode" so the phone keeps
  its normal internet. Which mode should the app use?
- **Chosen.** The glasses' own access point: the app asks the glasses (BLE
  `0x67 0x30`) to start their hotspot, joins it, and reads RTSP from it.
- **Why.** iPhones cannot use Wi-Fi Direct/P2P groups from a third-party
  app, so the P2P plan from the research is not possible on iOS.
- **Consequence.** While the stream runs, the iPhone's Wi-Fi is on the
  glasses' network. Internet traffic should go over cellular (iOS usually
  does this for a Wi-Fi network without internet), but this is **not
  verified** (TEST-PLAN HW-05). If it fails, lookups are deferred (D-32).
- **Alternatives.** BLE photos only (no Wi-Fi at all; ~320×180 px).
- **Change in.** `EyeVueMediaProfile.forProject`, `GlassesWiFi.open`,
  `GlassesCaptureService.startLive`.

### D-02 RTSP decoding — own client + VideoToolbox
- **Question.** Add MobileVLCKit/FFmpeg (as the research suggested) or
  write a minimal RTSP client?
- **Chosen.** A small own client (`RTSPLiveStream`, `RTSPSupport`):
  DESCRIBE/SETUP (TCP interleaved)/PLAY, RTP → H.264 (RFC 6184),
  decoded with VideoToolbox.
- **Why.** No large third-party binary (MobileVLCKit ~100 MB, LGPL), no
  package manager in the build, and we only need a still now and then.
- **Risk.** If the glasses' RTSP server is unusual (e.g. UDP only), the
  client must be extended. TEST-PLAN HW-04.
- **Alternatives.** MobileVLCKit via SPM/CocoaPods; FFmpeg-kit.
- **Change in.** `ios/AIScout/Services/Glasses/RTSPLiveStream.swift`.

### D-03 ⚠ Joining the glasses' Wi-Fi
- **Question.** How does the phone join the glasses' hotspot?
- **Chosen.** By default **manually**: the app shows the SSID and the
  password (`12345678`), the user joins in iOS Settings and taps
  «Повторить»; the app detects the connection itself. In-app joining
  (`NEHotspotConfiguration`) is written but its entitlement is commented
  out in `project.yml`, because free (Personal Team) signing does not offer
  the Hotspot Configuration capability.
- **Alternatives.** With a paid Apple Developer account: uncomment the
  `entitlements:` block in `ios/project.yml` → one-tap join.
- **Owner's answer (CONFIRMED).** No paid Apple Developer account → manual
  join stays; the entitlement stays commented out. Consequences of free
  signing: install via Xcode with a free Apple ID ("Personal Team"); the app
  must be re-installed from Xcode every 7 days; background modes, Bluetooth,
  microphone and Keychain work normally.
- **Change in.** `ios/project.yml` (entitlements block), `GlassesWiFi.join`.

### D-04 Default capture source — live stream
- **Chosen.** `CaptureMode.liveStream` (1600×1200 frames, readable labels);
  if the stream is not running, each capture falls back to a BLE photo.
- **Alternatives.** BLE photo by default (less battery and no Wi-Fi juggling,
  but small text is unreadable).
- **Change in.** Settings → «Захват с очков», default in
  `AppSettings.captureModeRaw`.

### D-05 ⚠ Scanning with the phone locked
- **Question.** At a flea market the phone is in a pocket. How does the app
  keep running?
- **Chosen.** `UIBackgroundModes` = `bluetooth-central` + `audio`; while
  scanning, a silent audio engine keeps the app alive and speech is
  played through the glasses (A2DP).
- **Risk.** Apple may reject such an app on the App Store — irrelevant for a
  personal build. Battery use to be measured (TEST-PLAN HW-08).
- **Alternatives.** Foreground only (screen on, phone in hand).
- **Change in.** `ios/project.yml`, `AudioSessionManager.startKeepAlive`.

### D-06 Keyframes only
- **Chosen.** Only IDR frames are decoded (one every 1–2 s on typical
  cameras); P-frames are dropped.
- **Why.** Much simpler and cheaper; the scan loop needs one frame per 2 s.
- **Risk.** If the glasses send keyframes rarely (e.g. every 10 s), the
  "frame" is old: frames older than 3 s are discarded and a BLE photo is
  taken instead (`GlassesCaptureService.maxFrameAge`).
- **Change in.** `H264KeyframeDecoder`.

### D-25 ⚠ Which BLE device is the glasses
- **Chosen.** Remembered device first; otherwise names starting with
  `CY0`, `EYEVUE`, `HEYCYAN`, `AG19`, `M89`, `E09` or advertising `AA12`.
- **Risk.** Your unit may advertise another name. TEST-PLAN HW-01.
- **Change in.** `BluetoothService.isGlasses(name:advertisedServices:)`.

## Identification (Phase 4)

### D-07 Rule-based text understanding
- **Chosen.** Brand list (~110 brands), keyword list, regexes for model
  codes, LEGO set numbers, price tags and GTIN checksums.
- **Why.** Free, offline, instant, explainable. Easy to extend.
- **Alternatives.** On-device LLM (heavy), cloud for every item (budget).
- **Change in.** `TextAnalyzer.brands` / `keywords` — add your own niches.

### D-08 Built-in image classifier
- **Chosen.** Apple's `VNClassifyImageRequest` (≈1,300 generic labels, ships
  with iOS) — only to guess the **category**; it never names a product.
- **Alternatives.** A custom Core ML model (needs training data).
- **Change in.** `LocalIdentifier.classify`, `category(forLabel:)`.

### D-09 Confidence ladder
- **Chosen.** Barcode (valid GTIN) 0.85 · LEGO set number 0.85 · brand +
  model code 0.75 · brand only 0.45 · image label only ≤ 0.35. The SPEC
  threshold for "uncertain" stays 0.6.
- **Change in.** `LocalIdentifier` constants.

### D-10 ⚠ Cloud model and prices
- **Chosen.** OpenAI `gpt-4.1-mini`, JSON reply. Budget accounting uses
  €0.40 / €1.60 per 1M input/output tokens (OpenAI lists the same numbers in
  USD, so the EUR figures are slightly conservative).
- **Image cost (verified 2026-12-25 on developers.openai.com).**
  `gpt-4.1-mini` bills images per 32 px patch × 1.62; `detail: low` does
  not reduce it. A full-size photo (2048 px after OpenAI's own scaling) ≈
  5,000 tokens ≈ €0.0025 per call. The original "85 tokens" assumption was
  wrong.
- **Owner's answer (CONFIRMED + changed).** Downscale the photo to ≤ 768 px
  before sending (≤ 934 image tokens) → ≈ €0.0007 per call. Text on the item
  still arrives in full via the on-device OCR hint. Pre-call worst case
  raised to 2,000 in / 400 out tokens (≈ €0.0014); an undecodable photo is
  never sent full-size.
- **Expected spend.** Only value-hinting or manual items go to the cloud and
  the same scene is reused: ~20–60 calls per market visit → about
  €0.05–0.20 per month at 4 visits; the €5 cap is ~7,000 calls.
- **Risk.** Model names and prices change — check on openai.com
  (TEST-PLAN API-03). Both are editable in Settings → «Облачная модель».
- **Change in.** `CloudVerifier.maxImageDimension`,
  `worstCaseInputTokens`; model/prices in Settings or `AppSettings`.

### D-15 Cloud re-check for valuable items
- **Chosen.** A confident local identification is re-checked in the cloud
  when the expected resale is ≥ €100 (SPEC §4 "particularly valuable").
- **Change in.** Settings → «Перепроверять в облаке дороже».

### D-21 Which uncertain items go to the cloud
- **Question.** The SPEC says "send to cloud when local is uncertain". At a
  flea market almost every frame is uncertain — that would burn the budget
  on random tables.
- **Chosen.** Only when the uncertain item has a hint of value: a known
  brand, a barcode, or a category that resells well (LEGO, cards, games,
  cameras, watches, audio, instruments, jewelry, fashion), **or** when you
  deliberately asked ("проанализируй" / button).
- **Change in.** `OpportunityPipeline.isPotentiallyInteresting`,
  `valuableCategories`.

### D-24 Claude API
- **Chosen.** Not integrated; OpenAI only (SPEC calls Claude optional).
- **Change in.** Add a second verifier next to `CloudVerifier`.

### D-27 Reuse of cloud answers
- **Chosen.** If a cloud answer exists for a frame whose perceptual hash is
  within distance 6, it is reused (no new spend).
- **Change in.** `OpportunityPipeline.cloudReuseMaxDistance`.

## Prices (Phase 5)

### D-11 eBay source
- **Chosen.** Browse API (free with an eBay developer key), **active
  fixed-price listings** on EBAY_DE. Sold prices (Marketplace Insights API)
  are restricted by eBay to approved partners.
- **Consequence.** eBay-only estimates are always marked "по объявлениям"
  (asking prices) and get higher risk — SPEC §5.
- **Change in.** Settings → «Комиссии и доставка» (marketplace ID),
  `EbayClient`.

### D-12 Asking → sale factor
- **Chosen.** Median asking price × 0.85.
- **Change in.** `PriceAggregator.askingToSaleFactor`.

### D-16 BrickLink default
- **Chosen.** Enabled by default (it gives **sold** prices for LEGO); it
  does nothing until its four keys are entered.
- **Change in.** `AppSettings` init.

### D-22 Cardmarket
- **Chosen.** Not implemented: its API is granted only to approved
  applications. Trading cards are searched on eBay. The toggle is shown
  disabled.
- **Alternatives.** Apply for API access, then add a `MarketplaceClient`.

### D-26 What gets a price lookup
- **Chosen.** Only identities specific enough to search: LEGO set number,
  barcode, brand (+ model/headline), or a cloud answer. An image label alone
  ("camera") is not searched.
- **Change in.** `OpportunityPipeline.price`.

### D-28 Price cache — 7 days
- **Change in.** `PriceEngine.cacheLifetime`.

### D-29 Foreign currency
- **Chosen.** Only EUR comparables are used (no exchange-rate service).
- **Change in.** `PriceAggregator.aggregate(currency:)`.

### D-32 Lookups while on the glasses' Wi-Fi / offline
- **Chosen.** Connectivity errors mark the item «поиск цены отложен»; it is
  retried automatically when the network returns, when scanning stops and
  after a photo sync. The spoken announcement then comes late.
- **Change in.** `PriceEngine.isConnectivity`, `OpportunityPipeline.retryPending`.

### D-33 Price source (owner request, 2026-12-26)
- **Why.** The eBay developer account was still under review, so there were no
  prices at all. Items scanned without any price source now wait
  («поиск цены отложен») and are priced when keys are saved.
- **Modes** (Настройки → Маркетплейсы → «Источник цен»):
  - *Только eBay/BrickLink*: free marketplace APIs only.
  - *Только OpenAI*: OpenAI Responses API with the built-in `web_search`
    tool, location DE, at most 2 searches per lookup.
  - *Комбинированный* (default): OpenAI first identifies every item that hints
    at value and has no barcode/LEGO set number (so eBay gets a precise
    query), then eBay/BrickLink price it for free. Only if they have no keys
    or find nothing does OpenAI search the web. Offline → deferred, no spend.
    Without an OpenAI key (or in «Только локально») it behaves like
    *Только eBay/BrickLink*.
- **Labelling.** Web-search prices are always «оценка, не подтверждено»
  (`.estimatedValue`), marketplace «OpenAI», higher risk, and the voice adds
  «Цена — оценка ИИ по интернету». Listing prices the model found are still
  discounted × 0.85 (D-12).
- **Cost.** $10 / 1,000 searches + 8,000 input tokens per search for
  gpt-4.1-mini (OpenAI pricing page, 2026-12) ≈ €0.013 per lookup; worst case
  (2 searches) ≈ €0.03 is checked against the €5 cap before every call. The
  real cost is recorded as `openai.websearch`. Results are cached 7 days.
  The combined mode's extra identification calls cost ≈ €0.0007 each (D-10).
- **Risk.** JSON output is requested in the prompt (structured-output mode with
  web search is not confirmed), parsed leniently. Whether `usage.input_tokens`
  already contains the 8,000-token block is unverified; if it does, the
  ledger over-counts (safe side). Check on the OpenAI usage page (API-06).
- **Change in.** `PriceSourceMode`, `AIPriceSearch`, `PriceEngine.research(_:mode:)`,
  `OpportunityPipeline.wantsCloudIdentification`,
  `AppSettings.openAIWebSearchPricePerCallEUR`.

## Profit (Phase 6)

### D-13 Unknown purchase price
- **Question.** SPEC §6 needs the purchase price for net profit, but at a
  stall it is usually unknown.
- **Chosen.** Without a price the item is judged on **potential profit**
  (resale − fees − shipping, as if bought for €0) and the app says
  "выгодно брать до X €". A price tag read by OCR, «цена 15» by voice or the
  field in the detail screen switch to real net profit and ROI.
- **Change in.** `ProductObservation.updateRecommendation`.

### D-14 Fee defaults
- **Originally chosen.** eBay 11 % + €0.35 per sale (business-seller rate).
- **Owner's answer (CHANGED).** The owner sells on eBay.de as a private
  person → eBay defaults are now 0 % and €0 per sale. BrickLink 6 %,
  Cardmarket 5 %, shipping paid by you €4.50, other €0 are unchanged.
  If you ever register as a business seller, set ~11 % + €0.35 again.
- **Change in.** Settings → «Комиссии и доставка».

### D-23 ROI > 100 % inside the €5–15 band
- **Chosen.** Stays **high priority** (as implemented in Phase 2). Example:
  bought €4, net profit €9 → spoken as a top find.
- **Alternative.** Require profit > €15 for high priority.
- **Change in.** `OpportunityEvaluator.evaluate`.

### D-30 Margin behind "worth buying up to"
- **Chosen.** Leaves the notify threshold (default €15) as profit.
- **Change in.** callers of `maxPurchasePrice(targetProfit:)`.

## Voice (Phase 7)

### D-17 ⚠ Microphone
- **Chosen.** Push-to-talk on the iPhone (button in «Сканирование»),
  on-device Russian recognition, 4 s window. Speech output stays on the
  glasses (A2DP). Using the glasses' mic would switch Bluetooth to the
  low-quality HFP profile.
- **Change in.** `VoiceCommandListener`, `AudioSessionManager`.

### D-18 ⚠ Glasses buttons
- **Chosen.** The glasses' media buttons/touch (AVRCP): play/pause →
  «проанализируй», next track → «сохрани», previous → «повтори».
  Active only while scanning.
- **Risk.** Which gestures the CY03 maps to AVRCP is unknown (TEST-PLAN HW-07).
- **Change in.** `RemoteButtonHandler.activate`.

### D-19 What is spoken
- **Chosen.** Notify, high priority and "inspect closer". Low priority and
  ignore are silent (visible in «Находки»). Each product is spoken once per
  session; «пропусти» silences it for the session.
- **Change in.** `Announcer.shouldSpeak`.

### D-20 "Inspect closer" rate limit
- **Chosen.** Spoken only for items that hint at value (D-21) and at most
  once per 30 s (manual captures always).
- **Change in.** `OpportunityPipeline.inspectCloserMinInterval`.

### D-31 Manual analysis always answers
- **Chosen.** After «проанализируй» you always hear something: the find,
  "не выгодно, продаётся за X", "похоже на X, цену найти не удалось" or "не
  удалось определить".
- **Change in.** `OpportunityPipeline.speakManualFallback`.
