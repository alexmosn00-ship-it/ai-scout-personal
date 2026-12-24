# AI Scout — Personal iOS Application

## Technical Specification (MVP)

- **Version:** 1.1
- **Project type:** Personal-use application
- **Target device:** iPhone 14
- **Hardware:** CY03 Smart Glasses
- **Primary language:** English for code and documentation; Russian for user-facing voice responses.

> Russian translation: [SPEC.ru.md](SPEC.ru.md)

---

## 1. Project Overview

AI Scout is a personal AI-powered shopping and resale assistant designed to identify potentially undervalued products in physical marketplaces, flea markets, second-hand shops and antique stores.

The application connects to CY03 smart glasses and uses their camera to inspect products while the user walks around.

Its primary objective is to identify products that can potentially be purchased below their market value and resold profitably.

The application must operate primarily on the user's iPhone, using local processing whenever possible and cloud AI only when necessary.

This is a private personal application, not a commercial SaaS product.

## 2. Hardware Configuration

### Primary device

- Apple iPhone 14.
- A15 Bionic.
- 6 GB RAM.
- iOS-compatible native application.

### Smart glasses

- CY03 Smart Glasses.
- Camera access.
- Bluetooth connectivity.
- Wi-Fi media synchronization.
- Audio output through built-in speakers.

### Hardware integration requirements

Investigate and implement:

- CY03 Bluetooth connectivity.
- Photo capture and synchronization.
- Video recording and retrieval.
- Available third-party camera interfaces.
- Audio playback through the glasses.
- Device connection status.

**IMPORTANT:** Do not assume CY03 exposes a continuous third-party video stream.

First implement and test the actual available interfaces.

If continuous capture is unavailable, implement the best available alternative using automatic photo synchronization or periodic capture.

The application must clearly indicate whether continuous camera access is actually active.

## 3. System Architecture

The architecture must be local-first.

### iOS Application

Technology:

- Swift.
- SwiftUI.
- CoreBluetooth.
- AVFoundation where supported.
- Apple Vision.
- Core ML.
- SwiftData or SQLite.

Responsibilities:

- Connect to CY03.
- Receive images.
- Manage image processing.
- Run local recognition.
- Communicate with cloud APIs.
- Play voice notifications.
- Store product observations and history.
- Manage API spending.

### Local AI Engine

Use:

- Apple Vision for OCR and barcode recognition.
- Core ML for lightweight image classification.
- Optional lightweight local vision-language models if compatible with iPhone 14.

The application must not depend on a large local model.

### Optional Backend

A lightweight Python FastAPI service may be introduced if necessary for:

- Secure API proxying.
- Marketplace integrations.
- Complex AI orchestration.
- External search requests.

Do not create a permanent backend infrastructure unless technically required.

Prefer local execution.

### Database

Use local SQLite or SwiftData.

Store:

- Product observations.
- Product identifications.
- Price estimates.
- Marketplace references.
- Purchase prices.
- Potential profit.
- User decisions.
- Session history.

No user accounts or cloud synchronization are required.

## 4. AI Processing Pipeline

The system uses three processing levels.

### Level 1: Local Filtering

Process images on the iPhone.

Tasks:

- Detect potential products.
- Read labels and product codes.
- Recognize barcodes.
- Filter irrelevant images.
- Detect duplicate observations.

### Level 2: Product Identification

Identify:

- Product category.
- Brand.
- Product name.
- Model.
- SKU or serial number when visible.
- Approximate age.
- Condition.
- Completeness.

### Level 3: Cloud Verification

Cloud AI is optional.

Use OpenAI API when:

- Product identification confidence is insufficient.
- The object may be particularly valuable.
- Multiple similar models need comparison.
- Additional visual reasoning is required.

Claude API is optional and should not be required for the MVP.

All cloud calls must respect the monthly budget.

## 5. Marketplace and Price Engine

The system must support different product categories.

Initial integrations to investigate:

- eBay.
- BrickLink.
- Cardmarket.
- Other relevant public marketplace APIs.

The application should search for comparable products and estimate resale value.

Distinguish between:

