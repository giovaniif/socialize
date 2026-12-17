import XCTest
import WebKit
@testable import Socialize

final class XPlatformTests: XCTestCase {
    private let strictOptions = XURLPolicy.Options(blockExploreAndGrok: true)

    func testBlocksExploreTrendsGrokAndAppLinks() {
        let blockedURLs = [
            "https://x.com/explore",
            "https://x.com/explore/tabs/for-you",
            "https://x.com/i/trends",
            "https://x.com/i/grok",
            "https://x.com/i/premium_sign_up",
            "https://x.com/i/verified-orgs-signup",
            "https://x.com/i/connect_people",
            "twitter://timeline",
            "x://home",
            "https://apps.apple.com/app/x/id333903271"
        ]

        for raw in blockedURLs {
            let decision = XURLPolicy.evaluate(url: URL(string: raw)!, options: strictOptions)
            if case .block = decision {
                // expected
            } else {
                XCTFail("Expected .block for \(raw), got \(decision)")
            }
        }
    }

    func testAllowsFollowingDMsProfilesComposeAndAuth() {
        let allowedURLs = [
            "https://x.com/home",
            "https://x.com/messages",
            "https://x.com/messages/123456-789012",
            "https://x.com/giovanifarias",
            "https://x.com/giovanifarias/status/1234567890",
            "https://x.com/compose/post",
            "https://x.com/i/flow/login",
            "https://accounts.google.com/o/oauth2/auth"
        ]

        for raw in allowedURLs {
            let decision = XURLPolicy.evaluate(url: URL(string: raw)!, options: strictOptions)
            XCTAssertEqual(decision, .allow, "Expected .allow for \(raw)")
        }
    }

    func testXProfilePathValidationRejectsReservedSlugs() {
        XCTAssertFalse(XWebViewStore.isValidProfilePath("/home"))
        XCTAssertFalse(XWebViewStore.isValidProfilePath("/explore"))
        XCTAssertFalse(XWebViewStore.isValidProfilePath("/notifications"))
        XCTAssertFalse(XWebViewStore.isValidProfilePath("/messages"))
        XCTAssertTrue(XWebViewStore.isValidProfilePath("/giovanifarias"))
        XCTAssertEqual(XWebViewStore.extractNumericUserID(fromTwid: "u%3D123456789"), "123456789")
        XCTAssertEqual(XWebViewStore.extractNumericUserID(fromTwid: "\"u=987654321\""), "987654321")
        XCTAssertNil(XWebViewStore.extractNumericUserID(fromTwid: ""))
    }

    func testDeepLinkParsingForInstagramAndX() {
        XCTAssertEqual(
            SocializeApp.parseDeepLink(URL(string: "socialize://x")!),
            AppRoute(platform: .x, section: .feed)
        )
        XCTAssertEqual(
            SocializeApp.parseDeepLink(URL(string: "socialize://x/dms")!),
            AppRoute(platform: .x, section: .dms)
        )
        XCTAssertEqual(
            SocializeApp.parseDeepLink(URL(string: "socialize://instagram/profile")!),
            AppRoute(platform: .instagram, section: .profile)
        )
        XCTAssertEqual(
            SocializeApp.parseDeepLink(URL(string: "socialize://instagram")!),
            AppRoute(platform: .instagram, section: .feed)
        )
        XCTAssertEqual(
            SocializeApp.parseDeepLink(URL(string: "socialite://x/dms")!),
            AppRoute(platform: .x, section: .dms)
        )
    }

    func testHomeScreenIconRendererProducesValidImages() {
        let igIcon = HomeScreenIconGenerator.renderIcon(for: .instagram, size: 128)
        let xIcon = HomeScreenIconGenerator.renderIcon(for: .x, size: 128)
        XCTAssertEqual(igIcon.size, CGSize(width: 128, height: 128))
        XCTAssertEqual(xIcon.size, CGSize(width: 128, height: 128))
    }
}

