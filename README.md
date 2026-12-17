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

**Socialize** is a SwiftUI browser with local filters for Instagram and X. Tap **Browse the web** to open any HTTPS page in a temporary session without signing in. Hide images or videos from the page menu. Closing the browser leaves your social tabs in place.

| Feature | Instagram in Socialize | X in Socialize |
| :--- | :--- | :--- |
| **Chronological Feed** | Forced `Following` feed (`?variant=following`) with integrated **Stories** tray | Auto-locks `/home` to the **Following** tab and hides **For You** |
| **Short-Form & Explore Blocked** | Blocks `/reels`, `/reel/*`, `/explore`, `/discover`, and profile Reels tabs | Blocks `/explore`, `/i/trends`, `/i/grok`, `/i/premium`, and **Who to Follow** |
| **Ads & Suggestions Stripped** | Hides Suggested Posts, non-followed cards, Sponsored posts & "Open in App" traps | Hides Promoted / Ad tweets & app-download banners |
| **Direct Messages** | Full inbox & threads (auto-hides bottom pill inside chats) | Full DMs inbox & threads (auto-hides bottom pill inside chats) |
| **DM badges** | Mirrors the unread count shown in the feed | Mirrors the unread count shown in the feed |
| **Profile** | Auto-detects your `@username` with Reels tab stripped | Auto-detects your `@handle` cleanly |

---

## Highlights

- Tap the platform icon beside **Feed**, **Search**, **DMs** and **Profile** to switch between Instagram and X or open **Controls**.
- Tap **Search** to find people by name on the current network. Enter an exact **@username** to open a profile directly. Tap **Done** to return to the same feed, conversation or profile.
- Choose **Try demo** on the sign-in screen or in the platform menu. Test filters on sample posts, browse fictional profiles and try a local conversation. Closing the demo discards its messages and settings.
- Each tab keeps its page and scroll position. Returning to a loaded tab resumes where you left off. Tap the selected tab again to return to its start.
- In **Controls → X → Reposts per person**, choose **All**, **None**, **Top 1** (default) or **Top 2**. Socialize compares reposts rendered together in Following using the reaction counts and timestamps on the page. Posts stay in chronological order.
- Instagram Stories scroll with the Following feed. Swipe horizontally across the tray to browse stories.
- In Controls, save a launcher icon to Photos and use Shortcuts to open a feed or inbox from your Home Screen.
- Filters run on your device. The DMs tab mirrors the site’s unread badge while you browse the feed. Socialize does not poll inboxes or send background alerts. See the [privacy policy](PRIVACY.md).

## Screenshots

<p align="center">
  <img width="30%" src="docs/appstore-screenshots/build-5/01-instagram-5.jpg" alt="Instagram filters and message badge settings">
  <img width="30%" src="docs/appstore-screenshots/build-5/02-x-5.jpg" alt="X filters and repost limits">
  <img width="30%" src="docs/appstore-screenshots/build-5/03-browser-5.jpg" alt="Temporary browser with image and video controls">
</p>

## Architecture

Filters apply to pages in WebKit. The temporary browser keeps its session separate from both social platforms.

```
Socialize/
├── App/
│   ├── SocializeApp.swift           # App entry point, scene lifecycle & socialize:// deep links
│   └── SocializeShortcuts.swift     # Native AppIntents (Open Instagram, Open X, DMs)
├── Core/
│   ├── SocialTab.swift              # Platform & tab models
│   ├── FilterSettings.swift         # Live persisted filter toggles & blocked counters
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
    ├── FocusBrowser.swift           # Temporary browser for public web pages
    ├── UnifiedFeedView.swift        # UIKit host for Stories and Following
    ├── InstagramWebViewStore.swift  # Instagram session, tab state and live filter settings
    ├── XWebViewStore.swift          # X authentication and persistent tab navigation
    └── SettingsView.swift           # Controls, unread badges and shortcuts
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

Use `socialize://` for Shortcuts and automations. Update any shortcuts that still use `socialite://`. Web links stay with iOS and the browser you choose.

- `socialize://instagram` · `socialize://instagram/dms` · `socialize://instagram/profile`
- `socialize://x` · `socialize://x/dms` · `socialize://x/profile`

---

## Website access

[Browsing and content](BROWSING.md) explains how filtering works and which website terms apply.

## License

MIT © 2026 [Giovani Farias](https://github.com/giovaniif)