- Active listing prices.
- Historical sold prices.
- Estimated market value.

Never represent asking prices as confirmed transaction prices.

If reliable sold-price information is unavailable, explicitly mark the estimate as uncertain.

## 6. Profit Calculation

Calculate:

```
Profit = Expected resale price
       - Purchase price
       - Marketplace fees
       - Shipping
       - Other costs

ROI = (Profit / Purchase price) × 100
```

Every opportunity must contain:

- Product identification.
- Identification confidence.
- Expected resale price.
- Purchase price, if known.
- Estimated expenses.
- Potential net profit.
- ROI.
- Price evidence.
- Risk assessment.
- Recommendation.

## 7. Voice Assistant

Voice interaction is a primary feature.

Use native iOS text-to-speech initially.

The assistant must support:

- Spoken notifications.
- Short product descriptions.
- Purchase recommendations.
- Requests for closer inspection.
- Voice commands to analyze a product.
- Voice commands to ignore or save a product.

Example:

> "Potentially interesting item detected.
> This appears to be a vintage Nintendo console.
> Please inspect its condition and accessories."

The application should route audio to CY03 when the device supports the required Bluetooth audio profile.

Avoid permanent cloud voice sessions.

## 8. Opportunity Detection

Implement configurable thresholds.

Initial defaults:

- Estimated net profit below €5: ignore.
- Estimated net profit €5–15: low priority.
- Estimated net profit above €15: notify.
- ROI above 100%: high priority.
- Uncertain identification: request closer inspection.

Avoid duplicate notifications for the same product.

The user must be able to override automatic recommendations.

## 9. API Budget

Maximum target: €5/month.

Implement:

- API usage tracking.
- Request deduplication.
- Response caching.
- Monthly spending limit.
- Local-only fallback.

When the budget is exhausted, disable paid cloud calls automatically.

Use local processing and native iOS speech synthesis whenever possible.

API keys must not be hardcoded into source code or committed to Git.

## 10. User Interface

The application should have four primary screens.

### Dashboard

- CY03 connection status.
- Camera processing status.
- Current session.
- Number of detected objects.
- Number of opportunities.
- API budget usage.

### Live Scanning

- Current camera image, if available.
- Recognition status.
- Recent detections.
- Pause/resume controls.
- Manual capture button.

### Discoveries

- Product image.
- Product identification.
- Estimated resale value.
- Potential profit.
- Confidence score.
- Recommendation.

### Settings

- API budget.
- AI processing mode.
- Notification thresholds.
- Voice settings.
- Marketplace preferences.
- Device connection.

## 11. Privacy and Storage

All observations should remain on the iPhone by default.

Do not implement:

- User accounts.
- Public profiles.
- Multi-user functionality.
- Cloud photo galleries.
- Public sharing.
- Analytics tracking.

Avoid unnecessary storage of photographs containing identifiable bystanders.

Provide controls to delete session history and cached images.

## 12. Development Priorities

1. Phase 1: CY03 hardware feasibility.
2. Phase 2: Native iOS application foundation.
3. Phase 3: Local image processing.
4. Phase 4: Product identification.
5. Phase 5: Marketplace price research.
6. Phase 6: Profit calculation.
7. Phase 7: Voice notifications.
8. Phase 8: Real-world testing.

The application must remain functional without paid AI services.

## 13. Definition of Done

The MVP is complete when:

1. iPhone 14 can connect to CY03.
2. The application can automatically obtain images through a verified supported method.
3. Local processing can identify potential products.
4. The application can retrieve or estimate market prices.
5. Potential profit can be calculated.
6. The user receives spoken notifications.
7. Observations are stored locally.
8. Paid API usage cannot exceed the configured budget.
9. The application can operate in local-only mode.
10. The system has been tested in a real flea market environment.

## 14. Development Philosophy

This is a personal tool, not a commercial product.

Prioritize:

- Simplicity.
- Reliability.
- Low operating costs.
- Battery efficiency.
- Fast response.
- Local processing.
- Minimal infrastructure.

Avoid unnecessary abstraction, microservices, complex deployment pipelines and enterprise architecture.
