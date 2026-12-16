# Socialize Privacy Policy

**Effective Date:** December 16, 2026

Socialize is designed from the ground up for privacy.

## 1. Data Collection
Socialize **does not collect, store, transmit, or share** any personal data, analytics, crash reports, usage telemetry, credentials, or messages with the developer or any third-party servers.

## 2. Authentication & Session Cookies
When you sign in to Instagram or X inside Socialize, you authenticate directly with Instagram (`instagram.com`) or X (`x.com`) inside Apple's native `WKWebView`. Your session cookies remain strictly on your device inside iOS's sandboxed `WKWebsiteDataStore` and are never sent to any external server operated by Socialize.

## 3. On-Device DM Notifications
If you enable Smart DM Notifications, Socialize periodically checks your inbox directly from your iPhone using iOS Background App Refresh (`BGAppRefreshTask`) and your local cookies to display local notifications for real messages while silencing Reels. No push relay server is used.

## 4. Photo Library & Camera Access
- **Camera / Microphone / Photo Library**: Used only when you choose to capture or attach media inside Instagram or X DMs/Stories.
- **Add to Photos**: Used only when you explicitly tap the button to save Home Screen launcher icons for iOS Shortcuts.

## 5. Contact
Questions? Open an issue at [github.com/giovaniif/socialize](https://github.com/giovaniif/socialize).
