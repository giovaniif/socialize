import SwiftUI

struct ContentView: View {
    @ObservedObject var settings: FilterSettings
    @ObservedObject var instagramStore: InstagramWebViewStore
    @ObservedObject var xStore: XWebViewStore

    @State private var instagramSection: AppSection = .feed
    @State private var xSection: AppSection = .feed
    @State private var mountedInstagram: Set<InstagramTab> = []
    @State private var mountedX: Set<XTab> = []
    @State private var showingControls = false
    @State private var browsing = false
    @State private var searching = false
    @State private var sampling = false
    @Namespace private var tabHighlightNamespace

    private var activePlatform: SocialPlatformID {
        settings.activePlatform
    }

    private var activeSection: AppSection {
        activePlatform == .instagram ? instagramSection : xSection
    }

    private var instagramTab: InstagramTab? {
        switch instagramSection {
        case .feed: .following
        case .dms: .dms
        case .profile: .profile
        case .controls: nil
        }
    }

    private var xTab: XTab? {
        switch xSection {
        case .feed: .following
        case .dms: .dms
        case .profile: .profile
        case .controls: nil
        }
    }

    private func setActiveSection(_ section: AppSection) {
        if activePlatform == .instagram {
            instagramSection = section
        } else {
            xSection = section
        }
    }

    private var inInstagramThread: Bool {
        instagramStore.currentPathByTab[.dms]?.hasPrefix("/direct/t/") == true
    }

    private var activeToast: String? {
        activePlatform == .instagram ? instagramStore.toastMessage : xStore.toastMessage
    }

    private var shouldHideFloatingBar: Bool {
        if activePlatform == .instagram {
            guard instagramStore.isAuthenticated, let tab = instagramTab else { return false }
            if tab == .following, instagramStore.storyRecovery != nil { return true }
            let path = instagramStore.currentPathByTab[tab] ?? ""
            return path.hasPrefix("/direct/t/") || path.hasPrefix("/stories/") ||
                (tab == .following && instagramStore.isStoriesExpanded &&
                 (instagramStore.storiesOverlayOpen || instagramStore.currentPathByTab[.stories]?.hasPrefix("/stories/") == true))
        }
        if xStore.activeLoginPopup != nil { return true }
        guard xStore.isAuthenticated, let tab = xTab else { return false }
        return XWebViewStore.isImmersivePath(xStore.paths[tab] ?? "")
    }

    var body: some View {
        ZStack {
            if activePlatform == .instagram || !mountedInstagram.isEmpty {
                instagramPlatformView
                    .surfaceVisible(activePlatform == .instagram)
            }
            if activePlatform == .x || !mountedX.isEmpty {
                xPlatformView
                    .surfaceVisible(activePlatform == .x)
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
                        .padding(.bottom, 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.18), value: shouldHideFloatingBar)
            .sensoryFeedback(.selection, trigger: activeSection)
            .sensoryFeedback(.selection, trigger: activePlatform)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .zIndex(11)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: activeToast)
        .onChange(of: instagramStore.currentPathByTab[.dms]) { previous, current in
            // Instagram's inbox back arrow navigates its own page to Home.
            // Return to our existing feed, keeping its scroll position.
            if instagramTab == .dms, previous?.hasPrefix("/direct/") == true, current == "/" {
                instagramSection = .feed
            }
        }
        .onChange(of: instagramStore.isAuthenticated) { _, signedIn in
            if !signedIn { mountedInstagram.removeAll() }
        }
        .onChange(of: xStore.isAuthenticated) { _, signedIn in
            if !signedIn { mountedX.removeAll() }
        }
        .fullScreenCover(isPresented: $sampling) {
            SampleSession(platform: activePlatform)
        }
        .fullScreenCover(isPresented: $searching) {
            ProfileSearchView(platform: activePlatform, settings: settings)
        }
        .fullScreenCover(isPresented: $browsing) {
            FocusBrowser()
        }
        .sheet(isPresented: $showingControls) {
            SettingsView(
                settings: settings,
                instagramStore: instagramStore,
                xStore: xStore
            )
            .presentationDragIndicator(.visible)
        }
        .onReceive(NotificationCenter.default.publisher(for: .socialiteNavigateToRoute)) { note in
            guard let route = note.object as? AppRoute else { return }
            applyRoute(route)
        }
    }