extension XPlatformTests {
    func testFullScreenMediaHidesTabsButInlineVideoDoesNot() {
        for path in ["/home", "/name/status/123", "/name/media", "/mediaviewer", "/name/status/123/likes"] {
            XCTAssertFalse(XWebViewStore.isImmersivePath(path), path)
        }
        for path in ["/name/status/123/mediaviewer", "/name/status/123/mediaviewer/",
                     "/i/status/555/video/1", "/name/status/999/photo/2"] {
            XCTAssertTrue(XWebViewStore.isImmersivePath(path), path)
        }
    }

    func testConversationAndComposerRoutesHideTabs() {
        for path in ["/messages", "/i/chat/", "/i/chat/pin", "/i/chat/recovery", "/messages/requests"] {
            XCTAssertFalse(XWebViewStore.isImmersivePath(path), path)
        }
        for path in ["/messages/123-456", "/i/chat/123456", "/compose/post"] {
            XCTAssertTrue(XWebViewStore.isImmersivePath(path), path)
        }
    }

    func testTabDestinationsAndProfilePathSafety() {
        XCTAssertEqual(XTab.dms.rootURL(profilePath: nil, userID: "42").path, "/i/chat")
        XCTAssertEqual(XTab.following.rootURL(profilePath: "/someone", userID: "42").path, "/home")
        XCTAssertEqual(XTab.profile.rootURL(profilePath: "/someone", userID: "42").path, "/someone")
        for path in ["/home", "/i/chat", "//example.org", "@example.org", "/user?query"] {
            XCTAssertEqual(XTab.profile.rootURL(profilePath: path, userID: "42").absoluteString, "https://x.com/i/user/42")
        }
        XCTAssertFalse(SocialPlatformID.x.owns(host: "examplex.com"))
        XCTAssertFalse(SocialPlatformID.instagram.owns(host: "instagram.com.example.org"))
        XCTAssertTrue(SocialPlatformID.x.owns(host: ".x.com"))
        XCTAssertTrue(SocialPlatformID.instagram.owns(host: "www.instagram.com"))
    }

    func testControlsDeepLinks() {
        for platform in SocialPlatformID.allCases {
            let url = URL(string: "socialize://\(platform.rawValue)/controls")!
            XCTAssertEqual(SocializeApp.parseDeepLink(url), AppRoute(platform: platform, section: .controls))
        }
    }
}

