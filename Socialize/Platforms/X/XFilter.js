(function () {
  "use strict";

  if (window.__SOCIALITE_X_INSTALLED__) {
    return;
  }
  window.__SOCIALITE_X_INSTALLED__ = true;

  var config = Object.assign(
    {
      mode: "following",
      forceFollowingOnly: true,
      blockExploreAndGrok: true,
      hidePromotedAndWhoToFollow: true,
      hideAppBanners: true,
      hideXNavBar: true,
    },
    window.__SOCIALITE_X_CONFIG__ || {}
  );

  var FOLLOWING_TAB_LABELS = new Set([
    "following",
    "seguindo",
    "siguiendo",
    "abonnements",
    "folge ich",
    "seguiti",
  ]);

  var AD_LABELS = new Set([
    "ad",
    "promoted",
    "anúncio",
    "anuncio",
    "promovido",
    "publicidad",
    "promocionado",
    "sponsorisé",
    "anzeige",
  ]);

  var WHO_TO_FOLLOW_LABELS = [
    "who to follow",
    "quem seguir",
    "a quién seguir",
    "suggestions",
    "wem folgen",
    "subscribe to premium",
    "assine o premium",
  ];

  var APP_BANNER_PHRASES = [
    "open in the x app",
    "open in app",
    "get the x app",
    "use the x app",
    "abrir no app",
    "abrir no x",
    "baixar o app",
    "usar o app",
  ];

  var AUTH_PREFIXES = [
    "/i/flow/",
    "/login",
    "/logout",
    "/account/",
    "/oauth",
    "/sessions",
  ];

  var RESERVED_SLUGS = new Set([
    "",
    "home",
    "explore",
    "notifications",
    "messages",
    "search",
    "compose",
    "settings",
    "i",
    "intent",
    "login",
    "logout",
    "signup",
    "tos",
    "privacy",
    "jobs",
    "lists",
    "bookmarks",
    "communities",
  ]);

  var STYLE_ID = "socialite-x-style";
  var cleanTimer = null;
  var followingRetryTimer = null;
  var followingRetryAttempts = 0;
  var lastAppliedCSS = null;
  var lastReportedProfilePath = null;
  var isCleaning = false;
  var countedNodes = new WeakSet();

  function postMessage(payload) {
    try {
      if (
        window.webkit &&
        window.webkit.messageHandlers &&
        window.webkit.messageHandlers.socialiteX
      ) {
        window.webkit.messageHandlers.socialiteX.postMessage(payload);
      }
    } catch (_) {}
  }

  function reportBlocked(category, reason, node) {
    if (node) {
      if (countedNodes.has(node)) return;
      countedNodes.add(node);
    }
    postMessage({ type: "blocked", category: category, reason: reason || "" });
  }

  function getOwnUserIDFromCookie() {
    try {
      var m = (document.cookie || "").match(/twid=u(?:%3D|=)(\d+)/i);
      return m ? m[1] : null;
    } catch (_) {
      return null;
    }
  }

  function reportProfilePathIfValid(href) {
    if (!href) return false;
    var match = href.match(/^\/([a-zA-Z0-9_]{1,20})\/?$/);
    if (!match) return false;
    var slug = match[1].toLowerCase();
    if (RESERVED_SLUGS.has(slug)) return false;
    var normalized = "/" + match[1];
    if (lastReportedProfilePath === normalized) return true;
    lastReportedProfilePath = normalized;
    postMessage({ type: "xProfilePath", path: normalized });
    return true;
  }

  function isAuthContext() {
    var path = (window.location.pathname || "/").toLowerCase();
    for (var i = 0; i < AUTH_PREFIXES.length; i++) {
      if (path.indexOf(AUTH_PREFIXES[i]) === 0) return true;
    }
    if (document.querySelector('input[autocomplete="username"], input[name="password"]')) {
      return true;
    }
    return false;
  }

  function isBlockedPath(rawURL) {
    if (!config.blockExploreAndGrok) return null;
    try {
      var parsed = new URL(rawURL, window.location.origin);
      var path = (parsed.pathname || "/").toLowerCase();
      if (path === "/explore" || path.indexOf("/explore/") === 0 || path.indexOf("/i/trends") === 0) {
        return "Explore & Trends are blocked";
      }
      if (path === "/i/grok" || path.indexOf("/i/grok/") === 0) {
        return "Grok is blocked";
      }
      if (path.indexOf("/i/premium") === 0 || path.indexOf("/i/verified-orgs") === 0) {
        return "Promos are blocked";
      }
      if (path.indexOf("/i/connect_people") === 0) {
        return "Suggested accounts are blocked";
      }
    } catch (_) {}
    return null;
  }

  // -------------------------------------------------------------------------
  // Layer 1: Network-Level GraphQL / REST Ad Pruner & Own-Handle Extractor
  // -------------------------------------------------------------------------
  function isPromotedEntry(entry) {
    if (!entry || typeof entry !== "object") return false;
    var eid = String(entry.entryId || "").toLowerCase();
    if (
      eid.indexOf("promoted-tweet-") === 0 ||
      eid.indexOf("promoted-") === 0 ||
      eid.indexOf("who-to-follow-") === 0 ||
      eid.indexOf("who-to-subscribe-") === 0 ||
      eid.indexOf("tweetdetailrelatedtweets-") === 0
    ) {
      return true;
    }
    var content = entry.content;
    if (!content || typeof content !== "object") return false;
    if (content.itemContent && content.itemContent.promotedMetadata) return true;
    if (content.content && (content.content.promotedMetadata || content.content.promotion)) return true;
    if (content.promotedMetadata || content.promotion) return true;
    return false;
  }

  function pruneXTimelineJSON(obj) {
    if (!obj || typeof obj !== "object") return false;
    var removedCount = 0;

    function walk(node) {
      if (!node || typeof node !== "object") return;

      if (Array.isArray(node)) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i]);
        }
        return;
      }

      // Prune promoted entries from timeline instructions[].entries
      if (Array.isArray(node.entries)) {
        var beforeLen = node.entries.length;
        node.entries = node.entries.filter(function (entry) {
          if (isPromotedEntry(entry)) {
            removedCount++;
            return false;
          }
          // Also strip promoted items nested inside conversation modules
          if (entry && entry.content && Array.isArray(entry.content.items)) {
            entry.content.items = entry.content.items.filter(function (sub) {
              var subPromoted =
                (sub && sub.entryId && String(sub.entryId).toLowerCase().indexOf("promoted") !== -1) ||
                (sub && sub.item && sub.item.itemContent && sub.item.itemContent.promotedMetadata) ||
                (sub && sub.item && sub.item.content && sub.item.content.promotion);
              if (subPromoted) {
                removedCount++;
                return false;
              }
              return true;
            });
          }
          return true;
        });
        if (beforeLen !== node.entries.length) {
          // Pruned in place
        }
      }

      var keys = Object.keys(node);
      for (var k = 0; k < keys.length; k++) {
        var val = node[keys[k]];
        if (val && typeof val === "object") {
          walk(val);
        }
      }
    }

    walk(obj);
    if (removedCount > 0) {
      for (var r = 0; r < removedCount; r++) {
        reportBlocked("suggested", "Blocked X promoted ad");
      }
      return true;
    }
    return false;
  }

  function tryExtractOwnHandleFromJSON(urlStr, text) {
    if (lastReportedProfilePath || !text) return;
    try {
      // 1. Direct account/settings.json response
      if (urlStr.indexOf("account/settings") !== -1) {
        var m = text.match(/"screen_name"\s*:\s*"([a-zA-Z0-9_]{1,20})"/);
        if (m) {
          reportProfilePathIfValid("/" + m[1]);
          return;
        }
      }
      // 2. Match our own twid user ID paired with screen_name in Viewer / GraphQL responses
      var myId = getOwnUserIDFromCookie();
      if (myId && text.indexOf(myId) !== -1 && text.indexOf("screen_name") !== -1) {
        var idx = text.indexOf('"' + myId + '"');
        if (idx !== -1) {
          var windowSlice = text.slice(idx, idx + 1500);
          var sm = windowSlice.match(/"screen_name"\s*:\s*"([a-zA-Z0-9_]{1,20})"/);
          if (sm) {
            reportProfilePathIfValid("/" + sm[1]);
          }
        }
      }
    } catch (_) {}
  }

  function shouldInspectAPIURL(urlStr) {
    if (!urlStr) return false;
    return (
      urlStr.indexOf("/i/api/graphql/") !== -1 ||
      urlStr.indexOf("/i/api/2/") !== -1 ||
      urlStr.indexOf("/i/api/1.1/account/settings") !== -1 ||
      urlStr.indexOf("HomeTimeline") !== -1 ||
      urlStr.indexOf("HomeLatestTimeline") !== -1 ||
      urlStr.indexOf("TweetDetail") !== -1 ||
      urlStr.indexOf("UserTweets") !== -1 ||
      urlStr.indexOf("Viewer") !== -1
    );
  }

  function installNetworkInterceptor() {
    // Patch fetch
    if (typeof window.fetch === "function") {
      var origFetch = window.fetch;
      window.fetch = function (input, init) {
        var urlStr = typeof input === "string" ? input : (input && input.url) || "";
        return origFetch.apply(this, arguments).then(function (response) {
          if (!shouldInspectAPIURL(urlStr)) return response;
          try {
            var cloned = response.clone();
            return cloned.text().then(function (text) {
              tryExtractOwnHandleFromJSON(urlStr, text);
              if (config.hidePromotedAndWhoToFollow && text && text.indexOf("promoted") !== -1) {
                var parsed = JSON.parse(text);
                if (pruneXTimelineJSON(parsed)) {
                  var headers = new Headers(response.headers);
                  headers.delete("content-length");
                  return new Response(JSON.stringify(parsed), {
                    status: response.status,
                    statusText: response.statusText,
                    headers: headers,
                  });
                }
              }
              return response;
            }).catch(function () {
              return response;
            });
          } catch (_) {
            return response;
          }
        });
      };
    }

    // Patch XMLHttpRequest (X web still uses XHR for several GraphQL endpoints!)
    var origOpen = XMLHttpRequest.prototype.open;
    var origSend = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open = function (method, url) {
      this.__socialiteURL = typeof url === "string" ? url : "";
      return origOpen.apply(this, arguments);
    };
    XMLHttpRequest.prototype.send = function () {
      var xhr = this;
      var urlStr = xhr.__socialiteURL || "";
      if (shouldInspectAPIURL(urlStr)) {
        xhr.addEventListener("readystatechange", function () {
          if (xhr.readyState !== 4 || xhr.status < 200 || xhr.status >= 300) return;
          try {
            var text = xhr.responseText;
            if (!text || typeof text !== "string") return;
            tryExtractOwnHandleFromJSON(urlStr, text);
            if (config.hidePromotedAndWhoToFollow && text.indexOf("promoted") !== -1) {
              var parsed = JSON.parse(text);
              if (pruneXTimelineJSON(parsed)) {
                var cleaned = JSON.stringify(parsed);
                Object.defineProperty(xhr, "responseText", {
                  configurable: true,
                  get: function () { return cleaned; },
                });
                Object.defineProperty(xhr, "response", {
                  configurable: true,
                  get: function () { return cleaned; },
                });
              }
            }
          } catch (_) {}
        });
      }
      return origSend.apply(this, arguments);
    };
  }

  // -------------------------------------------------------------------------
  // Layer 2: SPA History Guard
  // -------------------------------------------------------------------------
  function installHistoryGuard() {
    var origPush = history.pushState;
    var origReplace = history.replaceState;

    function guarded(origFn) {
      return function (state, title, url) {
        if (typeof url === "string" && url.length > 0) {
          var reason = isBlockedPath(url);
          if (reason) {
            reportBlocked("navigation", reason);
            return;
          }
        }
        var res = origFn.apply(this, arguments);
        scheduleClean();
        return res;
      };
    }

    history.pushState = guarded(origPush);
    history.replaceState = guarded(origReplace);

    window.addEventListener("popstate", function () {
      var reason = isBlockedPath(window.location.href);
      if (reason) {
        reportBlocked("navigation", reason);
        window.location.replace("https://x.com/home");
        return;
      }
      scheduleClean();
    });
  }

  // -------------------------------------------------------------------------
  // Layer 3: CSS + DOM Purifier (keeps X's native nav off-screen so SPA clicks work!)
  // -------------------------------------------------------------------------
  function buildCSS() {
    var rules = [];
    rules.push('[data-socialite-hidden="1"] { display: none !important; }');

    // Keep X's bottom nav bar mounted off-screen (instead of display:none) so we can
    // trigger X's own React Router links cleanly when switching to Feed / DMs / Profile!
    rules.push(
      '[data-socialite-offscreen="1"] {' +
      '  position: fixed !important;' +
      '  left: -9999px !important;' +
      '  bottom: -9999px !important;' +
      '  opacity: 0 !important;' +
      '  pointer-events: none !important;' +
      '  height: 0 !important;' +
      '  overflow: hidden !important;' +
      '}'
    );

    if (config.hidePromotedAndWhoToFollow) {
      // Modern structural CSS ad killer (language-independent)
      rules.push(
        [
          'div[data-testid="cellInnerDiv"]:has([data-testid="placementTracking"])',
          'article[data-testid="tweet"]:has([data-testid="placementTracking"])',
          'div[data-testid="cellInnerDiv"]:has(a[href*="/i/ads"])',
          'aside[aria-label="Who to follow"]',
          'aside[aria-label="Quem seguir"]',
          'aside[aria-label="Subscribe to Premium"]',
        ].join(", ") + " { display: none !important; }"
      );
    }

    if (config.blockExploreAndGrok) {
      rules.push(
        [
          'a[href="/explore"]',
          'a[href^="/explore/"]',
          'a[href="/i/grok"]',
          'a[href^="/i/grok"]',
          'a[href*="/i/premium"]',
          'a[href*="/i/verified-orgs"]',
          'a[href*="/i/connect_people"]',
          '[data-testid="AppTabBar_Explore_Link"]',
          '[data-testid="GrokDrawer"]',
          'a[aria-label="Grok"]',
          'a[aria-label="Explore"]',
          'a[aria-label="Explorar"]',
          'button[aria-label*="Grok" i]',
        ].join(", ") + " { display: none !important; }"
      );
    }

    if (config.hideXNavBar) {
      rules.push(
        '[data-testid="BottomBar"] {' +
        '  position: fixed !important;' +
        '  left: -9999px !important;' +
        '  bottom: -9999px !important;' +
        '  opacity: 0 !important;' +
        '  pointer-events: none !important;' +
        '}'
      );
    }

    if (config.hideAppBanners) {
      rules.push(
        [
          'a[href*="apps.apple.com"]',
          'a[href*="itunes.apple.com"]',
          '[data-testid="appBanner"]',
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
    if (style && lastAppliedCSS === nextCSS) return;
    if (!style) {
      style = document.createElement("style");
      style.id = STYLE_ID;
      root.appendChild(style);
    }
    style.textContent = nextCSS;
    lastAppliedCSS = nextCSS;
  }

  function hideNode(node, category, reason) {
    if (!node || node.getAttribute("data-socialite-hidden") === "1") return;
    node.setAttribute("data-socialite-hidden", "1");
    if (category) {
      reportBlocked(category, reason, node);
    }
  }

  function moveOffscreen(node) {
    if (!node || node.getAttribute("data-socialite-offscreen") === "1") return;
    node.setAttribute("data-socialite-offscreen", "1");
  }

  function resetAllHiddenNodes() {
    document.querySelectorAll('[data-socialite-hidden="1"]').forEach(function (el) {
      el.removeAttribute("data-socialite-hidden");
    });
    document.querySelectorAll('[data-socialite-offscreen="1"]').forEach(function (el) {
      el.removeAttribute("data-socialite-offscreen");
    });
  }

  function detectOwnProfile() {
    if (lastReportedProfilePath) return;

    var profileLink = document.querySelector(
      'a[data-testid="AppTabBar_Profile_Link"], a[data-testid="DashButton_ProfileIcon_Link"], a[aria-label="Profile"], a[aria-label="Perfil"]'
    );
    if (profileLink && reportProfilePathIfValid(profileLink.getAttribute("href") || "")) {
      return;
    }

    try {
      var myId = getOwnUserIDFromCookie();
      if (
        myId &&
        window.__INITIAL_STATE__ &&
        window.__INITIAL_STATE__.entities &&
        window.__INITIAL_STATE__.entities.users &&
        window.__INITIAL_STATE__.entities.users.entities
      ) {
        var me = window.__INITIAL_STATE__.entities.users.entities[myId];
        if (me && me.screen_name && reportProfilePathIfValid("/" + me.screen_name)) {
          return;
        }
      }
    } catch (_) {}

    try {
      var scripts = document.querySelectorAll("script");
      for (var i = 0; i < scripts.length; i++) {
        var txt = scripts[i].textContent || "";
        if (txt.indexOf('"screen_name"') === -1) continue;
        tryExtractOwnHandleFromJSON("inline", txt);
        if (lastReportedProfilePath) return;
      }
    } catch (_) {}
  }

  function isFollowingTabElement(tab) {
    var direct = (tab.textContent || "").trim().toLowerCase();
    if (FOLLOWING_TAB_LABELS.has(direct)) return true;
    var spans = tab.querySelectorAll("span");
    for (var i = 0; i < spans.length; i++) {
      var t = (spans[i].textContent || "").trim().toLowerCase();
      if (FOLLOWING_TAB_LABELS.has(t)) return true;
    }
    return false;
  }

  function activateElement(el) {
    if (!el) return;
    try {
      el.click();
      el.dispatchEvent(
        new MouseEvent("click", { bubbles: true, cancelable: true, view: window })
      );
    } catch (_) {}
  }

  function enforceFollowingTab() {
    if (!config.forceFollowingOnly) return;
    var path = (window.location.pathname || "/").toLowerCase();
    if (path !== "/home" && path !== "/") return;

    var containers = document.querySelectorAll('[role="tablist"], [data-testid="ScrollSnap-List"]');
    containers.forEach(function (tablist) {
      var tabs = tablist.querySelectorAll('[role="tab"]');
      if (tabs.length < 2) return;

      var followingTab = null;
      tabs.forEach(function (tab) {
        if (isFollowingTabElement(tab)) {
          followingTab = tab;
        }
      });

      if (!followingTab) return;

      if (followingTab.getAttribute("aria-selected") !== "true") {
        activateElement(followingTab);
        scheduleFollowingRetry();
      } else if (followingRetryTimer !== null) {
        clearInterval(followingRetryTimer);
        followingRetryTimer = null;
        followingRetryAttempts = 0;
      }

      // Hide EVERY non-Following tab (For you + all Lists/Communities/extra tabs)
      tabs.forEach(function (tab) {
        if (tab === followingTab) return;
        var wrapper = tab.closest('[role="presentation"]') || tab.parentElement || tab;
        if (wrapper && !wrapper.contains(followingTab)) {
          hideNode(wrapper, "suggested", "Hid non-Following X tab");
        } else {
          hideNode(tab, "suggested", "Hid non-Following X tab");
        }
      });
    });
  }

  function scheduleFollowingRetry() {
    if (followingRetryTimer !== null) return;
    followingRetryAttempts = 0;
    followingRetryTimer = setInterval(function () {
      followingRetryAttempts++;
      if (followingRetryAttempts > 24) {
        clearInterval(followingRetryTimer);
        followingRetryTimer = null;
        return;
      }
      var path = (window.location.pathname || "/").toLowerCase();
      if (path !== "/home" && path !== "/") {
        clearInterval(followingRetryTimer);
        followingRetryTimer = null;
        return;
      }
      var tabs = document.querySelectorAll('[role="tab"]');
      for (var i = 0; i < tabs.length; i++) {
        if (isFollowingTabElement(tabs[i])) {
          if (tabs[i].getAttribute("aria-selected") === "true") {
            clearInterval(followingRetryTimer);
            followingRetryTimer = null;
          } else {
            activateElement(tabs[i]);
          }
          break;
        }
      }
    }, 300);
  }

  function hideXBottomBarFallback() {
    if (!config.hideXNavBar) return;
    var path = (window.location.pathname || "/").toLowerCase();
    if (path.indexOf("/compose") === 0) return;

    var navs = document.querySelectorAll('nav, div[role="navigation"], div[style*="position: fixed"]');
    navs.forEach(function (el) {
      if (el.getAttribute("data-socialite-offscreen") === "1") return;
      if (el.querySelector("main, article, textarea, [contenteditable='true']")) return;
      var hasCoreLinks =
        el.querySelector('a[href="/home"]') &&
        el.querySelector('a[href="/messages"], a[href="/i/chat"], a[href="/explore"], a[href="/notifications"]');
      if (!hasCoreLinks) return;

      var rect = el.getBoundingClientRect();
      if (rect.height >= 36 && rect.height <= 96 && rect.bottom >= window.innerHeight - 100) {
        moveOffscreen(el);
      }
    });
  }

  function hidePromotedAndSuggestions() {
    if (!config.hidePromotedAndWhoToFollow) return;

    // 1. Structural & label-based Promoted/Ad tweet hiding
    var tweets = document.querySelectorAll('article[data-testid="tweet"]');
    tweets.forEach(function (tweet) {
      var cell = tweet.closest('[data-testid="cellInnerDiv"]') || tweet;
      if (cell.getAttribute("data-socialite-hidden") === "1") return;

      // Check placementTracking inside tweet or cell
      if (cell.querySelector('[data-testid="placementTracking"], a[href*="/i/ads"]')) {
        hideNode(cell, "suggested", "Hid X ad");
        return;
      }

      // Check metadata spans outside tweetText
      var spans = tweet.querySelectorAll("span");
      for (var i = 0; i < spans.length; i++) {
        if (spans[i].closest('[data-testid="tweetText"]')) continue;
        var txt = (spans[i].textContent || "").trim().toLowerCase();
        if (AD_LABELS.has(txt)) {
          hideNode(cell, "suggested", "Hid X ad");
          return;
        }
      }
    });

    // 2. Hide inline "Who to follow" / "Subscribe to Premium" cells
    var cells = document.querySelectorAll('[data-testid="cellInnerDiv"]');
    cells.forEach(function (cell) {
      if (cell.getAttribute("data-socialite-hidden") === "1") return;
      if (cell.querySelector('article[data-testid="tweet"]')) return;
      var txt = (cell.innerText || "").trim().toLowerCase();
      if (!txt || txt.length > 260) return;
      for (var i = 0; i < WHO_TO_FOLLOW_LABELS.length; i++) {
        if (txt.indexOf(WHO_TO_FOLLOW_LABELS[i]) !== -1) {
          hideNode(cell, "suggested", "Hid Who to Follow / Promo");
          return;
        }
      }
    });
  }

  function hideAppNagBanners() {
    if (!config.hideAppBanners) return;
    var candidates = document.querySelectorAll('[role="dialog"], [role="banner"], div[style*="position: fixed"]');
    candidates.forEach(function (el) {
      if (el.getAttribute("data-socialite-hidden") === "1") return;
      if (el.querySelector("input, textarea, [contenteditable='true'], main, article")) return;
      var txt = (el.innerText || "").toLowerCase();
      if (!txt || txt.length > 260) return;
      for (var i = 0; i < APP_BANNER_PHRASES.length; i++) {
        if (txt.indexOf(APP_BANNER_PHRASES[i]) !== -1) {
          hideNode(el, "appBanner", "Hid X app banner");
          return;
        }
      }
    });
  }

  // -------------------------------------------------------------------------
  // Native SPA Navigation Bridge (called by Socialize's Liquid Glass bottom bar!)
  // Uses X's OWN mounted React Router links so DMs (/i/chat or /messages),
  // Home, and Profile switch in ~30ms without triggering mobile web bounces!
  // -------------------------------------------------------------------------
  function openProfileViaDrawer() {
    var avatarBtn = document.querySelector(
      '[data-testid="DashButton_ProfileIcon_Button"], button[aria-label*="Account" i], button[aria-label*="Conta" i]'
    );
    if (!avatarBtn) return false;
    activateElement(avatarBtn);

    var attempts = 0;
    var poll = setInterval(function () {
      attempts++;
      var drawer = document.querySelector('[data-testid="drawer"], [role="dialog"], nav[aria-label]');
      if (drawer) {
        var links = drawer.querySelectorAll('a[href^="/"]');
        for (var i = 0; i < links.length; i++) {
          var href = links[i].getAttribute("href") || "";
          if (reportProfilePathIfValid(href)) {
            clearInterval(poll);
            activateElement(links[i]);
            return;
          }
        }
      }
      if (attempts > 15) {
        clearInterval(poll);
      }
    }, 100);
    return true;
  }

  window.__SOCIALITE_X_NAVIGATE__ = function (section, knownProfilePath) {
    if (knownProfilePath) {
      reportProfilePathIfValid(knownProfilePath);
    }

    if (section === "feed") {
      var homeLink = document.querySelector(
        'a[data-testid="AppTabBar_Home_Link"], a[href="/home"]'
      );
      if (homeLink) {
        activateElement(homeLink);
      } else {
        window.location.href = "https://x.com/home";
      }
      setTimeout(enforceFollowingTab, 120);
      return;
    }

    if (section === "dms") {
      // Prefer X's own live React Router DM / Chat link (handles both /i/chat and /messages!)
      var dmLink = document.querySelector(
        'a[data-testid="AppTabBar_DirectMessage_Link"], a[href="/i/chat"], a[href="/messages"], a[aria-label*="Direct Message" i], a[aria-label*="Mensagen" i], a[aria-label="Chat"]'
      );
      if (dmLink) {
        activateElement(dmLink);
      } else {
        window.location.href = "https://x.com/i/chat";
      }
      return;
    }

    if (section === "profile") {
      var profileLink = document.querySelector(
        'a[data-testid="AppTabBar_Profile_Link"], a[data-testid="DashButton_ProfileIcon_Link"]'
      );
      if (profileLink) {
        activateElement(profileLink);
        return;
      }
      var targetPath = lastReportedProfilePath || knownProfilePath;
      if (targetPath) {
        window.location.href = "https://x.com" + targetPath;
        return;
      }
      // Fallback on mobile X: tap the top-left profile drawer button and click the user's real profile link!
      openProfileViaDrawer();
    }
  };

  function cleanDOM() {
    cleanTimer = null;
    if (isCleaning) return;
    isCleaning = true;
    try {
      document.querySelectorAll('meta[name="apple-itunes-app"]').forEach(function (m) {
        m.remove();
      });
      applyStyle();

      if (isAuthContext()) return;

      detectOwnProfile();
      hideXBottomBarFallback();
      hideAppNagBanners();
      enforceFollowingTab();
      hidePromotedAndSuggestions();
    } finally {
      isCleaning = false;
    }
  }

  function scheduleClean() {
    if (isCleaning || cleanTimer !== null) return;
    cleanTimer = setTimeout(cleanDOM, 160);
  }

  window.__SOCIALITE_X_UPDATE_CONFIG__ = function (nextConfig) {
    config = Object.assign(config, nextConfig || {});
    lastAppliedCSS = null;
    resetAllHiddenNodes();
    cleanDOM();
  };

  installNetworkInterceptor();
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
      if (target && target.id === STYLE_ID) continue;
      scheduleClean();
      return;
    }
  });

  function attachObserver() {
    if (document.documentElement) {
      observer.observe(document.documentElement, { childList: true, subtree: true });
    } else {
      setTimeout(attachObserver, 50);
    }
  }
  attachObserver();
})();
