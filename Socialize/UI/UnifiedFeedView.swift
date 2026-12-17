import SwiftUI
import WebKit
import UIKit

/// Native UIKit host that embeds the Stories WKWebView directly as a table-header-style
/// subview inside the Following WKWebView's UIScrollView so both scroll together,
/// and smoothly promotes Stories to full-screen when viewing a Story or modal.
final class UnifiedFeedHostView: UIView {
    let followingWebView: WKWebView
    let storiesWebView: WKWebView

    private let dividerView: UIView = {
        let view = UIView()
        view.backgroundColor = .separator
        return view
    }()

    private var storiesHeight: CGFloat = 176
    private var isStoriesExpanded: Bool = false
    private var showStoriesHeader: Bool = true
    private var hasInitializedTopOffset: Bool = false
    private var showingNotifications = false
    private var transitionCover: UIView?
    private var revealTimeout: Task<Void, Never>?

    init(followingWebView: WKWebView, storiesWebView: WKWebView) {
        self.followingWebView = followingWebView
        self.storiesWebView = storiesWebView
        super.init(frame: .zero)

        backgroundColor = .systemBackground
        clipsToBounds = true

        followingWebView.frame = bounds
        followingWebView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(followingWebView)

        attachStoriesAsScrollHeader()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(storiesHeight: CGFloat, isStoriesExpanded: Bool, showStoriesHeader: Bool,
                showingNotifications: Bool = false) {
        let heightChanged = abs(self.storiesHeight - storiesHeight) > 0.5
        let expandedChanged = self.isStoriesExpanded != isStoriesExpanded
        let visibilityChanged = self.showStoriesHeader != showStoriesHeader

        // Instagram changes history before replacing the old page. Keep the
        // last composited frame while WebKit changes both parent and viewport.
        let crossingNotifications = expandedChanged && (showingNotifications || self.showingNotifications)
        self.showingNotifications = showingNotifications
        if expandedChanged { finishTransition(animated: false) }
        let cover = crossingNotifications && window != nil ? snapshotView(afterScreenUpdates: false) : nil

        self.storiesHeight = storiesHeight
        self.isStoriesExpanded = isStoriesExpanded
        self.showStoriesHeader = showStoriesHeader

        if expandedChanged {
            if isStoriesExpanded {
                expandStoriesFullScreen()
            } else {
                attachStoriesAsScrollHeader()
            }
            if let cover { coverTransition(with: cover, opening: isStoriesExpanded) }
        } else if heightChanged || visibilityChanged {
            applyHeaderMetrics(preserveScrollPosition: true)
        }
    }

    private func coverTransition(with cover: UIView, opening: Bool) {
        cover.frame = bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.isUserInteractionEnabled = true
        cover.accessibilityElementsHidden = true
        addSubview(cover)
        transitionCover = cover

        // Never leave an inert snapshot over an offline page or a failed navigation.
        revealTimeout = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.finishTransition(animated: true)
        }
        storiesWebView.callAsyncJavaScript(
            "return window.__SOCIALITE_WAIT_FOR_NOTIFICATIONS_TRANSITION__?.(opening)",
            arguments: ["opening": opening], in: nil, in: .page
        ) { [weak self, weak cover] result in
            guard let self, let cover, self.transitionCover === cover,
                  case .success(let ready) = result, ready as? Bool == true else { return }
            self.finishTransition(animated: true)
        }
    }

    private func finishTransition(animated: Bool) {
        revealTimeout?.cancel()
        revealTimeout = nil
        guard let cover = transitionCover else { return }
        transitionCover = nil
        cover.isUserInteractionEnabled = false
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.12, animations: { cover.alpha = 0 }) { _ in
                cover.removeFromSuperview()
            }
        } else {
            cover.removeFromSuperview()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        followingWebView.frame = bounds

        if isStoriesExpanded {
            storiesWebView.frame = bounds
        } else {
            layoutHeaderFrames()
            if !hasInitializedTopOffset && bounds.height > 0 && showStoriesHeader {
                hasInitializedTopOffset = true
                applyHeaderMetrics(preserveScrollPosition: false)
            }
        }
    }

    private func attachStoriesAsScrollHeader() {
        storiesWebView.removeFromSuperview()
        dividerView.removeFromSuperview()

        // The feed owns vertical drags starting on the compact tray. WebKit
        // still handles horizontal carousels inside the document.
        storiesWebView.scrollView.setContentOffset(.zero, animated: false)
        storiesWebView.autoresizingMask = []
        storiesWebView.scrollView.isScrollEnabled = false
        storiesWebView.scrollView.bounces = false
        storiesWebView.scrollView.alwaysBounceVertical = false

        let scrollView = followingWebView.scrollView
        scrollView.addSubview(storiesWebView)
        scrollView.addSubview(dividerView)

        applyHeaderMetrics(preserveScrollPosition: hasInitializedTopOffset)
    }

    private func expandStoriesFullScreen() {
        storiesWebView.removeFromSuperview()
        dividerView.isHidden = true

        storiesWebView.isHidden = false
        storiesWebView.scrollView.isScrollEnabled = true
        storiesWebView.scrollView.bounces = true
        storiesWebView.frame = bounds
        storiesWebView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(storiesWebView)
    }

    private func applyHeaderMetrics(preserveScrollPosition: Bool) {
        guard !isStoriesExpanded else { return }

        let scrollView = followingWebView.scrollView
        let oldInsetTop = scrollView.contentInset.top
        let targetInsetTop: CGFloat = showStoriesHeader ? storiesHeight : 0

        storiesWebView.isHidden = !showStoriesHeader
        dividerView.isHidden = !showStoriesHeader

        layoutHeaderFrames()

        if abs(oldInsetTop - targetInsetTop) > 0.5 {
            let wasNearTop = scrollView.contentOffset.y <= -oldInsetTop + 4
            scrollView.contentInset.top = targetInsetTop
            scrollView.verticalScrollIndicatorInsets.top = targetInsetTop

            if !preserveScrollPosition || wasNearTop {
                scrollView.setContentOffset(CGPoint(x: 0, y: -targetInsetTop), animated: false)
            }
        } else if !preserveScrollPosition && showStoriesHeader {
            scrollView.setContentOffset(CGPoint(x: 0, y: -targetInsetTop), animated: false)
        }
    }

    private func layoutHeaderFrames() {
        let width = bounds.width
        guard width > 0 else { return }
        storiesWebView.frame = CGRect(x: 0, y: -storiesHeight, width: width, height: storiesHeight)
        dividerView.frame = CGRect(x: 0, y: -0.5, width: width, height: 0.5)
    }
}

struct UnifiedFeedView: UIViewRepresentable {
    @ObservedObject var store: InstagramWebViewStore

    func makeUIView(context: Context) -> UnifiedFeedHostView {
        let following = store.webView(for: .following)
        let stories = store.webView(for: .stories)
        return UnifiedFeedHostView(followingWebView: following, storiesWebView: stories)
    }

    func updateUIView(_ uiView: UnifiedFeedHostView, context: Context) {
        let isFollowingRoot = (store.currentPathByTab[.following] ?? "/") == "/"
        uiView.update(
            storiesHeight: store.storiesTrayHeight,
            isStoriesExpanded: store.isStoriesExpanded,
            showStoriesHeader: isFollowingRoot,
            showingNotifications: store.currentPathByTab[.stories]?.split(separator: "/").first == "notifications"
        )
    }
}
