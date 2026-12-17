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
    }

    func testExternalLinksAndUnrecognizedRoutesDoNotOpenSocialTabs() throws {
        for raw in [
            "https://claude.ai/share/example", "http://example.org", "https://x.com/user",
            "https://instagram.com/user", "socialite://x/dms", "socialite://browser",
            "socialize://browser", "socialize://", "socialize://instagram/unknown",
            "socialize://x/dms/extra", "socialize://x//profile", "socialize://x/%64ms",
            "socialize://x?url=https://example.org", "socialize://x#https://example.org",
            "socialize://example.org@x", "socialize://x:80", "socialize://profile/extra"
        ] {
            XCTAssertNil(SocializeApp.parseDeepLink(try XCTUnwrap(URL(string: raw))), raw)
        }
    }

    func testInstalledAppClaimsOnlyItsOwnURLScheme() throws {
        let types = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String:Any]])
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        XCTAssertEqual(schemes, ["socialize"])
    }

    func testHomeScreenIconRendererProducesValidImages() {
        let igIcon = HomeScreenIconGenerator.renderIcon(for: .instagram, size: 128)
        let xIcon = HomeScreenIconGenerator.renderIcon(for: .x, size: 128)
        XCTAssertEqual(igIcon.size, CGSize(width: 128, height: 128))
        XCTAssertEqual(xIcon.size, CGSize(width: 128, height: 128))
        XCTAssertNotEqual(igIcon.pngData(), xIcon.pngData())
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

    func testBrowserAcceptsSecureWebAddressesOnly() {
        XCTAssertEqual(BrowserSession.destination(" example.org/path?x=1 ")?.absoluteString, "https://example.org/path?x=1")
        XCTAssertEqual(BrowserSession.destination("https://example.org")?.host, "example.org")
        for invalid in ["", "file:///private/file", "http://example.org", "javascript:alert(1)",
                        "https://user:password@example.org", "instagram://profile", "not a website"] {
            XCTAssertNil(BrowserSession.destination(invalid), invalid)
        }
    }

    func testBrowserIsolationAndLiveMediaFilters() async throws {
        let browser = BrowserSession()
        XCTAssertFalse(browser.page.configuration.websiteDataStore.isPersistent)
        let page = browser.page
        page.loadHTMLString("<main><video></video><img></main>", baseURL: URL(string:"https://example.org/"))
        for _ in 0..<100 {
            if !page.isLoading, page.url?.host == "example.org" { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let source = "['video','img'].map(tag => getComputedStyle(document.querySelector(tag)).display==='none')"
        let before = try await page.evaluateJavaScript(source)
        XCTAssertEqual(before as? [Bool], [true, false])
        browser.hideVideos = false
        browser.hideImages = true
        let after = try await page.evaluateJavaScript(source)
        XCTAssertEqual(after as? [Bool], [false, true])
        XCTAssertFalse(page.configuration.userContentController.userScripts.contains { $0.source.contains("socialiteX") })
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

    func testRankRenderedRepostsWithoutChangingNetworkAPIs() async throws {
        let stub = WKUserScript(source: """
            window.originalAPIs = [fetch, XMLHttpRequest.prototype.open, XMLHttpRequest.prototype.send];
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        let view = try await page(host: "x.com", html: "<main></main>",
                                  scripts: [stub] + XScriptLoader.makeUserScripts(configJSON: "{}"))
        let value = try await view.callAsyncJavaScript("""
            const main = document.querySelector("main");
            function add(id, person, likes, age) {
              const node=document.createElement("article");
              node.id = id;
              const label=person ? '<div><svg></svg><a href="/'+person+'">'+person+' reposted</a></div>' : "";
              node.innerHTML=label+'<div><a href="/test/status/'+id+'">'+age+'</a><div role="group"><button></button><button></button><button aria-label="'+likes+' Likes"></button></div></div>';
              main.appendChild(node);
            }
            add("original", null,0,"1m");
            add("old","a",90,"5d");
            add("other","b",1,"1h");
            add("new","a",30,"1h");
            add("quote",null,0,"1h");
            add("extra","a",20,"2h");
            function ids(limit,mode="following") {
              window.__SOCIALITE_X_UPDATE_CONFIG__({repostLimit:limit,mode});
              return Array.from(main.children).filter(n=>getComputedStyle(n).display!=="none").map(n=>n.id).join(",");
            }
            const apis=[fetch,XMLHttpRequest.prototype.open,XMLHttpRequest.prototype.send];
            const result=[ids(1),ids(2),ids(0),ids(-1),ids(0,"profile"), String(apis.every((v,i)=>v===originalAPIs[i]))];
            ids(1);
            document.getElementById("old").innerHTML="<div>New original</div>";
            await new Promise(r=>setTimeout(r,175));
            result.push(String(!document.getElementById("old").hasAttribute("data-socialite-repost")));
            return result;
            """, arguments: [:], in: nil, contentWorld: .page)
        let all = "original,old,other,new,quote,extra"
        XCTAssertEqual(value as? [String], [
            "original,other,new,quote","original,other,new,quote,extra","original,quote",all,all,"true","true"
        ])
    }

    func testUnreadBadgesOnlyMirrorTheSiteAndDoNotReadConversations() async throws {
        for host in ["www.instagram.com", "x.com"] {
            let instagram = host == "www.instagram.com"
            let stub = WKUserScript(source: """
                window.counts=[];
                const handler={postMessage(m){ if(m.type==="inboxCount") counts.push(m.increased === undefined ? m.count : -1) }};
                Object.defineProperty(window, "webkit", {value:{messageHandlers:{socialite:handler,socialiteX:handler}}});
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            let scripts = instagram ? InstagramScriptLoader.makeUserScripts(configJSON: "{}") : XScriptLoader.makeUserScripts(configJSON: "{}")
            let link = instagram ? "/direct/inbox/" : "/i/chat"
            let view = try await page(host: host, html: """
                <a href="\(link)"><span>2</span></a><main>99</main>
                """, scripts: [stub] + scripts)
            let result = try await view.callAsyncJavaScript("""
                const link = document.querySelector('a');
                const wait=()=>new Promise(r=>setTimeout(r,160));
                link.innerHTML='<div aria-label="Direct messaging – 3 new notifications">3</div>';
                await wait();
                link.firstElementChild.setAttribute("aria-label", "Direct messaging – 4 new notifications");
                await wait();
                link.innerHTML='<span>0</span>';
                await wait();
                window.__SOCIALITE_VISIBLE__(false);
                link.innerHTML='<span>5</span>';
                await wait();
                window.__SOCIALITE_VISIBLE__(true);
                await wait();
                return window.counts;
                """, arguments: [:], in: nil, contentWorld: .page)
            XCTAssertEqual(result as? [Int], [2,3,4,0,5], host)
        }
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

extension WebFilterTests {
    func testMobileAdsAndRecycledRows() async throws {
        let view = try await page(host: "x.com", html: """
            <ul>
              <li id="paid"><div role="article"><div></div><article role="none">
                <div><a href="/company">Company</a><div><a id="label" href="/company">Ad</a><button><svg></svg></button></div></div>
                <div>Offer</div>
              </article></div></li>
              <li id="other"><div role="article"><article role="none">
                <a href="/somebody">Ad</a><div><span>Ad</span></div><a href="/someone/status/2">1m</a>
              </article></div></li>
              <li id="card"><div role="article"><article role="none">
                <div><a href="https://example.org" target="_blank">Ad from example.org</a></div>
              </article></div></li>
            </ul>
            """, scripts: XScriptLoader.makeUserScripts(configJSON: "{}"))
        let result = try await view.callAsyncJavaScript("""
            const visible = id => getComputedStyle(document.getElementById(id)).display !== "none";
            const tick = () => new Promise(r => setTimeout(r,180));
            const states = [visible("paid"), visible("other"), visible("card")];
            const text = document.getElementById("label").firstChild;
            text.data = "Normal link";
            await tick();
            states.push(visible("paid"));
            text.data = "Anúncio";
            await tick();
            states.push(visible("paid"));
            window.__SOCIALITE_X_UPDATE_CONFIG__({hidePromotedAndWhoToFollow:false});
            states.push(visible("paid"),visible("card"));
            return states;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [Bool], [false,true,false,true,false,true,true])
    }

    func testStoryOpensBeforeNextCleanupAndKeepsSiteStyles() async throws {
        let view = try await page(host: "www.instagram.com", html: """
            <body style="height:90%;overflow:auto"><main><article><img id="photo"
            src="data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw=="
            style="width:100vw;height:100vh"></article></main></body>
            """, scripts: InstagramScriptLoader.makeUserScripts(configJSON: #"{"mode":"stories"}"#))
        let result = try await view.callAsyncJavaScript("""
            const photo = document.querySelector("#photo");
            const tray = () => document.documentElement.hasAttribute("data-socialite-tray");
            const hidden = !photo.getClientRects().length;
            history.pushState({}, "", "/stories/test/42/");
            const opened = !tray() && photo.getClientRects().length > 0;
            await photo.decode();
            await new Promise(r => setTimeout(r,180));
            const displayed = photo.naturalWidth === 1 && photo.getClientRects().length > 0;
            const preserved = document.body.style.overflow === "auto" && document.body.style.height === "90%";
            history.replaceState({}, "", "/");
            await new Promise(r => setTimeout(r,180));
            return [hidden,opened,displayed,preserved,tray() && !photo.getClientRects().length];
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [Bool], [true,true,true,true,true])
    }
}

extension WebFilterTests {
    func testStoryRetriesOnlyFailedForegroundMediaOnceAndCancelsOnExit() async throws {
        let view = try await page(host: "www.instagram.com", html: """
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <style>video,img{position:fixed;inset:0;width:100vw;height:100vh}</style>
            <video id="movie"></video><video id="paused"></video>
            <img id="photo"><img id="next" style="left:105vw">
            """, scripts: InstagramScriptLoader.makeUserScripts(configJSON: #"{"mode":"stories"}"#))
        let result = try await view.callAsyncJavaScript("""
            const [movie,paused,photo,next] = document.querySelectorAll("video,img");
            const counts = [0,0,0,0];
            let src = "https://media.invalid/file";
            // Simulate WebKit's error state without contacting the network.
            [movie,paused,photo,next].forEach((el,i) => {
              Object.defineProperty(el, "currentSrc", {get: () => src});
              if (el.tagName === "VIDEO") {
                Object.defineProperty(el, "error", {value: i===0 ? {code:2} : null});
                el.load = () => counts[i]++;
              } else {
                el.setAttribute = () => counts[i]++;
              }
            });
            const fail = () => movie.dispatchEvent(new Event("error"));
            const tick = () => new Promise(r => setTimeout(r,420));
            history.pushState({}, "", "/stories/test/1/");
            fail(); await tick(); fail(); await tick();
            const first = counts.join(",");
            src += "2";
            fail(); history.replaceState({}, "", "/stories/test/2/");
            window.__SOCIALITE_VISIBLE__(false);
            await tick();
            const background = counts.join(",");
            window.__SOCIALITE_VISIBLE__(true);
            fail(); await tick();
            const resumed = counts.join(",");
            src += "3";
            fail(); history.replaceState({}, "", "/");
            await tick();
            return [first,background,resumed,counts.join(",")];
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [String], ["1,0,1,0","1,0,1,0","2,0,2,0","2,0,2,0"])
    }
}

extension WebFilterTests {
    func testInboxOnlyRestoresFromInstagramHome() {
        for url in ["https://www.instagram.com/", "https://instagram.com/?variant=following"] {
            XCTAssertTrue(InstagramWebViewStore.inboxNeedsRestore(URL(string: url)!))
        }
        for url in ["https://www.instagram.com/direct/inbox/", "https://www.instagram.com/direct/t/42/",
                    "https://www.instagram.com/accounts/login/", "https://example.org/"] {
            XCTAssertFalse(InstagramWebViewStore.inboxNeedsRestore(URL(string: url)!))
        }
    }

    func testStoryRecoveryOnlyForUnexpectedReturnAndSameAccount() async throws {
        let stub = WKUserScript(source: """
            window.events = [];
            const handler = {postMessage(m){ if(m.type === "storyUnavailable") events.push(m.name) }};
            Object.defineProperty(window, "webkit", {value:{messageHandlers:{socialite:handler}}});
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        let view = try await page(host: "www.instagram.com", html: """
            <main>
            <div role="button" onclick="history.pushState({}, '', '/stories/alice/')"><canvas></canvas>alice</div>
            <div role="button" onclick="history.pushState({}, '', '/stories/bob/')"><canvas></canvas>bob</div>
            </main>
            """, scripts: [stub] + InstagramScriptLoader.makeUserScripts(configJSON: #"{"mode":"stories"}"#))
        let result = try await view.callAsyncJavaScript("""
            const open = window.__SOCIALITE_REOPEN_STORY__;
            const main = document.querySelector('main');
            const wait = () => new Promise(r=>setTimeout(r,145));
            main.firstElementChild.click();
            history.replaceState({}, "", "/");
            await wait();
            main.prepend(main.lastElementChild);
            const missing = open("unknown");
            const retry = open("alice") && location.pathname === "/stories/alice/";
            document.dispatchEvent(new Event("pointerdown"));
            history.replaceState({}, "", "/");
            await wait();
            main.firstElementChild.click();
            window.__SOCIALITE_VISIBLE__(false);
            history.replaceState({}, "", "/");
            window.__SOCIALITE_VISIBLE__(true);
            await wait();
            main.append(main.lastElementChild.cloneNode(true));
            const ambiguous = open("alice");
            return [!missing, retry, events.join(",")==="alice", !ambiguous];
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [Bool], [true,true,true,true])
    }
}

extension WebFilterTests {
    func testSearchDestinationsAndHandles() throws {
        for network in SocialPlatformID.allCases {
            for invalid in ["", "@", "@../", "@name/other", "@name?x", "@name#x", "@%2F", "@explore", "@a b"] {
                XCTAssertNil(ProfileSearchSession.profileURL(invalid, platform: network), invalid)
            }
            let url = ProfileSearchSession.resultsURL("a+b &f=live", platform: network)
            XCTAssertTrue(ProfileSearchSession.isResults(url, platform: network))
            XCTAssertFalse(ProfileSearchSession.isResults(URL(string:"https://example.org/search?f=user")!, platform: network))
        }
        XCTAssertEqual(ProfileSearchSession.profileURL(" @a.b_2 ", platform: .instagram)?.absoluteString, "https://www.instagram.com/a.b_2/")
        XCTAssertEqual(ProfileSearchSession.profileURL("@nasa", platform: .x)?.absoluteString, "https://x.com/nasa")
        XCTAssertNil(ProfileSearchSession.profileURL("@a.b", platform: .x))
        XCTAssertNil(ProfileSearchSession.profileURL("@home", platform: .x))
        XCTAssertNil(ProfileSearchSession.profileURL("@a..b", platform: .instagram))
        let url = ProfileSearchSession.resultsURL("a+b &f=live", platform: .x)
        XCTAssertEqual(url.query, "q=a%2Bb%20%26f%3Dlive&f=user")
        XCTAssertFalse(ProfileSearchSession.isResults(URL(string:"https://x.com/search?f=user&f=live")!, platform: .x))
        XCTAssertFalse(ProfileSearchSession.isResults(URL(string:"https://www.instagram.com/explore/")!, platform: .instagram))
    }

    func testInstagramSearchUsesNativeInputEventAndKeepsProfilesVisible() async throws {
        let settings = FilterSettings()
        let html = """
            <main><nav><div><div><div><label><input type="search"></label></div></div>Cancel</div>
            <a id="person" href="/test/">Test</a><a id="topic" href="/explore/tags/test/">Tag</a></nav></main>
            """
        let view = try await page(host: "www.instagram.com", html: html, scripts:
            InstagramScriptLoader.makeUserScripts(configJSON: settings.scriptConfigJSON(for: .profile, searching: true)))
        _ = try await view.evaluateJavaScript("""
            history.pushState({}, '', '/explore/search/');
            document.addEventListener('input', e => window.received = e.target.value);
            """)
        let term = "a' + alert(1) + '"
        let ok = try await view.callAsyncJavaScript(ProfileSearchSession.enterQuery, arguments: ["term":term], in:nil, contentWorld:.page)
        XCTAssertEqual(ok as? Bool, true)
        try await Task.sleep(for: .milliseconds(180))
        let result = try await view.evaluateJavaScript("""
            history.pushState({}, '', '/explore/');
            [location.pathname, window.received, ...['input','#person','#topic'].map(s=>String(document.querySelector(s).getClientRects().length>0))]
            """)
        XCTAssertEqual(result as? [String], ["/explore/search/",term,"false","true","false"])
        let ordinary = try await page(host: "www.instagram.com", html: html, scripts:
            InstagramScriptLoader.makeUserScripts(configJSON: settings.scriptConfigJSON(for: .profile)))
        let path = try await ordinary.evaluateJavaScript("history.pushState({}, '', '/explore/search/'); location.pathname")
        XCTAssertEqual(path as? String, "/")
    }

    func testXSearchBlocksOtherResultsButRestoresProfilePosts() async throws {
        let view = try await page(host: "x.com", html: """
            <header><div role="tablist">Top</div></header><a href="/test">Test</a><article>A post</article>
            """, scripts: XScriptLoader.makeUserScripts(configJSON: FilterSettings().xScriptConfigJSON(for: .profile, searching: true)))
        let result = try await view.callAsyncJavaScript("""
            const visible = tag => document.querySelector(tag).getClientRects().length>0;
            const wait = () => new Promise(r=>setTimeout(r,180));
            history.pushState({}, '', '/search?q=test&f=user');
            history.pushState({}, '', '/search?q=test&f=live');
            await wait();
            let first = [location.search.endsWith('f=user'),visible('a'),visible('article'),visible('header')];
            history.pushState({}, '', '/test');
            await wait();
            return [...first, visible('article'),visible('header')];
            """,arguments:[:],in:nil,contentWorld:.page)
        XCTAssertEqual(result as? [Bool], [true,true,false,false,true,true])
    }
}

extension WebFilterTests {
    func testDemoExercisesFiltersWithoutSharingTheLiveSession() async throws {
        for network in SocialPlatformID.allCases {
            let filtered = SampleFeed(platform: network, hideSponsored: true, photosOnly: true, reposts: .best)
            let view = filtered.makePage()
            view.frame = CGRect(x: 0, y: 0, width: 375, height: 720)
            XCTAssertFalse(view.configuration.websiteDataStore.isPersistent)
            for _ in 0..<100 {
                if !view.isLoading && view.url?.host != nil { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            let read = "Array.from(document.querySelectorAll('article')).map(a=>getComputedStyle(a).display !== 'none')"
            let first = try await view.evaluateJavaScript(read)
            XCTAssertEqual(first as? [Bool], network == .instagram ? [true,false,false,true] : [true,false,false,true,true])
            SampleFeed(platform: network, hideSponsored: false, photosOnly: false, reposts: .all).apply(to: view)
            let all = try await view.evaluateJavaScript(read)
            XCTAssertEqual(all as? [Bool], Array(repeating: true, count: network == .instagram ? 4 : 5))
            let resources = try await view.evaluateJavaScript("performance.getEntriesByType('resource').length")
            XCTAssertEqual(resources as? Int, 0)
        }
    }
}
