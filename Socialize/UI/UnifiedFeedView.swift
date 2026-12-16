import SwiftUI
import WebKit
import UIKit

/// Native UIKit host that embeds the Stories WKWebView directly as a table-header-style
/// subview inside the Following WKWebView's UIScrollView for 120fps lockstep scrolling,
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

    func update(storiesHeight: CGFloat, isStoriesExpanded: Bool, showStoriesHeader: Bool) {
        let heightChanged = abs(self.storiesHeight - storiesHeight) > 0.5
        let expandedChanged = self.isStoriesExpanded != isStoriesExpanded
        let visibilityChanged = self.showStoriesHeader != showStoriesHeader

        self.storiesHeight = storiesHeight
        self.isStoriesExpanded = isStoriesExpanded
        self.showStoriesHeader = showStoriesHeader

        if expandedChanged {
            if isStoriesExpanded {
                expandStoriesFullScreen()
            } else {
                attachStoriesAsScrollHeader()
            }
        } else if heightChanged || visibilityChanged {
            applyHeaderMetrics(preserveScrollPosition: true)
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
            showStoriesHeader: isFollowingRoot
        )
    }
}
