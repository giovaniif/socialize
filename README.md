<p align="center">
  <img src="docs/images/banner.jpg" alt="Socialize — Social media without the doomscroll" width="100%" />
</p>

<p align="center">
  <img src="docs/images/logo.png" alt="Socialize Logo" width="110" style="border-radius: 24px;" />
</p>

<h1 align="center">Socialize</h1>

<p align="center">
  <strong>Make Instagram and X useful again — zero Reels, zero Explore, zero algorithmic "For You" feeds.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-17%2B%20%7C%20iOS%2026%20Liquid%20Glass-4F46E5?style=flat-square&logo=apple" alt="iOS 17+" />
  <img src="https://img.shields.io/badge/Swift-5.9%20%2B%20SwiftUI-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5.9" />
  <img src="https://img.shields.io/badge/Filters-On--Device-16A34A?style=flat-square" alt="On-device filters" />
  <img src="https://img.shields.io/badge/License-MIT-64748B?style=flat-square" alt="MIT License" />
</p>

---

## Why Socialize?

Social networks are still how we keep up with real friends — Stories, photos, and Direct Messages — yet the official apps bury those features under endless short-form video traps and algorithmic rage-bait feeds.

**Socialize** is a native SwiftUI + WebKit iOS client that strips out the addictive loops while keeping everything actually useful:

| Feature | Instagram in Socialize | X in Socialize |
| :--- | :--- | :--- |
| **Chronological Feed** | Forced `Following` feed (`?variant=following`) with integrated **Stories** tray | Auto-locks `/home` to the **Following** tab and hides **For You** |
| **Short-Form & Explore Blocked** | Blocks `/reels`, `/reel/*`, `/explore`, `/discover`, and profile Reels tabs | Blocks `/explore`, `/i/trends`, `/i/grok`, `/i/premium`, and **Who to Follow** |
| **Ads & Suggestions Stripped** | Hides Suggested Posts, non-followed cards, Sponsored posts & "Open in App" traps | Hides Promoted / Ad tweets & app-download banners |
| **Direct Messages** | Full inbox & threads (auto-hides bottom pill inside chats) | Full DMs inbox & threads (auto-hides bottom pill inside chats) |
| **Smart DM Notifications** | On-device alerts for real text, voice notes, photos & Story replies — **Reels silenced** | On-device alerts for unread real DMs |
| **Profile** | Auto-detects your `@username` with Reels tab stripped | Auto-detects your `@handle` cleanly |

---

## Highlights

- Tap the platform icon beside **Feed**, **DMs** and **Profile** to switch between Instagram and X or open **Controls**.
- Each tab keeps its page and scroll position. Returning to a loaded tab resumes where you left off. Tap the selected tab again to return to its start.
- In **Controls → X → Reposts per person**, choose **All**, **None**, **Top 1** (default) or **Top 2**. For each new batch in Following, Socialize ranks reposts from the same account using likes, replies, reposts and age. It keeps the remaining posts in chronological order. Pull to refresh after changing the limit.
- Instagram Stories scroll with the Following feed. Swipe horizontally across the tray to browse stories.
- **Home Screen App Icons & iOS Shortcuts**: Uninstall the official Instagram and X apps completely. Socialize registers native `AppIntents` (`Open Instagram`, `Open X`, `Open Instagram DMs`, `Open X DMs`) and saves crisp 1024×1024 Instagram & X icons to your Photos in one tap so you can put familiar launchers right on your Home Screen.
- Filters run on your device. Sign-in and inbox checks connect directly to the services you use. See the [privacy policy](PRIVACY.md).

## Controls on iPhone

<p align="center">
  <img src="docs/appstore-screenshots/build-3/01-instagram.jpg" alt="Instagram feed filters" width="30%" />
  <img src="docs/appstore-screenshots/build-3/02-x.jpg" alt="X repost limits" width="30%" />
  <img src="docs/appstore-screenshots/build-3/03-notifications.jpg" alt="Message alert settings" width="30%" />
</p>

---

## Architecture

Socialize uses a **3-layer defense-in-depth engine** per platform:

```
Socialize/
├── App/
│   ├── SocializeApp.swift           # App entry point, scene lifecycle & socialize:// deep links
│   └── SocializeShortcuts.swift     # Native AppIntents (Open Instagram, Open X, DMs)
├── Core/
│   ├── SocialTab.swift              # Platform & tab models
│   ├── FilterSettings.swift         # Live persisted filter toggles & blocked counters
│   ├── DMNotificationFilter.swift   # Pure Instagram & X inbox parser (silences Reels)
│   ├── DMNotificationManager.swift  # On-device UNUserNotificationCenter + BGAppRefreshTask
│   └── HomeScreenIconGenerator.swift# 1024×1024 vector launcher icon renderer & Photos saver
├── Platforms/
│   ├── Instagram/
│   │   ├── InstagramURLPolicy.swift # Native WKNavigationDelegate route blocker
│   │   ├── InstagramFilter.js       # SPA history guard + resilient CSS/DOM purifier
│   │   └── InstagramScriptLoader.swift
│   └── X/
│       ├── XURLPolicy.swift         # Native WKNavigationDelegate route blocker
│       ├── XFilter.js               # Auto-Following enforcer + Explore/Grok/Ad stripper
│       └── XScriptLoader.swift
└── UI/
    ├── ContentView.swift            # Split Liquid Glass bottom bar & platform switcher
    ├── UnifiedFeedView.swift        # UIKit host for Stories and Following
    ├── InstagramWebViewStore.swift  # Instagram session, tab state and live filter settings
    ├── XWebViewStore.swift          # X authentication and persistent tab navigation
    └── SettingsView.swift           # Controls, Smart DM Notifications & Home Screen icons
```

---

## Getting Started

### Requirements
- macOS with Xcode 16+ (Xcode 26/27 recommended for native iOS 26 Liquid Glass)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- iOS 17.0+ iPhone

### Build & Run
```bash
git clone https://github.com/giovaniif/socialize.git
cd socialize
xcodegen generate
open Socialize.xcodeproj
```

1. Select the **Socialize** target → **Signing & Capabilities** → choose your Apple Developer Team.
2. Select your iPhone and press **⌘R**.

### Run Unit Tests
```bash
xcodebuild test \
  -project Socialize.xcodeproj \
  -scheme Socialize \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

---

## Deep Links

Socialize supports `socialize://` URLs (great for Shortcuts and automations):

- `socialize://instagram` · `socialize://instagram/dms` · `socialize://instagram/profile`
- `socialize://x` · `socialize://x/dms` · `socialize://x/profile`

---

## License

MIT © 2026 [Giovani Farias](https://github.com/giovaniif)
