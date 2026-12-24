# ai-scout-personal

**AI Scout** — personal iOS app (iPhone 14) that pairs with CY03 smart glasses
to spot underpriced resale items at flea markets, second-hand shops and
antique stores, and estimates potential profit.

This is a private personal tool, not a commercial SaaS product.

- Product spec: [`docs/SPEC.md`](docs/SPEC.md) (EN) / [`docs/SPEC.ru.md`](docs/SPEC.ru.md) (RU)
- Phase 1 hardware research (CY03 interfaces, EyeVue protocol, RTSP): [`docs/RESEARCH-CY03.md`](docs/RESEARCH-CY03.md)
- Task board: [`docs/TASKS.md`](docs/TASKS.md)
- iOS app (Phase 2 foundation scaffold): [`ios/`](ios/) — generated with XcodeGen, see [`ios/README.md`](ios/README.md)

Working rules: [`AGENTS.md`](AGENTS.md). Storage is local-only (no accounts, no
cloud sync); paid cloud usage is capped at €5/month. The Xcode project file is
never committed — regenerate it with `xcodegen generate` inside `ios/`.

## CI (manual)

`.github/workflows/ios.yml` compiles the app and runs the unit tests on a
macOS runner. It is **manual only** (no push trigger) to save free-tier macOS
minutes: trigger it from the GitHub **Actions** tab → "iOS CI (manual)" →
**Run workflow**.
