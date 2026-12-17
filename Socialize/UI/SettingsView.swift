import SwiftUI
import AppIntents
import UIKit

struct SettingsView: View {
    @ObservedObject var settings: FilterSettings
    @ObservedObject var instagramStore: InstagramWebViewStore
    @ObservedObject var xStore: XWebViewStore
    @ObservedObject var notificationManager: DMNotificationManager

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var showInstagramSignOut = false
    @State private var showXSignOut = false
    @State private var savedIconPlatform: SocialPlatformID?
    @State private var iconErrorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                platformSwitcherSection

                if settings.activePlatform == .instagram {
                    instagramFiltersSection
                    instagramPowerSection
                } else {
                    xFiltersSection
                }

                statsSection
                notificationsSection
                homeScreenShortcutsSection
                sessionSection
            }
            .navigationTitle("Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Sign out of Instagram?", isPresented: $showInstagramSignOut) {
                Button("Sign Out", role: .destructive) {
                    instagramStore.clearSessionCookies()
                    notificationManager.resetNotificationHistory(for: .instagram)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Clears only your Instagram cookies. Your X session stays signed in.")
            }
            .alert("Sign out of X?", isPresented: $showXSignOut) {
                Button("Sign Out", role: .destructive) {
                    xStore.clearSessionCookies()
                    notificationManager.resetNotificationHistory(for: .x)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Clears only your X cookies. Your Instagram session stays signed in.")
            }
            .alert("Photos Permission", isPresented: Binding(
                get: { iconErrorMessage != nil },
                set: { if !$0 { iconErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(iconErrorMessage ?? "")
            }
        }
    }

    private var platformSwitcherSection: some View {
        Section {
            Picker("Active App", selection: $settings.activePlatform) {
                ForEach(SocialPlatformID.allCases) { platform in
                    Text(platform.displayName).tag(platform)
                }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
        } header: {
            Text("Platform")
        }
    }

    private var statsSection: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                    .font(.system(size: 30))
                    .foregroundStyle(.green)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(settings.totalBlocked) distractions blocked")
                        .font(.headline)
                    Text("Reels: \(settings.reelsBlocked) · Suggested/Ads: \(settings.suggestedHidden) · Videos: \(settings.videosHidden) · Navs: \(settings.navigationsBlocked)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)

            if settings.totalBlocked > 0 {
                Button("Reset Counter", role: .destructive) {
                    settings.resetStats()
                }
                .font(.subheadline)
            }
        } header: {
            Text("Protection Active")
        }
    }

    // MARK: - Smart Real-DM Notifications

    private var notificationsSection: some View {
        Section {
            Toggle(isOn: $notificationManager.isEnabled) {
                Label("Real DM Notifications", systemImage: "bell.badge")
            }

            if notificationManager.permissionDenied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label("Enable Notifications in iOS Settings", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            if notificationManager.isEnabled {
                Toggle(isOn: $notificationManager.ignoreReelsAndShares) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ignore Reels & Shared Posts")
                        Text("Only alerts for text, voice notes, photos & story replies")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $notificationManager.checkInstagram) {
                    Label("Instagram DMs", systemImage: "camera.aperture")
                }

                Toggle(isOn: $notificationManager.checkX) {
                    Label("X DMs", systemImage: "xmark")
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        if let status = notificationManager.lastStatusMessage {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let checked = notificationManager.lastCheckedAt {
                            Text("Last checked \(checked.formatted(date: .omitted, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text("Notified: \(notificationManager.notifiedCount) · Reels silenced: \(notificationManager.skippedReelsCount)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if notificationManager.isChecking {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button("Check") {
                            Task { await notificationManager.checkNow(silentStatus: false) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button("Test") {
                        Task { await notificationManager.sendTestNotification() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Smart DM Notifications")
        } footer: {
            Text("Runs 100% on-device using your local session — no external servers. iOS Background App Refresh checks periodically (~15–30 min in background) and immediately while Socialize is open.")
        }
    }

    // MARK: - Home Screen App Icons (Uninstall Official Apps)

    private var homeScreenShortcutsSection: some View {
        Section {
            ForEach(SocialPlatformID.allCases) { platform in
                homeScreenPlatformRow(platform)
            }

            ShortcutsLink()
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 2)
        } header: {
            Text("Home Screen App Icons")
        } footer: {
            Text("Uninstall the official Instagram & X apps. Save each icon to Photos, tap Add Shortcut (or open ShortcutsLink above), then in Shortcuts tap Share → Add to Home Screen with the saved icon and name \"Instagram\" or \"X\".")
        }
    }

    private func homeScreenPlatformRow(_ platform: SocialPlatformID) -> some View {
        let preview = HomeScreenIconGenerator.renderIcon(for: platform, size: 120)
        let isSaved = (savedIconPlatform == platform)

        return HStack(spacing: 12) {
            Image(uiImage: preview)
                .resizable()
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(platform.displayName)
                    .font(.subheadline.weight(.semibold))
                Text("Opens \(platform.displayName) directly")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                saveIcon(for: platform)
            } label: {
                Image(systemName: isSaved ? "checkmark" : "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 32)
            }
            .buttonStyle(.bordered)
            .tint(isSaved ? .green : .accentColor)
            .accessibilityLabel("Save \(platform.displayName) icon to Photos")

            Button {
                launchShortcutBuilder(for: platform)
            } label: {
                Text("Shortcut")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    private func saveIcon(for platform: SocialPlatformID) {
        Task {
            do {
                try await HomeScreenIconGenerator.saveToPhotos(platform: platform)
                savedIconPlatform = platform
                showToast("Saved \(platform.displayName) icon to Photos")
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if savedIconPlatform == platform {
                    savedIconPlatform = nil
                }
            } catch {
                iconErrorMessage = error.localizedDescription
            }
        }
    }

    private func launchShortcutBuilder(for platform: SocialPlatformID) {
        let actionName = platform == .instagram ? "Open Instagram" : "Open X"
        UIPasteboard.general.string = "Run \(actionName)"
        showToast("Copied \"Run \(actionName)\" — paste in Shortcuts")
        if let url = URL(string: "shortcuts://create-automation") {
            openURL(url)
        }
    }

    // MARK: - Platform Filters

    private var instagramFiltersSection: some View {
        Section {
            Toggle(isOn: $settings.blockReelsAndExplore) {
                Label("Block Reels & Explore", systemImage: "nosign")
            }

            Toggle(isOn: $settings.photosOnlyInFeed) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Photos Only in Following")
                    Text("Optional · hides videos even from people you follow")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: $settings.hideSuggestedAndAds) {
                Label("Hide Suggested & Ads", systemImage: "sparkles.slash")
            }

            Toggle(isOn: $settings.hideAppBanners) {
                Label("Hide \"Open in App\" Banners", systemImage: "xmark.app")
            }

            Toggle(isOn: $settings.hideInstagramNavBar) {
                Label("Use Socialize Native Tabs", systemImage: "dock.rectangle")
            }
        } header: {
            Text("Instagram Filters")
        } footer: {
            Text("Following always loads instagram.com/?variant=following with Stories integrated at the top.")
        }
    }

    private var instagramPowerSection: some View {
        Section {
            Toggle(isOn: $settings.allowSingleDMReel) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow Single Reel from DMs")
                    Text("Watch 1 shared link without scrolling to more")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: $settings.useDesktopUAForDMs) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Desktop Mode for DMs")
                    Text("Enable if Instagram shows an app wall in DMs")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Instagram Power Options")
        }
    }

    private var xFiltersSection: some View {
        Section {
            Toggle(isOn: $settings.xForceFollowingOnly) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Following Timeline Only")
                    Text("Auto-selects Following and hides For You")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Label("Reposts per person", systemImage: "arrow.2.squarepath")
                Picker("Reposts per person", selection: $settings.xRepostLimit) {
                    ForEach(RepostLimit.allCases) { limit in
                        Text(limit.title).tag(limit)
                    }
                }
                .pickerStyle(.segmented)
                Text("Ranks each new batch in Following by likes, replies, reposts and age. Original posts and quotes stay in order. Pull to refresh to update loaded posts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle(isOn: $settings.xBlockExploreAndGrok) {
                Label("Block Explore, Trends & Grok", systemImage: "nosign")
            }

            Toggle(isOn: $settings.xHidePromotedAndWhoToFollow) {
                Label("Hide Ads & Who to Follow", systemImage: "sparkles.slash")
            }

            Toggle(isOn: $settings.xHideAppBanners) {
                Label("Hide \"Open in App\" Banners", systemImage: "xmark.app")
            }

            Toggle(isOn: $settings.xHideXNavBar) {
                Label("Use Socialize Native Tabs", systemImage: "dock.rectangle")
            }
        } header: {
            Text("X Filters")
        } footer: {
            Text("Locks x.com/home to the chronological Following feed and strips Explore, Grok, Ads, and Who to Follow.")
        }
    }

    // MARK: - Session

    private var sessionSection: some View {
        Section {
            Button {
                instagramStore.reloadAll()
                xStore.reloadAll()
                showToast("Reloaded active tabs")
            } label: {
                Label("Reload All Tabs", systemImage: "arrow.clockwise")
            }

            Button {
                settings.resetDefaults()
                showToast("Restored strict defaults")
            } label: {
                Label("Restore Strict Defaults", systemImage: "arrow.counterclockwise")
            }

            if instagramStore.isAuthenticated {
                Button(role: .destructive) {
                    showInstagramSignOut = true
                } label: {
                    Label("Sign Out of Instagram", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }

            if xStore.isAuthenticated {
                Button(role: .destructive) {
                    showXSignOut = true
                } label: {
                    Label("Sign Out of X", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        } header: {
            Text("Session")
        }
    }

    private func showToast(_ message: String) {
        if settings.activePlatform == .instagram {
            instagramStore.showToast(message)
        } else {
            xStore.showToast(message)
        }
    }
}