@MainActor
final class WebFilterTests: XCTestCase {
    private func page(host: String, html: String, scripts: [WKUserScript]) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        scripts.forEach(configuration.userContentController.addUserScript)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 800), configuration: configuration)
        view.loadHTMLString(html, baseURL: URL(string: "https://\(host)/")!)
        for _ in 0..<100 {
            if !view.isLoading, view.url?.host == host { return view }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw URLError(.timedOut)
    }

    func testComposeActionOnlyOpensTheFloatingLauncher() async throws {
        let view = try await page(host: "x.com", html: """
            <div style="position:sticky">
                <button type="button" data-testid="tweetButtonInline" aria-label="Post" onclick="window.sent=true"><svg></svg></button>
                <button type="button" id="launcher" aria-label="Post" onclick="window.opened++"><svg></svg></button>
            </div>
            """, scripts: XScriptLoader.makeUserScripts(configJSON: "{}"))
        let result = try await view.callAsyncJavaScript("""
            window.opened = 0;
            const launch = document.getElementById("launcher");
            const compose = window.__SOCIALITE_X_COMPOSE__;
            const update = window.__SOCIALITE_X_UPDATE_CONFIG__;
            const hidden = getComputedStyle(launch).visibility === "hidden";
            const opened = compose();
            history.pushState({}, "", "/compose/post");
            const guarded = !compose();
            update({hideXNavBar:false});
            const restored = getComputedStyle(launch).visibility !== "hidden";
            history.replaceState({}, "", "/home");
            update({hideXNavBar:true});
            launch.dataset.testid = "tweetButton";
            launch.onclick = () => window.sent = true;
            const safe = !compose();
            update({});
            return [hidden, opened, guarded, restored, safe, !compose(), window.opened === 1, !window.sent];
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [Bool], Array(repeating: true, count: 8))
    }

    func testRepostRankingWithCurrentAndLegacyPayloads() async throws {
        let stub = WKUserScript(source: """
            window.fetch = async () => new Response(JSON.stringify({data:{instructions:[{entries:window.rows}]}}));
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        let scripts = [stub] + XScriptLoader.makeUserScripts(configJSON: "{}")
        let view = try await page(host: "x.com", html: "<main></main>", scripts: scripts)
        let value = try await view.callAsyncJavaScript("""
            function row(id, person, likes, hours, legacy = false) {
              const timestamp = Date.now() - hours * 3600000;
              const result = legacy
                ? {legacy:{user_id_str:person,retweeted_status_result:{result:{
                    legacy:{favorite_count:likes,created_at:new Date(timestamp).toUTCString()}}}}}
                : {core:{user_results:{result:{rest_id:person}}},legacy:{retweeted_status_results:{
                    result:{counts:{favorite_count:likes},details:{created_at_ms:String(timestamp)}}}}};
              return {entryId:id,content:{itemContent:{tweet_results:{result}}}};
            }
            window.rows = [
              {entryId:"original"}, row("old","a",90,120), row("other","b",1,1),
              {entryId:"quote",content:{itemContent:{tweet_results:{result:{quoted_tweet_results:{}}}}}},
              row("new","a",30,1), row("legacy","a",20,2,true), {entryId:"promoted-1"}, {entryId:"cursor"}
            ];
            async function ids(limit, op="HomeLatestTimelineQuery", mode="following") {
              window.__SOCIALITE_X_UPDATE_CONFIG__({repostLimit:limit,mode});
              const res = await fetch("/i/api/graphql/test/"+op+"?variables=test");
              return (await res.json()).data.instructions[0].entries.map(e=>e.entryId).join(",");
            }
            return [await ids(1),await ids(2,"HomeLatestTimeline"),await ids(0),await ids(-1),
              await ids(0,"UserTweets"),await ids(0,"HomeLatestTimelineQuery","profile")];
            """, arguments: [:], in: nil, contentWorld: .page)
        let all = "original,old,other,quote,new,legacy,cursor"
        XCTAssertEqual(value as? [String], [
            "original,other,quote,new,cursor", "original,other,quote,new,legacy,cursor",
            "original,quote,cursor", all, all, all
        ])
    }

    func testFollowingActivatedOnceAndBackgroundWorkResumes() async throws {
        let view = try await page(host: "x.com", html: """
            <div role="tablist"><button role="tab">For You</button>
            <button role="tab" aria-selected="false" onclick="window.taps=(window.taps||0)+1;this.setAttribute('aria-selected','true')">Following</button></div>
            """, scripts: XScriptLoader.makeUserScripts(configJSON: "{}"))
        let result = try await view.callAsyncJavaScript("""
            window.__SOCIALITE_VISIBLE__(false);
            const ad = document.createElement("article");
            ad.dataset.testid = "tweet";
            ad.innerHTML = "<span>Ad</span>";
            document.body.appendChild(ad);
            await new Promise(r=>setTimeout(r,150));
            const paused = !ad.hasAttribute("data-socialite-hidden");
            window.__SOCIALITE_VISIBLE__(true);
            await new Promise(r=>setTimeout(r,200));
            return [window.taps === 1, paused, ad.hasAttribute("data-socialite-hidden")];
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [Bool], [true, true, true])
    }

    func testStoryHeaderResizeDoesNotJumpMidScroll() {
        let feed = WKWebView()
        let stories = WKWebView()
        let host = UnifiedFeedHostView(followingWebView: feed, storiesWebView: stories)
        host.frame = CGRect(x: 0, y: 0, width: 402, height: 800)
        host.layoutIfNeeded()
        feed.scrollView.contentSize = CGSize(width: 402, height: 3000)
        feed.scrollView.contentOffset.y = 620
        host.update(storiesHeight: 185, isStoriesExpanded: false, showStoriesHeader: true)
        XCTAssertEqual(feed.scrollView.contentOffset.y, 620, accuracy: 1)
        XCTAssertFalse(stories.scrollView.isScrollEnabled)
        host.update(storiesHeight: 185, isStoriesExpanded: true, showStoriesHeader: true)
        XCTAssertTrue(stories.scrollView.isScrollEnabled)
        host.update(storiesHeight: 185, isStoriesExpanded: false, showStoriesHeader: true)
        XCTAssertEqual(feed.scrollView.contentOffset.y, 620, accuracy: 1)
    }
}

extension WebFilterTests {
    func testDirectThreadAndBackKeepNestedScroll() async throws {
        let view = try await page(host: "www.instagram.com", html: """
            <meta name="viewport" content="width=device-width">
            <main><div id="inbox" style="height:500px;overflow:auto"><div style="height:3000px">Inbox</div></div>
            <div id="chat" style="height:500px;overflow:auto;display:none"><div style="height:4000px">Messages</div></div></main>
            """, scripts: InstagramScriptLoader.makeUserScripts(configJSON: #"{"mode":"dms"}"#))
        let result = try await view.callAsyncJavaScript("""
            const inbox = document.querySelector('#inbox'), chat = document.querySelector('#chat');
            history.replaceState({}, "", "/direct/inbox/");
            inbox.scrollTop = 430;
            history.pushState({}, "", "/direct/t/42/");
            chat.style.display = 'block';
            for(let i=0;i<100;i++) chat.appendChild(document.createElement("div"));
            chat.scrollTop = 820;
            await new Promise(r=>setTimeout(r,150));
            const moved = chat.scrollTop;
            history.replaceState({}, "", "/direct/inbox/");
            chat.style.display = 'none';
            await new Promise(r=>setTimeout(r,150));
            return [moved, inbox.scrollTop, document.body.style.overflow === 'hidden' ? 1 : 0];
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [Int], [820, 430, 0])
    }
}

