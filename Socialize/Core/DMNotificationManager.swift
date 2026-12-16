import Foundation
import UserNotifications
import BackgroundTasks
import WebKit
import UIKit
import os

/// On-device DM notification engine that checks Instagram & X inboxes using
/// local WKWebView session cookies and fires iOS notifications ONLY for genuine
/// messages (filtering out Reels and shared posts).
@MainActor
final class DMNotificationManager: NSObject, ObservableObject {
    static let backgroundTaskID = "com.giovanifarias.socialize.dm-refresh"

    private enum Keys {
        static let enabled = "socialite.notifications.enabled"
        static let ignoreReels = "socialite.notifications.ignoreReels"
        static let checkInstagram = "socialite.notifications.checkInstagram"
        static let checkX = "socialite.notifications.checkX"
        static let seenIGIDs = "socialite.notifications.seenIGIDs"
        static let seenXIDs = "socialite.notifications.seenXIDs"
        static let seededIG = "socialite.notifications.seededIG"
        static let seededX = "socialite.notifications.seededX"
        static let skippedReelsCount = "socialite.notifications.skippedReelsCount"
        static let notifiedCount = "socialite.notifications.notifiedCount"
    }

    private let defaults: UserDefaults
    private let logger = Logger(subsystem: "com.giovanifarias.socialize", category: "DMNotifications")
    private var foregroundPollTask: Task<Void, Never>?
    private var isBackgroundRegistered = false

    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Keys.enabled)
            if isEnabled {
                Task { await enableNotificationsFlow() }
            } else {
                stopForegroundPolling()
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundTaskID)
            }
        }
    }

    @Published var ignoreReelsAndShares: Bool {
        didSet { defaults.set(ignoreReelsAndShares, forKey: Keys.ignoreReels) }
    }

    @Published var checkInstagram: Bool {
        didSet { defaults.set(checkInstagram, forKey: Keys.checkInstagram) }
    }

    @Published var checkX: Bool {
        didSet { defaults.set(checkX, forKey: Keys.checkX) }
    }

    @Published private(set) var permissionDenied: Bool = false
    @Published private(set) var isChecking: Bool = false
    @Published private(set) var lastCheckedAt: Date?
    @Published private(set) var lastStatusMessage: String?
    @Published private(set) var skippedReelsCount: Int
    @Published private(set) var notifiedCount: Int

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.bool(forKey: Keys.enabled)
        self.ignoreReelsAndShares = defaults.object(forKey: Keys.ignoreReels) as? Bool ?? true
        self.checkInstagram = defaults.object(forKey: Keys.checkInstagram) as? Bool ?? true
        self.checkX = defaults.object(forKey: Keys.checkX) as? Bool ?? true
        self.skippedReelsCount = defaults.integer(forKey: Keys.skippedReelsCount)
        self.notifiedCount = defaults.integer(forKey: Keys.notifiedCount)
        super.init()

        UNUserNotificationCenter.current().delegate = self
        registerBackgroundTask()
        Task { await refreshPermissionStatus() }

        if isEnabled {
            startForegroundPolling()
            scheduleNextBackgroundRefresh()
        }
    }

    // MARK: - Lifecycle & Background Tasks

    func registerBackgroundTask() {
        guard !isBackgroundRegistered else { return }
        isBackgroundRegistered = true

        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.backgroundTaskID,
            using: nil
        ) { [weak self] task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                await self?.handleBackgroundRefresh(refreshTask)
            }
        }
    }

    func handleScenePhaseChange(_ isActive: Bool) {
        guard isEnabled else { return }
        if isActive {
            startForegroundPolling()
            Task { await checkNow(silentStatus: true) }
        } else {
            stopForegroundPolling()
            scheduleNextBackgroundRefresh()
        }
    }

    func scheduleNextBackgroundRefresh() {
        guard isEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundTaskID)
        // Ask iOS for the earliest practical background refresh (~15 minutes).
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
            logger.debug("Scheduled next BGAppRefreshTask")
        } catch {
            logger.debug("BGAppRefreshTask submit skipped: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func handleBackgroundRefresh(_ task: BGAppRefreshTask) async {
        scheduleNextBackgroundRefresh()

        let work = Task { @MainActor in
            await self.checkNow(silentStatus: true)
        }

        task.expirationHandler = {
            work.cancel()
        }

        await work.value
        task.setTaskCompleted(success: !work.isCancelled)
    }

    private func startForegroundPolling() {
        stopForegroundPolling()
        foregroundPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled, let self, self.isEnabled else { break }
                await self.checkNow(silentStatus: true)
            }
        }
    }

    private func stopForegroundPolling() {
        foregroundPollTask?.cancel()
        foregroundPollTask = nil
    }

    // MARK: - Permissions

    func refreshPermissionStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        permissionDenied = (settings.authorizationStatus == .denied)
    }

    private func enableNotificationsFlow() async {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(
                options: [.alert, .sound, .badge]
            )
            await refreshPermissionStatus()
            if granted {
                startForegroundPolling()
                scheduleNextBackgroundRefresh()
                // Seed current inbox quietly on first enable so old unread messages don't spam.
                await checkNow(silentStatus: false)
            } else {
                isEnabled = false
            }
        } catch {
            logger.error("Notification auth failed: \(error.localizedDescription, privacy: .public)")
            isEnabled = false
        }
    }

    func sendTestNotification() async {
        let content = UNMutableNotificationContent()
        content.title = "Instagram · Test Message"
        content.body = "Real DM notifications are working! Reels stay silent."
        content.sound = .default
        content.userInfo = ["platform": SocialPlatformID.instagram.rawValue, "section": AppSection.dms.rawValue]

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(
            identifier: "socialite.test.\(UUID().uuidString)",
            content: content,
            trigger: trigger
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    // MARK: - Inbox Checking

    func checkNow(silentStatus: Bool = false) async {
        guard !isChecking else { return }
        isChecking = true
        defer {
            isChecking = false
            lastCheckedAt = Date()
        }

        let cookies = await fetchAllCookies()
        var newRealCount = 0
        var newReelsIgnored = 0
        var notes: [String] = []

        if checkInstagram {
            let igCookies = cookies.filter { $0.domain.lowercased().contains("instagram.com") }
            if let result = await checkInstagramInbox(cookies: igCookies) {
                newRealCount += result.notified
                newReelsIgnored += result.reelsIgnored
                if result.seeded {
                    notes.append("IG synced")
                }
            }
        }

        if checkX {
            let xCookies = cookies.filter {
                let d = $0.domain.lowercased()
                return d.contains("x.com") || d.contains("twitter.com")
            }
            if let result = await checkXInbox(cookies: xCookies) {
                newRealCount += result.notified
                if result.seeded {
                    notes.append("X synced")
                }
            }
        }

        if !silentStatus {
            if !notes.isEmpty {
                lastStatusMessage = "\(notes.joined(separator: " · ")) — watching for new real DMs"
            } else if newRealCount > 0 {
                lastStatusMessage = "Notified \(newRealCount) new message(s)"
            } else if newReelsIgnored > 0 {
                lastStatusMessage = "No new messages · ignored \(newReelsIgnored) Reel(s)"
            } else {
                lastStatusMessage = "Up to date · no new real messages"
            }
        }
    }

    private struct PlatformSyncSummary {
        let notified: Int
        let reelsIgnored: Int
        let seeded: Bool
    }

    private func checkInstagramInbox(cookies: [HTTPCookie]) async -> PlatformSyncSummary? {
        guard let sessionCookie = cookies.first(where: { $0.name == "sessionid" && !$0.value.isEmpty }) else {
            return nil
        }
        _ = sessionCookie

        let ownUserID = cookies.first(where: { $0.name == "ds_user_id" })?.value
        let csrfToken = cookies.first(where: { $0.name == "csrftoken" })?.value ?? ""
        let cookieHeader = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")

        guard let url = URL(string: "https://www.instagram.com/api/v1/direct_v2/inbox/?visual_message_return_type=unseen&thread_message_limit=5&limit=15") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        request.setValue("936619743392459", forHTTPHeaderField: "X-IG-App-ID")
        request.setValue(csrfToken, forHTTPHeaderField: "X-CSRFToken")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue("https://www.instagram.com/direct/inbox/", forHTTPHeaderField: "Referer")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                logger.debug("Instagram inbox HTTP status: \((response as? HTTPURLResponse)?.statusCode ?? -1)")
                return nil
            }

            let parsed = InstagramInboxParser.parse(
                data: data,
                ownUserID: ownUserID,
                ignoreReelsAndShares: ignoreReelsAndShares
            )

            var seen = loadSeenIDs(forKey: Keys.seenIGIDs)
            let isFirstSeed = !defaults.bool(forKey: Keys.seededIG)

            if isFirstSeed {
                seen.formUnion(parsed.allItemIDs)
                saveSeenIDs(seen, forKey: Keys.seenIGIDs)
                defaults.set(true, forKey: Keys.seededIG)
                return PlatformSyncSummary(notified: 0, reelsIgnored: 0, seeded: true)
            }

            let unseenReal = parsed.realMessages.filter { !seen.contains($0.itemID) }
            let newItemCount = parsed.allItemIDs.filter { !seen.contains($0) }.count
            let newReelsIgnored = max(0, min(parsed.skippedReelsCount, newItemCount - unseenReal.count))

            for dm in unseenReal {
                await postNotification(for: dm)
            }

            if newReelsIgnored > 0 {
                skippedReelsCount += newReelsIgnored
                defaults.set(skippedReelsCount, forKey: Keys.skippedReelsCount)
            }
            if !unseenReal.isEmpty {
                notifiedCount += unseenReal.count
                defaults.set(notifiedCount, forKey: Keys.notifiedCount)
            }

            seen.formUnion(parsed.allItemIDs)
            saveSeenIDs(seen, forKey: Keys.seenIGIDs)
            return PlatformSyncSummary(notified: unseenReal.count, reelsIgnored: newReelsIgnored, seeded: false)
        } catch {
            logger.debug("Instagram inbox fetch error: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func checkXInbox(cookies: [HTTPCookie]) async -> PlatformSyncSummary? {
        guard cookies.contains(where: { $0.name == "auth_token" && !$0.value.isEmpty }),
              let ct0 = cookies.first(where: { $0.name == "ct0" && !$0.value.isEmpty })?.value else {
            return nil
        }

        // X stores own user ID inside twid cookie as "u%3D123456" or "u=123456".
        let rawTwid = cookies.first(where: { $0.name == "twid" })?.value ?? ""
        let ownUserID = rawTwid
            .removingPercentEncoding?
            .replacingOccurrences(of: "u=", with: "")

        let cookieHeader = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")

        guard let url = URL(string: "https://x.com/i/api/1.1/dm/inbox_initial_state.json?include_profile_interstitial_type=1&dm_secret_conversations_enabled=false") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        request.setValue(
            "Bearer AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA",
            forHTTPHeaderField: "Authorization"
        )
        request.setValue(ct0, forHTTPHeaderField: "x-csrf-token")
        request.setValue("OAuth2Session", forHTTPHeaderField: "x-twitter-auth-type")
        request.setValue("yes", forHTTPHeaderField: "x-twitter-active-user")
        request.setValue("https://x.com/messages", forHTTPHeaderField: "Referer")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }

            let parsed = XInboxParser.parse(data: data, ownUserID: ownUserID)
            var seen = loadSeenIDs(forKey: Keys.seenXIDs)
            let isFirstSeed = !defaults.bool(forKey: Keys.seededX)

            if isFirstSeed {
                seen.formUnion(parsed.allItemIDs)
                saveSeenIDs(seen, forKey: Keys.seenXIDs)
                defaults.set(true, forKey: Keys.seededX)
                return PlatformSyncSummary(notified: 0, reelsIgnored: 0, seeded: true)
            }

            let unseen = parsed.realMessages.filter { !seen.contains($0.itemID) }
            for dm in unseen {
                await postNotification(for: dm)
            }

            if !unseen.isEmpty {
                notifiedCount += unseen.count
                defaults.set(notifiedCount, forKey: Keys.notifiedCount)
            }

            seen.formUnion(parsed.allItemIDs)
            saveSeenIDs(seen, forKey: Keys.seenXIDs)
            return PlatformSyncSummary(notified: unseen.count, reelsIgnored: 0, seeded: false)
        } catch {
            logger.debug("X inbox fetch error: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func postNotification(for dm: IncomingDM) async {
        let content = UNMutableNotificationContent()
        content.title = "\(dm.platform.displayName) · \(dm.senderName)"
        content.body = dm.previewText
        content.sound = .default
        content.threadIdentifier = "\(dm.platform.rawValue).\(dm.threadID)"
        content.userInfo = [
            "platform": dm.platform.rawValue,
            "section": AppSection.dms.rawValue
        ]

        let request = UNNotificationRequest(
            identifier: "socialite.dm.\(dm.platform.rawValue).\(dm.itemID)",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    private func fetchAllCookies() async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }

    private func loadSeenIDs(forKey key: String) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    private func saveSeenIDs(_ ids: Set<String>, forKey key: String) {
        // Cap stored IDs to the most recent 400 entries to keep UserDefaults tiny.
        let bounded = Array(ids.suffix(400))
        defaults.set(bounded, forKey: key)
    }

    func resetNotificationHistory(for platform: SocialPlatformID) {
        switch platform {
        case .instagram:
            defaults.removeObject(forKey: Keys.seenIGIDs)
            defaults.set(false, forKey: Keys.seededIG)
        case .x:
            defaults.removeObject(forKey: Keys.seenXIDs)
            defaults.set(false, forKey: Keys.seededX)
        }
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension DMNotificationManager: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        let platformRaw = userInfo["platform"] as? String ?? SocialPlatformID.instagram.rawValue
        let sectionRaw = userInfo["section"] as? String ?? AppSection.dms.rawValue
        let platform = SocialPlatformID(rawValue: platformRaw) ?? .instagram
        let section = AppSection(rawValue: sectionRaw) ?? .dms

        await MainActor.run {
            NotificationCenter.default.post(
                name: .socialiteNavigateToRoute,
                object: AppRoute(platform: platform, section: section)
            )
        }
    }
}
