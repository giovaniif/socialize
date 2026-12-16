(function () {
  "use strict";

  if (window.__SOCIALITE_INSTALLED__) {
    return;
  }
  window.__SOCIALITE_INSTALLED__ = true;

  var config = Object.assign(
    {
      mode: "following",
      blockReelsAndExplore: true,
      photosOnlyInFeed: true,
      hideSuggestedAndAds: true,
      hideAppBanners: true,
      hideInstagramNavBar: true,
      allowSingleDMReel: false,
    },
    window.__SOCIALITE_CONFIG__ || {}
  );

  // Multilingual labels for resilient detection (EN, PT, ES, FR, DE).
  var FOLLOW_LABELS = new Set([
    "follow",
    "seguir",
    "suivre",
    "folgen",
    "segui",
  ]);

  var SUGGESTED_PHRASES = [
    "suggested for you",
    "suggested posts",
    "suggested reels",
    "because you watched",
    "because you liked",
    "because you follow",
    "sponsored",
    "paid partnership",
    "sugestões para você",
    "publicações sugeridas",
    "reels sugeridos",
    "patrocinado",
    "publicidade",
    "parceria paga",
    "sugerencias para ti",
    "publicaciones sugeridas",
    "suggestions pour vous",
    "sponsorisé",
    "vorschläge für dich",
    "gesponsert",
  ];

  var APP_BANNER_PHRASES = [
    "use the instagram app",
    "open in the instagram app",
    "open in instagram",
    "get the instagram app",
    "switch to the app",
    "open app",
    "use app",
    "usar o app do instagram",
    "abrir no app",
    "abrir no instagram",
    "baixar o app",
    "usar o aplicativo",
    "abrir en la app",
    "usar la app",
  ];

  var AUTH_PREFIXES = [
    "/accounts/",
    "/auth_platform",
    "/challenge",
    "/checkpoint",
    "/two_factor",
    "/login",
    "/fxcal",
    "/consent",
    "/privacy",
    "/session",
    "/oauth",
  ];

  var STYLE_ID = "socialite-dynamic-style";
  var cleanTimer = null;
  var lastAppliedCSS = null;
  var lastReportedStoriesHeight = 0;
  var lastReportedOverlay = false;
  var lastReportedProfilePath = null;
  var isCleaning = false;
  var countedNodes = new WeakSet();

  function postMessage(payload) {
    try {
      if (
        window.webkit &&
        window.webkit.messageHandlers &&
        window.webkit.messageHandlers.socialite
      ) {
        window.webkit.messageHandlers.socialite.postMessage(payload);
      }
    } catch (_) {}
  }

  function reportBlocked(category, reason, node) {
    if (node) {
      if (countedNodes.has(node)) {
        return;
      }
      countedNodes.add(node);
    }
    postMessage({
      type: "blocked",
      category: category,
      reason: reason || "",
    });
  }

  function isAuthContext() {
    var path = (window.location.pathname || "/").toLowerCase();
    for (var i = 0; i < AUTH_PREFIXES.length; i++) {
      if (path.indexOf(AUTH_PREFIXES[i]) === 0) {
        return true;
      }
    }
    // Also pause aggressive hiding if Instagram renders an inline login wall.
    if (
      document.querySelector('input[name="username"], input[name="password"]')
    ) {
      return true;
    }
    return false;
  }

  function isBlockedPath(rawURL) {
    if (!config.blockReelsAndExplore) {
      return null;
    }
    try {
      var parsed = new URL(rawURL, window.location.origin);
      var path = (parsed.pathname || "/").toLowerCase();

      if (path === "/reels" || path.indexOf("/reels/") === 0) {
        return "Reels are blocked";
      }
      if (
        path === "/explore" ||
        path.indexOf("/explore/") === 0 ||
        path === "/discover" ||
        path.indexOf("/discover/") === 0
      ) {
        return "Explore is blocked";
      }

      var parts = path.split("/").filter(Boolean);
      if (parts.length >= 2 && parts[1] === "reels") {
        return "Profile Reels are blocked";
      }

      if (path === "/reel" || path.indexOf("/reel/") === 0) {
        if (config.allowSingleDMReel && config.mode === "dms") {
          return null;
        }
        return "Reels are blocked";
      }
    } catch (_) {}
    return null;
  }

  function needsFollowingRedirect(rawURL) {
    if (config.mode !== "following") {
      return false;
    }
    try {
      var parsed = new URL(rawURL, window.location.origin);
      var path = (parsed.pathname || "/").toLowerCase();
      if (path === "/") {
        return parsed.searchParams.get("variant") !== "following";
      }
    } catch (_) {}
    return false;
  }

  // -------------------------------------------------------------------------
  // Layer 2: SPA History & Smart App Banner Guard
  // -------------------------------------------------------------------------
  function installHistoryGuard() {
    var origPush = history.pushState;
    var origReplace = history.replaceState;

    function guarded(origFn) {
      return function (state, title, url) {
        if (typeof url === "string" && url.length > 0) {
          var blockReason = isBlockedPath(url);
          if (blockReason) {
            reportBlocked("navigation", blockReason);
            return;
          }
          if (needsFollowingRedirect(url) && !isAuthContext()) {
            window.location.replace(
              "https://www.instagram.com/?variant=following"
            );
            return;
          }
        }
        var result = origFn.apply(this, arguments);
        scheduleClean();
        return result;
      };
    }

    history.pushState = guarded(origPush);
    history.replaceState = guarded(origReplace);

    window.addEventListener("popstate", function () {
      var blockReason = isBlockedPath(window.location.href);
      if (blockReason) {
        reportBlocked("navigation", blockReason);
        var fallback =
          config.mode === "dms"
            ? "https://www.instagram.com/direct/inbox/"
            : config.mode === "stories"
              ? "https://www.instagram.com/"
              : "https://www.instagram.com/?variant=following";
        window.location.replace(fallback);
        return;
      }
      scheduleClean();
    });
  }

  // Strip Apple Smart App Banner meta tags early.
  function removeSmartBannerMeta() {
    if (!config.hideAppBanners) return;
    var metas = document.querySelectorAll('meta[name="apple-itunes-app"]');
    metas.forEach(function (m) {
      m.remove();
    });
  }

  // -------------------------------------------------------------------------
  // Layer 3a: Resilient Dynamic CSS
  // -------------------------------------------------------------------------
  function buildCSS() {
    var rules = [];

    rules.push('[data-socialite-hidden="1"] { display: none !important; }');

    if (config.blockReelsAndExplore) {
      rules.push(
        [
          'a[href="/reels/"]',
          'a[href^="/reels/"]',
          'a[href="/explore/"]',
          'a[href^="/explore/"]',
          'a[href="/discover/"]',
          'a[href^="/discover/"]',
          'a[href$="/reels/"]',
          'a[href*="threads.net"]',
          'a[href*="threads.com"]',
          'a[href*="meta.ai"]',
          'div[role="tab"]:has(svg[aria-label="Reels"])',
          'div[role="tab"]:has(svg[aria-label="Clips"])',
          'a:has(svg[aria-label="Reels"])',
          'a:has(svg[aria-label="Explore"])',
          'a:has(svg[aria-label="Explorar"])',
          'a:has(svg[aria-label="Meta AI"])',
        ].join(", ") + " { display: none !important; }"
      );
    }

    if (config.hideAppBanners) {
      rules.push(
        [
          'a[href*="/download/"]',
          'a[href*="apps.apple.com"]',
          'a[href*="itunes.apple.com"]',
          '[aria-label*="Open app" i]',
          '[aria-label*="Use the app" i]',
          '[aria-label*="Abrir no app" i]',
        ].join(", ") + " { display: none !important; }"
      );
    }

    return rules.join("\n");
  }

  function applyStyle() {
    var root = document.head || document.documentElement;
    if (!root) return;

    var nextCSS = isAuthContext() ? "" : buildCSS();
    var style = document.getElementById(STYLE_ID);
    if (style && lastAppliedCSS === nextCSS) {
      return;
    }

    if (!style) {
      style = document.createElement("style");
      style.id = STYLE_ID;
      root.appendChild(style);
    }
    style.textContent = nextCSS;
    lastAppliedCSS = nextCSS;
  }

  // -------------------------------------------------------------------------
  // Layer 3b: Structural & Multilingual DOM Purifier
  // -------------------------------------------------------------------------
  function hideNode(node, category, reason) {
    if (!node || node.getAttribute("data-socialite-hidden") === "1") {
      return;
    }
    node.setAttribute("data-socialite-hidden", "1");
    if (category) {
      reportBlocked(category, reason, node);
    }
  }

  function resetAllHiddenNodes() {
    var hidden = document.querySelectorAll('[data-socialite-hidden="1"]');
    hidden.forEach(function (el) {
      el.removeAttribute("data-socialite-hidden");
    });
  }

  var APP_BUTTON_LABELS = new Set([
    "open instagram",
    "open app",
    "open in app",
    "use app",
    "use the app",
    "use the instagram app",
    "get the app",
    "abrir o instagram",
    "abrir no app",
    "usar o app",
    "baixar o app",
    "abrir instagram",
  ]);

  var RESERVED_PATHS = new Set([
    "",
    "explore",
    "reels",
    "reel",
    "direct",
    "stories",
    "accounts",
    "create",
    "p",
    "tv",
    "discover",
    "legal",
    "about",
    "developer",
    "privacy",
    "notifications",
    "activity",
    "inbox",
    "settings",
    "saved",
    "tagged",
    "archive",
    "nametag",
    "your_activity",
    "help",
    "terms",
    "web",
    "lite",
    "download",
    "press",
    "jobs",
    "api",
    "ads",
    "meta",
    "threads",
    "locations",
    "session",
    "sessions",
    "security",
    "challenge",
    "checkpoint",
    "login",
    "fxcal",
  ]);

  function reportProfilePathIfValid(href) {
    if (!href || lastReportedProfilePath) return false;
    var match = href.match(/^\/([a-zA-Z0-9._]{1,30})\/?$/);
    if (!match) return false;
    var slug = match[1].toLowerCase();
    if (RESERVED_PATHS.has(slug)) return false;
    var normalized = "/" + match[1] + "/";
    lastReportedProfilePath = normalized;
    postMessage({ type: "profilePath", path: normalized });
    return true;
  }

  function extractProfilePathFromContainer(container) {
    if (!container || lastReportedProfilePath) return;
    // ONLY match the profile link that contains the user's avatar <img> or Profile aria-label.
    // This prevents ever picking /notifications/ (heart icon), /explore/, /reels/, or /direct/.
    var links = container.querySelectorAll('a[href^="/"]');
    for (var i = 0; i < links.length; i++) {
      var link = links[i];
      var hasAvatarImg = link.querySelector("img") !== null;
      var hasProfileLabel =
        link.querySelector(
          'svg[aria-label="Profile"], svg[aria-label="Perfil"], img[alt*="profile" i], img[alt*="perfil" i]'
        ) !== null;
      if (!hasAvatarImg && !hasProfileLabel) continue;
      if (reportProfilePathIfValid(link.getAttribute("href") || "")) {
        return;
      }
    }
  }

  function detectOwnProfileFallback() {
    if (lastReportedProfilePath) return;
    // 1. Check for own profile avatar link in non-article navigation chrome.
    var avatarImgs = document.querySelectorAll(
      'a[href^="/"] img[alt*="profile picture" i], a[href^="/"] img[alt*="foto do perfil" i]'
    );
    for (var i = 0; i < avatarImgs.length; i++) {
      var anchor = avatarImgs[i].closest('a[href^="/"]');
      if (!anchor || anchor.closest("article") || anchor.closest("main")) continue;
      if (reportProfilePathIfValid(anchor.getAttribute("href") || "")) {
        return;
      }
    }

    // 2. Fallback: parse Instagram's embedded PolarisViewer / viewer JSON in inline scripts.
    try {
      var scripts = document.querySelectorAll('script[type="application/json"]');
      for (var s = 0; s < scripts.length; s++) {
        var raw = scripts[s].textContent || "";
        if (raw.indexOf('"username"') === -1) continue;
        if (
          raw.indexOf("PolarisViewer") === -1 &&
          raw.indexOf('"viewerId"') === -1 &&
          raw.indexOf('"has_profile_pic"') === -1
        ) {
          continue;
        }
        var m = raw.match(/"username"\s*:\s*"([a-zA-Z0-9._]{1,30})"/);
        if (m && reportProfilePathIfValid("/" + m[1] + "/")) {
          return;
        }
      }
    } catch (_) {}
  }

  function hideInstagramBottomNav() {
    if (!config.hideInstagramNavBar) return;
    var path = (window.location.pathname || "/").toLowerCase();
    // Never touch navigation inside fullscreen Story viewer.
    if (path.indexOf("/stories/") === 0) return;

    function findOutermostFixedBar(el) {
      var target = el;
      var cur = el;
      for (var depth = 0; depth < 6 && cur && cur !== document.body; depth++) {
        if (cur.querySelector("main, article, textarea, [contenteditable='true']")) {
          break;
        }
        var rect = cur.getBoundingClientRect();
        if (rect.height > 110) {
          break;
        }
        var style = window.getComputedStyle(cur);
        if (style.position === "fixed" || style.position === "sticky") {
          target = cur;
        }
        cur = cur.parentElement;
      }
      return target;
    }

    function maybeHideBar(el) {
      if (!el) return false;
      extractProfilePathFromContainer(el);
      if (el.getAttribute("data-socialite-hidden") === "1") return false;
      if (el.querySelector("main, article, textarea, [contenteditable='true']")) {
        return false;
      }
      var hasMultipleCoreLinks =
        el.querySelector('a[href="/"], svg[aria-label="Home"], svg[aria-label="Início"]') &&
        el.querySelector(
          'a[href*="/direct/"], a[href*="/explore/"], a[href*="/reels/"], svg[aria-label="Direct"], svg[aria-label="Messenger"], svg[aria-label="Reels"]'
        );
      if (!hasMultipleCoreLinks) return false;

      var rect = el.getBoundingClientRect();
      var isFullWidthBar =
        rect.height >= 36 &&
        rect.height <= 100 &&
        rect.width >= window.innerWidth * 0.8;
      var isBottomAnchored = rect.bottom >= window.innerHeight - 160;
      if (isFullWidthBar && isBottomAnchored) {
        var wrapper = findOutermostFixedBar(el);
        hideNode(wrapper);
        hideNode(el);
        return true;
      }
      return false;
    }

    // 1. Semantic nav/tablist containers
    var semanticCandidates = document.querySelectorAll(
      'nav, div[role="tablist"], div[role="navigation"]'
    );
    semanticCandidates.forEach(function (el) {
      maybeHideBar(el);
    });

    // 2. Div-based mobile bottom bar (Instagram mobile web often omits <nav>/role)
    var anchors = document.querySelectorAll(
      'a[href="/"], a[href*="/direct/inbox"], svg[aria-label="Home"], svg[aria-label="Início"]'
    );
    anchors.forEach(function (anchor) {
      var cur = anchor.parentElement;
      for (var depth = 0; depth < 7 && cur && cur !== document.body; depth++) {
        if (maybeHideBar(cur)) {
          break;
        }
        cur = cur.parentElement;
      }
    });
  }

  function hideAppNagBanners() {
    if (!config.hideAppBanners) return;

    // 1. Hide standalone "Open Instagram" / "Open App" CTA buttons cleanly
    //    without hiding sibling "Log In or Sign Up" links.
    var buttons = document.querySelectorAll('a, button, div[role="button"]');
    buttons.forEach(function (btn) {
      if (btn.getAttribute("data-socialite-hidden") === "1") return;
      var label = (btn.textContent || "").trim().toLowerCase();
      if (APP_BUTTON_LABELS.has(label)) {
        hideNode(btn, "appBanner", "Hid Open-in-App button");
      }
    });

    // 2. Look for modal sheets or top/bottom sticky banners pushing the native app.
    var dialogs = document.querySelectorAll(
      '[role="dialog"], [role="banner"], div[style*="position: fixed"], header ~ div'
    );
    dialogs.forEach(function (el) {
      if (el.getAttribute("data-socialite-hidden") === "1") return;
      // Never hide login forms, 2FA inputs, or message composers.
      if (
        el.querySelector(
          'input[name="username"], input[name="password"], textarea, [contenteditable="true"]'
        )
      ) {
        return;
      }

      var text = (el.innerText || "").toLowerCase();
      if (!text || text.length > 350) return;

      for (var i = 0; i < APP_BANNER_PHRASES.length; i++) {
        if (text.indexOf(APP_BANNER_PHRASES[i]) !== -1) {
          // Make sure we don't accidentally hide the entire page wrapper.
          if (el.querySelector("main, article")) return;
          hideNode(el, "appBanner", "Hid Open-in-App banner");
          return;
        }
      }
    });
  }

  function articleHasFollowButton(article) {
    // A post from someone you already follow NEVER has a "Follow" button in its header.
    var header = article.querySelector("header") || article;
    var buttons = header.querySelectorAll('button, div[role="button"]');
    for (var i = 0; i < buttons.length; i++) {
      var label = (buttons[i].textContent || "").trim().toLowerCase();
      if (FOLLOW_LABELS.has(label)) {
        return true;
      }
    }
    return false;
  }

  function articleContainsSuggestedText(article) {
    // Check header & small caption spans first to avoid false positives in user captions.
    var header = article.querySelector("header");
    var topText = header ? (header.innerText || "").toLowerCase() : "";
    for (var i = 0; i < SUGGESTED_PHRASES.length; i++) {
      if (topText.indexOf(SUGGESTED_PHRASES[i]) !== -1) {
        return true;
      }
    }

    // Check top-level non-caption labels (e.g., "Suggested for you" above the header).
    var spans = article.querySelectorAll("span");
    var limit = Math.min(spans.length, 16);
    for (var j = 0; j < limit; j++) {
      var t = (spans[j].textContent || "").trim().toLowerCase();
      if (!t || t.length > 48) continue;
      for (var k = 0; k < SUGGESTED_PHRASES.length; k++) {
        if (t === SUGGESTED_PHRASES[k]) {
          return true;
        }
      }
    }
    return false;
  }

  function articleIsVideoOnly(article) {
    var hasVideo = article.querySelector("video") !== null;
    if (!hasVideo) return false;
    // If it's a carousel with multiple photo slides, check if it has next/prev carousel items with images.
    var carouselImgs = article.querySelectorAll('ul li img[src*="scontent"]');
    if (carouselImgs.length > 0) {
      return false;
    }
    return true;
  }

  function hideFollowingTopHeader() {
    // Because our unified Feed puts Instagram's header + Stories tray directly above
    // the Following feed, hide the duplicate "< Following + ♡" header inside the Following WebView.
    var topCandidates = document.querySelectorAll("header, div, nav");
    for (var i = 0; i < topCandidates.length; i++) {
      var el = topCandidates[i];
      if (el.getAttribute("data-socialite-hidden") === "1") continue;
      if (el.querySelector("article, main")) continue;

      var rect = el.getBoundingClientRect();
      if (rect.top < -4 || rect.top > 16 || rect.height < 36 || rect.height > 72) {
        continue;
      }
      if (rect.width < window.innerWidth * 0.85) continue;

      var text = (el.innerText || "").trim().toLowerCase();
      var hasFollowingTitle =
        text === "following" ||
        text === "seguindo" ||
        text === "siguiendo" ||
        text.indexOf("following") === 0 ||
        text.indexOf("seguindo") === 0;
      var style = window.getComputedStyle(el);
      var isTopBar =
        style.position === "fixed" ||
        style.position === "sticky" ||
        el.tagName === "HEADER";

      if (hasFollowingTitle && isTopBar) {
        hideNode(el);
        // Collapse any sibling spacer reserving height for the hidden fixed header.
        var next = el.nextElementSibling;
        if (next && !next.querySelector("article")) {
          var nextRect = next.getBoundingClientRect();
          if (nextRect.height >= 24 && nextRect.height <= 90 && (next.innerText || "").trim() === "") {
            hideNode(next);
          }
        }
        break;
      }
    }
  }

  function collapseFollowingTopGap() {
    if (document.documentElement.getAttribute("data-socialite-top-gap-fixed") === "1") {
      return;
    }

    var firstArticle = document.querySelector('article:not([data-socialite-hidden="1"])');
    if (!firstArticle) return;

    var docTop = firstArticle.getBoundingClientRect().top + window.scrollY;
    if (docTop <= 14) {
      document.documentElement.setAttribute("data-socialite-top-gap-fixed", "1");
      return;
    }

    // 1. Walk up ancestors and clear padding/margin reserving space for the hidden top header.
    var cur = firstArticle;
    while (cur && cur !== document.body) {
      var cs = window.getComputedStyle(cur);
      var pt = parseFloat(cs.paddingTop) || 0;
      var mt = parseFloat(cs.marginTop) || 0;
      if (pt >= 24 && pt <= 100) {
        cur.style.paddingTop = "0px";
      }
      if (mt >= 24 && mt <= 100) {
        cur.style.marginTop = "0px";
      }
      // Also hide empty sibling spacer divs immediately preceding feed sections.
      var prev = cur.previousElementSibling;
      if (prev && prev.getAttribute("data-socialite-hidden") !== "1" && !prev.querySelector("article, img")) {
        var pr = prev.getBoundingClientRect();
        if (pr.height >= 24 && pr.height <= 90 && (prev.innerText || "").trim() === "") {
          hideNode(prev);
        }
      }
      cur = cur.parentElement;
    }

    // 2. Re-measure and pull the feed container flush if a flex/min-height gap remains.
    var remaining = firstArticle.getBoundingClientRect().top + window.scrollY;
    if (remaining > 14 && remaining <= 120) {
      var target = document.querySelector("main") || firstArticle.parentElement;
      if (target) {
        target.style.marginTop = "-" + Math.round(remaining - 4) + "px";
      }
    }

    document.documentElement.setAttribute("data-socialite-top-gap-fixed", "1");
  }

  function cleanFollowingFeed() {
    var path = (window.location.pathname || "/").toLowerCase();
    if (path !== "/") return;

    hideFollowingTopHeader();
    collapseFollowingTopGap();

    var articles = document.querySelectorAll("article");
    articles.forEach(function (article) {
      if (article.getAttribute("data-socialite-hidden") === "1") return;

      // 1. Hide Suggested / Non-Followed / Sponsored posts (always strips strangers & ads)
      if (config.hideSuggestedAndAds) {
        if (
          articleHasFollowButton(article) ||
          articleContainsSuggestedText(article)
        ) {
          hideNode(article, "suggested", "Hid suggested/ad post");
          return;
        }
      }

      // 2. Optional Photos-Only mode: hide videos/reels even from followed accounts
      if (config.photosOnlyInFeed) {
        var hasReelLink = article.querySelector(
          'a[href*="/reel/"], a[href*="/reels/"], svg[aria-label="Reels"], svg[aria-label="Clip"]'
        );
        if (hasReelLink || articleIsVideoOnly(article)) {
          hideNode(article, "video", "Hid video post (Photos only)");
          return;
        }
      }
    });

    // Hide standalone "Suggested Posts" / "Suggested for you" divider blocks below chronological posts.
    if (config.hideSuggestedAndAds) {
      var headings = document.querySelectorAll("main span, main h3, main h4");
      headings.forEach(function (el) {
        var txt = (el.textContent || "").trim().toLowerCase();
        if (
          txt === "suggested posts" ||
          txt === "suggested for you" ||
          txt === "publicações sugeridas" ||
          txt === "sugestões para você" ||
          txt === "suggested reels"
        ) {
          var block = el.closest("div[role='presentation']") || el.parentElement;
          if (block && block.tagName !== "MAIN" && block.tagName !== "BODY") {
            hideNode(block, "suggested", "Hid Suggested Posts banner");
          }
        }
      });
    }
  }

  function cleanStoriesOnlyView() {
    var path = (window.location.pathname || "/").toLowerCase();

    // Detect if Instagram opened an in-page dialog (e.g. Create Post / Notifications / Menu)
    var hasDialog = document.querySelector('[role="dialog"]') !== null;
    if (hasDialog !== lastReportedOverlay) {
      lastReportedOverlay = hasDialog;
      postMessage({ type: "storiesOverlay", open: hasDialog });
    }

    // Only strip the feed when on home ("/") with no full-screen modal open.
    if (path !== "/" || hasDialog) {
      document.documentElement.style.overflow = "";
      document.body.style.overflow = "";
      document.documentElement.style.height = "";
      document.body.style.height = "";
      return;
    }

    document.documentElement.style.overflow = "hidden";
    document.body.style.overflow = "hidden";
    document.documentElement.style.height = "100%";
    document.body.style.height = "100%";

    var main = document.querySelector("main") || document.body;
    if (!main) return;

    // Hide every feed post (<article>) below the Stories tray.
    var articles = main.querySelectorAll("article");
    articles.forEach(function (article) {
      hideNode(article);
    });

    // Also hide "Suggested for you" / feed promo sections below stories.
    var feedDividers = main.querySelectorAll("div");
    feedDividers.forEach(function (div) {
      if (div.getAttribute("data-socialite-hidden") === "1") return;
      if (
        div.querySelector(
          'button[aria-label*="Story" i], button[aria-label*="História" i], canvas, a[href*="/stories/"]'
        )
      ) {
        return;
      }
      var text = (div.innerText || "").trim().toLowerCase();
      if (
        text === "suggested for you" ||
        text === "suggested posts" ||
        text === "sugestões para você" ||
        text === "publicações sugeridas"
      ) {
        hideNode(div);
      }
    });

    // Hide any bottom-anchored fixed banner/toast (e.g. cookie/app/nav bar with "×")
    // that would overlap the Story circles inside the compact Stories strip.
    var allDivs = document.querySelectorAll("body div, body section");
    for (var f = 0; f < allDivs.length; f++) {
      var candidate = allDivs[f];
      if (candidate.getAttribute("data-socialite-hidden") === "1") continue;
      if (
        candidate.querySelector(
          'button[aria-label*="Story" i], button[aria-label*="História" i], canvas, main, article'
        )
      ) {
        continue;
      }
      var cs = window.getComputedStyle(candidate);
      if (cs.position === "fixed") {
        var r = candidate.getBoundingClientRect();
        // Keep only the top Instagram header (top <= 10); hide any fixed overlay below it.
        if (r.top > 40 && r.height > 12 && r.height < 120) {
          hideNode(candidate);
        }
      }
    }

    // Measure the exact bottom of the Stories tray (including usernames below the rings).
    var storyItem = main.querySelector(
      'button[aria-label*="Story" i], button[aria-label*="História" i], div[role="menu"] li, main canvas'
    );
    if (storyItem) {
      var trayContainer =
        storyItem.closest('div[role="menu"]') ||
        storyItem.closest("ul") ||
        storyItem.closest("section") ||
        storyItem.parentElement;
      if (trayContainer) {
        var bottom = Math.ceil(trayContainer.getBoundingClientRect().bottom) + 14;
        if (bottom >= 145 && bottom <= 230 && Math.abs(bottom - lastReportedStoriesHeight) >= 3) {
          lastReportedStoriesHeight = bottom;
          postMessage({ type: "storiesHeight", height: bottom });
        }
      }
    }
  }

  function enforceSingleDMReelLock() {
    if (!config.allowSingleDMReel || config.mode !== "dms") return;
    var path = (window.location.pathname || "/").toLowerCase();
    if (path.indexOf("/reel/") !== 0) return;

    // Prevent vertical doomscrolling to a second reel.
    document.documentElement.style.overflow = "hidden";
    document.body.style.overflow = "hidden";
    if (!window.__SOCIALITE_REEL_LOCK__) {
      window.__SOCIALITE_REEL_LOCK__ = true;
      window.addEventListener(
        "touchmove",
        function (e) {
          var currentPath = (window.location.pathname || "").toLowerCase();
          if (currentPath.indexOf("/reel/") === 0) {
            e.preventDefault();
          }
        },
        { passive: false }
      );
    }
  }

  function cleanDOM() {
    cleanTimer = null;
    if (isCleaning) return;
    isCleaning = true;
    try {
      removeSmartBannerMeta();
      applyStyle();

      if (isAuthContext()) {
        return;
      }

      hideInstagramBottomNav();
      detectOwnProfileFallback();
      hideAppNagBanners();

      if (config.mode === "stories") {
        cleanStoriesOnlyView();
      } else if (config.mode === "following") {
        cleanFollowingFeed();
      } else if (config.mode === "dms") {
        enforceSingleDMReelLock();
      }
    } finally {
      isCleaning = false;
    }
  }

  function scheduleClean() {
    if (isCleaning || cleanTimer !== null) return;
    cleanTimer = setTimeout(cleanDOM, 160);
  }

  // Expose live config update hook for SwiftUI Settings toggles.
  window.__SOCIALITE_UPDATE_CONFIG__ = function (nextConfig) {
    config = Object.assign(config, nextConfig || {});
    lastAppliedCSS = null;
    resetAllHiddenNodes();
    cleanDOM();
  };

  installHistoryGuard();

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", cleanDOM, { once: true });
  } else {
    cleanDOM();
  }

  var observer = new MutationObserver(function (mutations) {
    if (isCleaning) return;
    for (var i = 0; i < mutations.length; i++) {
      var target = mutations[i].target;
      if (target && target.id === STYLE_ID) {
        continue;
      }
      scheduleClean();
      return;
    }
  });
  function attachObserver() {
    if (document.documentElement) {
      observer.observe(document.documentElement, {
        childList: true,
        subtree: true,
      });
    } else {
      setTimeout(attachObserver, 50);
    }
  }
  attachObserver();
})();