    func applyRoute(_ route: AppRoute) {
        sampling = false
        searching = false
        browsing = false
        settings.activePlatform = route.platform
        showingControls = route.section == .controls
        if !showingControls { setActiveSection(route.section) }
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
                ForEach([InstagramTab.following, .dms, .profile]) { tab in
                    let visible = !browsing && !searching && !sampling && activePlatform == .instagram && instagramTab == tab
                    if visible || mountedInstagram.contains(tab) {
                        ZStack(alignment: .top) {
                            if tab == .following {
                                UnifiedFeedView(store: instagramStore)
                                    .overlay {
                                        if let recovery = instagramStore.storyRecovery {
                                            storyRecoveryView(recovery)
                                        }
                                    }
                            } else {
                                InstagramWebView(tab: tab, store: instagramStore)
                                    .padding(.bottom, tab == .dms && !inInstagramThread ? 94 : 0)
                                    .transaction { $0.animation = nil }
                            }
                            if visible, tab == .dms, instagramStore.currentPathByTab[.dms] == "/" {
                                Color(uiColor: .systemBackground)
                                    .overlay {
                                        if instagramStore.isLoadingByTab[tab] == true {
                                            ProgressView()
                                        } else {
                                            Button("Open inbox") { instagramStore.goHome(tab: .dms) }
                                                .buttonStyle(.bordered)
                                        }
                                    }
                            }
                            if visible && instagramStore.isLoadingByTab[tab] == true {
                                progressBar(instagramStore.progressByTab[tab] ?? 0)
                            }
                        }
                        .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
                        .surfaceVisible(visible)
                        .onAppear { mountedInstagram.insert(tab) }
                        .onChange(of: visible, initial: true) { _, shown in
                            instagramStore.setVisible(shown, tab: tab)
                        }
                    }
                }
            }
        }
    }

    private func storyRecoveryView(_ recovery: InstagramWebViewStore.StoryRecovery) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black
            VStack(spacing: 16) {
                if recovery == .refreshing {
                    ProgressView().tint(.white).accessibilityLabel("Loading story")
                } else {
                    Image(systemName: "photo.on.rectangle").font(.largeTitle)
                    Text("Story unavailable").font(.headline)
                    Button("Try again") { instagramStore.retryStory() }
                        .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button { instagramStore.dismissStoryRecovery() } label: {
                Image(systemName: "xmark").font(.title3).frame(width: 48, height: 48)
            }
            .accessibilityLabel("Close story")
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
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
                ForEach(XTab.allCases) { tab in
                    let visible = !browsing && !searching && !sampling && activePlatform == .x && xTab == tab
                    if visible || mountedX.contains(tab) {
                        ZStack(alignment: .top) {
                            XWebView(tab: tab, store: xStore)
                            if visible, let progress = xStore.loadingProgress[tab] {
                                progressBar(progress)
                            }
                        }
                        .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
                        .surfaceVisible(visible)
                        .onAppear { mountedX.insert(tab) }
                        .onChange(of: visible, initial: true) { _, shown in
                            xStore.setVisible(shown, tab: tab)
                        }
                    }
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
            if activePlatform == .instagram ? instagramStore.isCheckingAuth : xStore.isCheckingAuth {
                EmptyView()
            } else if isActivePlatformAuthenticated {
                floatingTabCapsule
            } else {
                Button { sampling = true } label: {
                    Text("Try demo").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).frame(minHeight: 52)
                }
                .buttonStyle(.plain)
                .modifier(LiquidGlassCapsuleModifier())
                Button { browsing = true } label: {
                    Label("Browse the web", systemImage: "globe")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).frame(minHeight: 52)
                }
                .buttonStyle(.plain)
                .modifier(LiquidGlassCapsuleModifier())
            }
            platformSwitcherOrb
        }
        .padding(.horizontal, 12)
    }

    private var inboxCount: Int {
        guard settings.showInboxBadges else { return 0 }
        return activePlatform == .instagram ? instagramStore.inboxCount : xStore.inboxCount
    }

    private var composeTab: XTab? {
        guard activePlatform == .x, settings.xHideXNavBar, let tab = xTab,
              xStore.composeTabs.contains(tab) else { return nil }
        return tab
    }

    private var floatingTabCapsule: some View {
        HStack(spacing: 2) {
            ForEach([AppSection.feed, .dms, .profile]) { section in
                if section == .dms {
                    Button { searching = true } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium))
                            Text("Search").font(.caption2.weight(.medium)).lineLimit(1)
                        }
                        .foregroundStyle(.primary.opacity(0.8))
                        .frame(minWidth: 44, maxWidth: composeTab == nil ? 68 : 58, minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Search profiles")
                }
                let selected = activeSection == section
                Button {
                    if selected {
                        handleReselect(section)
                    } else {
                        setActiveSection(section)
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: section.systemImage)
                            .font(.system(size: 17, weight: .medium))
                            .symbolVariant(selected ? .fill : .none)
                            .overlay(alignment: .topTrailing) {
                                if section == .dms && inboxCount > 0 {
                                    Text(inboxCount > 99 ? "99+" : String(inboxCount))
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 3)
                                        .frame(minWidth: 14, minHeight: 14)
                                        .background(.red, in: Capsule())
                                        .offset(x: 11, y: -5)
                                }
                            }
                        Text(section.title)
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(0.8))
                    .frame(minWidth: 44, maxWidth: composeTab == nil ? 68 : 58, minHeight: 48)
                    .contentShape(Rectangle())
                    .background {
                        if selected {
                            Capsule()
                                .fill(Color.primary.opacity(0.09))
                                .matchedGeometryEffect(id: "activeTabPill", in: tabHighlightNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(section.title)
                .accessibilityValue(section == .dms && inboxCount > 0 ? "\(inboxCount) unread" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if let tab = composeTab {
                Button {
                    xStore.composePost(in: tab)
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color(.systemBackground))
                        .frame(width: 46, height: 46)
                        .background(Circle().fill(Color(uiColor: .label)))
                        .compositingGroup()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New post")
            }
        }
        .animation(.snappy(duration: 0.2), value: activeSection)
        .padding(4)
        .modifier(LiquidGlassCapsuleModifier())
    }

    private var platformSwitcherOrb: some View {
        Menu {
            Picker("Platform", selection: $settings.activePlatform) {
                ForEach(SocialPlatformID.allCases) { platform in
                    Text(platform.displayName).tag(platform)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button { sampling = true } label: {
                Label("Try demo", systemImage: "play.rectangle")
            }
            Button { browsing = true } label: {
                Label("Browse the web", systemImage: "globe")
            }
            Button {
                showingControls = true
            } label: {
                Label("Controls", systemImage: "slider.horizontal.3")
            }
        } label: {
            Group {
                if activePlatform == .instagram {
                    Image(systemName: "camera.aperture")
                        .foregroundStyle(LinearGradient(colors: [.orange, .pink, .purple],
                                                         startPoint: .bottomLeading, endPoint: .topTrailing))
                } else {
                    Text("𝕏").foregroundStyle(.primary)
                }
            }
            .font(.system(size: 22, weight: .semibold))
            .frame(width: 56, height: 56)
            .contentShape(Circle())
        }
        .modifier(LiquidGlassCircleModifier())
        .accessibilityLabel("Switch apps and controls")
        .accessibilityValue(activePlatform.displayName)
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
        .allowsHitTesting(false)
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


private extension View {
    func surfaceVisible(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
    }
}
