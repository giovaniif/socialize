import SwiftUI

struct ContentView: View {
    @ObservedObject var settings: FilterSettings
    @ObservedObject var instagramStore: InstagramWebViewStore
    @ObservedObject var xStore: XWebViewStore
    @ObservedObject var notificationManager: DMNotificationManager

    @State private var instagramSection: AppSection = .feed
    @State private var xSection: AppSection = .feed
    @State private var xPlatformMounted = false
    @State private var igDMsMounted = false
    @State private var igProfileMounted = false
    @State private var xDMsMounted = false
    @State private var xProfileMounted = false
    @Namespace private var tabHighlightNamespace

    private var activePlatform: SocialPlatformID {
        settings.activePlatform
    }

    private var activeSection: AppSection {
        activePlatform == .instagram ? instagramSection : xSection
    }

    private func setActiveSection(_ section: AppSection) {
        if activePlatform == .instagram {
            instagramSection = section
            instagramStore.isNavBarCompact = false
            switch section {
            case .feed:
                instagramStore.selectedTab = .following
            case .dms:
                igDMsMounted = true
                instagramStore.selectedTab = .dms
            case .profile:
                igProfileMounted = true
                instagramStore.selectedTab = .profile
            case .controls:
                break
            }
        } else {
            xSection = section
            xStore.isNavBarCompact = false
            switch section {
            case .feed:
                xStore.selectedTab = .following
            case .dms:
                xDMsMounted = true
                xStore.selectedTab = .dms
            case .profile:
                xProfileMounted = true
                xStore.selectedTab = .profile
            case .controls:
                break
            }
        }
    }

    private var activeToast: String? {
        activePlatform == .instagram ? instagramStore.toastMessage : xStore.toastMessage
    }

    private var isNavBarCompact: Bool {
        guard activeSection != .controls else { return false }
        if activePlatform == .instagram {
            return instagramStore.isAuthenticated && instagramStore.isNavBarCompact
        } else {
            return xStore.isAuthenticated && xStore.isNavBarCompact
        }
    }

    private var shouldHideFloatingBar: Bool {
        if activePlatform == .instagram {
            if !instagramStore.isAuthenticated { return false }
            if instagramSection == .feed && instagramStore.isStoriesExpanded {
                let path = instagramStore.currentPathByTab[.stories] ?? ""
                if path.hasPrefix("/stories/") || instagramStore.storiesOverlayOpen {
                    return true
                }
            }
            if instagramSection == .dms {
                let path = instagramStore.currentPathByTab[.dms] ?? ""
                return path.hasPrefix("/direct/t/")
            }
            if instagramSection == .profile {
                let path = instagramStore.currentPathByTab[.profile] ?? ""
                return path.hasPrefix("/stories/")
            }
            return false
        } else {
            if xStore.activeLoginPopup != nil { return true }
            if !xStore.isAuthenticated { return false }
            if xSection == .dms {
                let path = xStore.currentPathByTab[.dms] ?? ""
                return xStore.isImmersivePath(path, tab: .dms)
            }
            if xSection == .feed {
                let path = xStore.currentPathByTab[.following] ?? ""
                return path.hasPrefix("/compose/")
            }
            return false
        }
    }