extension WebFilterTests {
    func testNotificationsWaitForTheNewPageInBothDirections() async throws {
        let view = try await page(host: "www.instagram.com", html: """
            <header><a href="/notifications/">Activity</a></header>
            <main><canvas></canvas>Old feed</main>
            """, scripts: InstagramScriptLoader.makeUserScripts(configJSON: #"{"mode":"stories"}"#))
        let result = try await view.callAsyncJavaScript("""
            // A detached test web view has no display refresh driver.
            const queue = [];
            window.requestAnimationFrame = callback => queue.push(callback);
            async function render() {
              window.__SOCIALITE_UPDATE_CONFIG__({});
              for (let i = 0; i < 3; i++) {
                queue.splice(0).forEach(callback => callback());
                await Promise.resolve();
              }
            }
            const wait = window.__SOCIALITE_WAIT_FOR_NOTIFICATIONS_TRANSITION__;
            const feed = document.body.innerHTML;
            let opened = false, returned = false;
            history.pushState({}, "", "/notifications/");
            wait(true).then(ready => opened = ready);
            await render();
            const heldFeed = !opened;
            document.body.innerHTML = '<header><h1>Activity</h1></header><main>New likes</main>';
            await render();
            history.replaceState({}, "", "/");
            wait(false).then(ready => returned = ready);
            await render();
            const heldList = !returned;
            document.body.innerHTML = feed;
            await render();
            return [heldFeed, opened, heldList, returned];
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [Bool], [true, true, true, true])
    }
}
