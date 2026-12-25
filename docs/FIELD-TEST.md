# AI Scout — Phase 8 Field Test Protocol

> SPEC §13 requires real flea-market testing for the MVP. Run this only
> after the IMPORTANT block and the hardware checks in
> [TEST-PLAN.md](TEST-PLAN.md) pass.

## Before you go

- [ ] Phone and glasses charged to 100 %; a power bank for the phone.
- [ ] Settings: thresholds as wanted, budget €5, «Гибридный» AI mode if an
      OpenAI key is set, capture source chosen (try both on separate days).
- [ ] eBay keys (and BrickLink keys if you look for LEGO) entered; one test
      lookup done at home (API-01/02).
- [ ] Mobile data on (lookups use cellular while the phone is on the
      glasses' Wi-Fi).
- [ ] Note in this file: date, market, weather/light, capture source.

## On site (60–90 minutes)

1. Start a session: «Сканирование» on, phone in a pocket, walk normally.
2. Every time you hear an announcement, write down in the table below what
   was said and whether it was right.
3. At least 10 times, stop at a stall and say/press «проанализируй» on an
   item you find interesting yourself (manual check of what it missed).
4. When you buy something, say «цена N» right after the announcement.
5. «пропусти» for false alarms — they must not come back in this session.

## Record

| # | Time | What was said | Real item | Correct ID? | Price plausible? | Bought (€) | Notes |
|---|---|---|---|---|---|---|---|
| 1 | | | | | | | |
| 2 | | | | | | | |
| 3 | | | | | | | |

## After the visit

- Battery: phone ___ % → ___ %, glasses ___ % → ___ %.
- Dashboard: budget spent this session ___ €.
- Counts from «Находки»: observations ___, announced ___, correct ___,
  false alarms ___, missed items (from step 3) ___.
- Annoyances: repeats, too-long phrases, late announcements, lag.
- For each bought item, later record the real sale price → checks D-12
  (asking → sale factor) and D-14 (fees).

## What to change based on the results

| Symptom | Where to adjust |
|---|---|
| Too many announcements | raise «Уведомлять при прибыли выше»; D-20/D-21 |
| Missed good items | add brands/keywords to `TextAnalyzer` (D-07); lower blur threshold (`ImageQuality.usableThreshold`) |
| Wrong prices | check marketplace, count and price range in the detail screen; D-11/D-12/D-29 |
| Budget used too fast | D-15 value threshold, D-21 |
| Phone too hot / battery drain | switch capture source to «Фото по Bluetooth» (D-04) |
| Labels unreadable | use «Видеопоток» or «Забрать фото с очков» after the visit |

MVP is done when SPEC §13 items are all ticked, including this test.