    var body: some View {
        ZStack {
            // Instagram surface (kept alive when switching to X for 0ms return)
            instagramPlatformView
                .opacity(activePlatform == .instagram ? 1 : 0)
                .allowsHitTesting(activePlatform == .instagram)
                .zIndex(activePlatform == .instagram ? 1 : 0)

            // X surface (lazily mounted on first visit so X's login flow_token is always fresh)
            if xPlatformMounted || activePlatform == .x || xStore.isAuthenticated {
                xPlatformView
                    .opacity(activePlatform == .x ? 1 : 0)
                    .allowsHitTesting(activePlatform == .x)
                    .zIndex(activePlatform == .x ? 1 : 0)
            }

            // Shared Controls tab
            if activeSection == .controls {
                SettingsView(
                    settings: settings,
                    instagramStore: instagramStore,
                    xStore: xStore,
                    notificationManager: notificationManager,
                    isPresentedInTab: true
                )
                .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
                .zIndex(5)
            }

            // Top floating toast pill
            VStack {
                if let toast = activeToast {
                    toastPill(toast)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
            }
            .zIndex(10)
            .allowsHitTesting(false)

            // Bottom Liquid Glass Navigation + Platform Switcher Orb
            VStack {
                Spacer()
                if !shouldHideFloatingBar {
                    bottomFloatingChrome
                        .padding(.bottom, isNavBarCompact ? 2 : 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .zIndex(11)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: activeToast)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: shouldHideFloatingBar)
        .animation(.spring(response: 0.3, dampingFraction: 0.84), value: isNavBarCompact)
        .onChange(of: settings.activePlatform) { _, newPlatform in
            if newPlatform == .x {
                xPlatformMounted = true
            }
        }
        .onAppear {
            if settings.activePlatform == .x {
                xPlatformMounted = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .socialiteNavigateToRoute)) { note in
            guard let route = note.object as? AppRoute else { return }
            applyRoute(route)
        }
    }

    func applyRoute(_ route: AppRoute) {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            settings.activePlatform = route.platform
            setActiveSection(route.section)
        }
    }

    // MARK: - Instagram Surface

    @ViewBuilder
    private var instagramPlatformView: some View {
        if instagramStore.isCheckingAuth {
            ProgressView("Loading Instagram…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemBackground))
        } else if !instagramStore.isAuthenticated {
            loginScaffold(
                title: "Sign in to Instagram",
                isLoading: instagramStore.loginIsLoading,
                progress: instagramStore.loginProgress,
                canGoBack: instagramStore.loginCanGoBack,
                onBack: { instagramStore.goBackLogin() },
                onReload: { instagramStore.reloadLogin() },
                onSkip: { instagramStore.forceEnterFilteredMode() }
            ) {
                LoginWebView(store: instagramStore)
            }
        } else {
            ZStack {
                // Feed (Stories + Following)
                ZStack(alignment: .top) {
                    UnifiedFeedView(store: instagramStore)
                        .ignoresSafeArea(.container, edges: [.horizontal, .bottom])

                    if instagramSection == .feed,
                       instagramStore.isLoadingByTab[.following] == true,
                       let progress = instagramStore.progressByTab[.following],
                       progress > 0, progress < 1 {
                        progressBar(progress)
                    }
                }
                .opacity(instagramSection == .feed ? 1 : 0)
                .allowsHitTesting(instagramSection == .feed)

                // DMs (pre-warmed)
                if igDMsMounted || instagramStore.prewarmReady {
                    ZStack(alignment: .top) {
                        InstagramWebView(tab: .dms, store: instagramStore)
                            .ignoresSafeArea(.container, edges: [.horizontal, .bottom])

                        if instagramSection == .dms,
                           instagramStore.isLoadingByTab[.dms] == true,
                           let progress = instagramStore.progressByTab[.dms],
                           progress > 0, progress < 1 {
                            progressBar(progress)
                        }
                    }
                    .opacity(instagramSection == .dms ? 1 : 0)
                    .allowsHitTesting(instagramSection == .dms)
                }

                // Profile (pre-warmed)
                if igProfileMounted || (instagramStore.prewarmReady && instagramStore.profilePath != nil) {
                    ZStack(alignment: .top) {
                        InstagramWebView(tab: .profile, store: instagramStore)
                            .ignoresSafeArea(.container, edges: [.horizontal, .bottom])

                        if instagramSection == .profile,
                           instagramStore.isLoadingByTab[.profile] == true,
                           let progress = instagramStore.progressByTab[.profile],
                           progress > 0, progress < 1 {
                            progressBar(progress)
                        }
                    }
                    .opacity(instagramSection == .profile ? 1 : 0)
                    .allowsHitTesting(instagramSection == .profile)
                }
            }
        }
    }

    // MARK: - X Surface

    @ViewBuilder
    private var xPlatformView: some View {
        if xStore.isCheckingAuth {
            ProgressView("Loading X…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemBackground))
        } else if !xStore.isAuthenticated {
            ZStack {
                loginScaffold(
                    title: "Sign in to X",
                    hint: "iOS WebViews can't use Passkeys — use X email/password, or tap \"Try another way\" in Google.",
                    isLoading: xStore.loginIsLoading,
                    progress: xStore.loginProgress,
                    canGoBack: xStore.loginCanGoBack,
                    onBack: { xStore.goBackLogin() },
                    onReload: { xStore.reloadLogin() },
                    onSkip: { xStore.forceEnterFilteredMode() }
                ) {
                    XLoginWebView(store: xStore)
                }

                // OAuth popup overlay (preserves window.opener for Sign in with Google / Apple)
                if let popup = xStore.activeLoginPopup {
                    VStack(spacing: 0) {
                        HStack {
                            Button("Close") {
                                xStore.dismissLoginPopup()
                            }
                            .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("Sign In")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Color.clear.frame(width: 48, height: 1)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.bar)
                        Divider()
                        WebViewPopupHost(webView: popup)
                            .ignoresSafeArea(.container, edges: .bottom)
                    }
                    .background(Color(.systemBackground))
                    .transition(.move(edge: .bottom))
                    .zIndex(20)
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.88), value: xStore.activeLoginPopup != nil)
        } else {
            ZStack {
                // Feed (Following only)
                ZStack(alignment: .top) {
                    XWebView(tab: .following, store: xStore)
                        .ignoresSafeArea(.container, edges: [.horizontal, .bottom])

                    if xSection == .feed,
                       xStore.isLoadingByTab[.following] == true,
                       let progress = xStore.progressByTab[.following],
                       progress > 0, progress < 1 {
                        progressBar(progress)
                    }
                }
                .opacity(xSection == .feed ? 1 : 0)
                .allowsHitTesting(xSection == .feed)

                // DMs (pre-warmed)
                if xDMsMounted || xStore.prewarmReady {
                    ZStack(alignment: .top) {
                        XWebView(tab: .dms, store: xStore)
                            .ignoresSafeArea(.container, edges: [.horizontal, .bottom])

                        if xSection == .dms,
                           xStore.isLoadingByTab[.dms] == true,
                           let progress = xStore.progressByTab[.dms],
                           progress > 0, progress < 1 {
                            progressBar(progress)
                        }
                    }
                    .opacity(xSection == .dms ? 1 : 0)
                    .allowsHitTesting(xSection == .dms)
                }

                // Profile (pre-warmed)
                if xProfileMounted || (xStore.prewarmReady && xStore.profilePath != nil) {
                    ZStack(alignment: .top) {
                        XWebView(tab: .profile, store: xStore)
                            .ignoresSafeArea(.container, edges: [.horizontal, .bottom])

                        if xSection == .profile,
                           xStore.isLoadingByTab[.profile] == true,
                           let progress = xStore.progressByTab[.profile],
                           progress > 0, progress < 1 {
                            progressBar(progress)
                        }
                    }
                    .opacity(xSection == .profile ? 1 : 0)
                    .allowsHitTesting(xSection == .profile)
                }
            }
        }
    }

    // MARK: - Shared Login Chrome

    private func loginScaffold<Content: View>(
        title: String,
        hint: String? = nil,
        isLoading: Bool,
        progress: Double,
        canGoBack: Bool,
        onBack: @escaping () -> Void,
        onReload: @escaping () -> Void,
        onSkip: @escaping () -> Void,
        @ViewBuilder webContent: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    if canGoBack {
                        Button(action: onBack) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(width: 32, height: 32)
                        }
                        .accessibilityLabel("Back")
                    } else {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 8, height: 8)
                            Text("Socialize")
                                .font(.subheadline.weight(.semibold))
                        }
                    }

                    Spacer()

                    Text(title)
                        .font(.subheadline.weight(.semibold))

                    Spacer()

                    HStack(spacing: 6) {
                        Button(action: onReload) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .medium))
                                .frame(width: 32, height: 32)
                        }
                        .accessibilityLabel("Reload")

