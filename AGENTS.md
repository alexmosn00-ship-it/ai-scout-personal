# AGENTS.md — Project Instructions

> Read this file before making any changes. It defines how work on this project must be done.

## What this project is

**AI Scout** is a personal iOS application (iPhone 14) that connects to **CY03 smart glasses** and uses their camera to detect potentially undervalued products at flea markets, second-hand shops and antique stores. It estimates resale value and calculates potential profit.

It is a **private personal tool**, not a commercial SaaS product.

Full specification: [`docs/SPEC.md`](docs/SPEC.md) (English) / [`docs/SPEC.ru.md`](docs/SPEC.ru.md) (Russian).

## Mandatory working rules

1. **Do NOT write the whole application at once.** Work strictly phase by phase (see "Development phases" below). Start with Phase 1.
2. **Research CY03 first.** Before building any camera/streaming feature, investigate what interfaces the CY03 smart glasses actually expose. Do not assume a continuous third-party video stream exists — the spec explicitly forbids that assumption. Verify Bluetooth connectivity, photo capture/sync, video retrieval, and audio playback, then implement only what is actually available.
3. **Local-first.** Prefer on-device processing (Apple Vision, Core ML, native iOS TTS). Use cloud AI (OpenAI, optional Claude) only when necessary.
4. **Never commit secrets.** API keys and credentials must not be hardcoded or added to Git. Use `.gitignore`d config (see `.gitignore`). The monthly cloud budget is a hard cap of **€5/month**.
5. **Keep it simple.** Avoid unnecessary abstraction, microservices, complex deployment pipelines and enterprise architecture. Do not create a backend unless it is technically required.

## Tech stack

- **Language:** Swift, SwiftUI
- **Hardware:** CoreBluetooth (CY03), AVFoundation (where supported)
- **AI:** Apple Vision (OCR / barcodes), Core ML (lightweight classification), optional lightweight VLM
- **Storage:** SwiftData or SQLite (local only; no accounts, no cloud sync)
- **Optional backend:** Python FastAPI, only if technically required

## Language conventions

- **Code, comments and documentation:** English.
- **User-facing voice responses:** Russian.

## Development phases (work in this order)

1. **Phase 1 — CY03 hardware feasibility** (do this first, before app code).
2. Phase 2 — Native iOS application foundation.
3. Phase 3 — Local image processing.
4. Phase 4 — Product identification.
5. Phase 5 — Marketplace price research (eBay, BrickLink, Cardmarket, others).
6. Phase 6 — Profit calculation.
7. Phase 7 — Voice notifications.
8. Phase 8 — Real-world testing.

## Key constraints to respect

- The app must remain functional without any paid AI services (local-only mode).
- Clearly indicate whether continuous camera access is actually active; if continuous capture is unavailable, use automatic photo sync or periodic capture.
- Distinguish active listing prices vs. historical sold prices vs. estimated value. Never present asking prices as confirmed transaction prices; mark uncertain estimates explicitly.
- Default opportunity thresholds: net profit < €5 ignore; €5–15 low priority; > €15 notify; ROI > 100% high priority; uncertain identification → request closer inspection. Avoid duplicate notifications; allow user override.
- Keep observations on-device by default; avoid storing photos of identifiable bystanders; provide controls to delete history and cached images.

## Definition of Done (MVP)

The MVP is complete when all ten criteria in `docs/SPEC.md` §13 are met, including real flea-market testing.