                        Button("Skip", action: onSkip)
                            .font(.subheadline)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.bar)

                if let hint {
                    Text(hint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(Color(.secondarySystemBackground))
                }

                ZStack(alignment: .leading) {
                    Divider()
                    if isLoading && progress > 0 && progress < 1 {
                        progressBar(progress)
                    }
                }
            }

            webContent()
                .ignoresSafeArea(.container, edges: .bottom)
        }
    }

    // MARK: - Smart Split Liquid Glass Bottom Chrome

    private var isActivePlatformAuthenticated: Bool {
        activePlatform == .instagram ? instagramStore.isAuthenticated : xStore.isAuthenticated
    }

    @ViewBuilder
    private var bottomFloatingChrome: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 8) {
                bottomPillRow
            }
        } else {
            bottomPillRow
        }
    }

    private var bottomPillRow: some View {
        HStack(spacing: 8) {
            if isActivePlatformAuthenticated || activeSection == .controls {
                floatingTabCapsule
            }
            platformSwitcherOrb
        }
        .padding(.horizontal, 12)
    }

    private var floatingTabCapsule: some View {
        let compact = isNavBarCompact
        return HStack(spacing: compact ? 2 : 2) {
            ForEach(AppSection.allCases) { section in
                let isSelected = (activeSection == section)
                Button {
                    if isSelected {
                        handleReselect(section)
                    } else {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                            setActiveSection(section)
                        }
                    }
                } label: {
                    VStack(spacing: compact ? 0 : 2) {
                        Image(systemName: section.systemImage)
                            .font(.system(size: compact ? 15 : 16, weight: isSelected ? .semibold : .regular))
                            .symbolVariant(isSelected ? .fill : .none)
                        if !compact {
                            Text(section.title)
                                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                                .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        }
                    }
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.75))
                    .frame(minWidth: compact ? 44 : 58, minHeight: compact ? 34 : 44)
                    .contentShape(Capsule())
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.primary.opacity(0.09))
                                .matchedGeometryEffect(id: "activeTabPill", in: tabHighlightNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(section.title)
            }
        }
        .padding(.horizontal, compact ? 4 : 5)
        .padding(.vertical, compact ? 3 : 4)
        .modifier(LiquidGlassCapsuleModifier())
    }

    private var platformSwitcherOrb: some View {
        let compact = isNavBarCompact
        let diameter: CGFloat = compact ? 40 : 52

        return Menu {
            ForEach(SocialPlatformID.allCases) { platform in
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        settings.activePlatform = platform
                        instagramStore.isNavBarCompact = false
                        xStore.isNavBarCompact = false
                    }
                } label: {
                    if activePlatform == platform {
                        Label(platform.displayName, systemImage: "checkmark")
                    } else {
                        Label(platform.displayName, systemImage: platform.systemImage)
                    }
                }
            }
        } label: {
            platformOrbIcon(for: activePlatform, compact: compact)
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
        }
        .modifier(LiquidGlassCircleModifier())
        .accessibilityLabel("Switch Platform (\(activePlatform.displayName))")
    }

    @ViewBuilder
    private func platformOrbIcon(for platform: SocialPlatformID, compact: Bool) -> some View {
        switch platform {
        case .instagram:
            Image(systemName: "camera.aperture")
                .font(.system(size: compact ? 16 : 19, weight: .semibold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [.orange, .pink, .purple],
                        startPoint: .bottomLeading,
                        endPoint: .topTrailing
                    )
                )
        case .x:
            Text("𝕏")
                .font(.system(size: compact ? 16 : 20, weight: .bold))
                .foregroundStyle(.primary)
        }
    }

    private func handleReselect(_ section: AppSection) {
        if activePlatform == .instagram {
            switch section {
            case .feed: instagramStore.goHome(tab: .following)
            case .dms: instagramStore.goHome(tab: .dms)
            case .profile: instagramStore.goHome(tab: .profile)
            case .controls: break
            }
        } else {
            switch section {
            case .feed: xStore.goHome(tab: .following)
            case .dms: xStore.goHome(tab: .dms)
            case .profile: xStore.goHome(tab: .profile)
            case .controls: break
            }
        }
    }

    private func progressBar(_ progress: Double) -> some View {
        GeometryReader { geo in
            Rectangle()
                .fill(Color.accentColor)
                .frame(width: geo.size.width * progress, height: 2)
                .animation(.easeOut(duration: 0.15), value: progress)
        }
        .frame(height: 2)
    }

    private func toastPill(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "shield.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
            Text(text)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .modifier(LiquidGlassCapsuleModifier())
    }
}

private struct LiquidGlassCapsuleModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }
}

private struct LiquidGlassCircleModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: .circle)
        } else {
            content
                .background(.ultraThinMaterial, in: Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }
}
