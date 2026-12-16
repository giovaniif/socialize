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

  var FOR_YOU_TAB_LABELS = new Set([
    "for you",
    "para você",
    "para ti",
    "pour vous",
    "für dich",
    "per te",
  ]);

  var AD_LABELS = new Set([
    "ad",
    "promoted",
    "anúncio",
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

  function buildCSS() {
    var rules = [];
    rules.push('[data-socialite-hidden="1"] { display: none !important; }');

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
        [
          '[data-testid="BottomBar"]',
          'nav[aria-label="Primary"][role="navigation"]',
        ].join(", ") + " { display: none !important; }"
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

  function resetAllHiddenNodes() {
    document.querySelectorAll('[data-socialite-hidden="1"]').forEach(function (el) {
      el.removeAttribute("data-socialite-hidden");
    });
  }

  function reportProfilePathIfValid(href) {
    if (!href || lastReportedProfilePath) return false;
    var match = href.match(/^\/([a-zA-Z0-9_]{1,20})\/?$/);
    if (!match) return false;
    var slug = match[1].toLowerCase();
    if (RESERVED_SLUGS.has(slug)) return false;
    var normalized = "/" + match[1];
    lastReportedProfilePath = normalized;
    postMessage({ type: "xProfilePath", path: normalized });
    return true;
  }

  function detectOwnProfile() {
    if (lastReportedProfilePath) return;

    // 1. Direct X testid selectors (desktop/tablet or when side drawer is open)
    var profileLink = document.querySelector(
      'a[data-testid="AppTabBar_Profile_Link"], a[data-testid="DashButton_ProfileIcon_Link"], a[aria-label="Profile"], a[aria-label="Perfil"]'
    );
    if (profileLink && reportProfilePathIfValid(profileLink.getAttribute("href") || "")) {
      return;
    }

    // 2. Read own user ID from twid cookie and look up screen_name in window.__INITIAL_STATE__
    try {
      var twidMatch = (document.cookie || "").match(/twid=u(?:%3D|=)(\d+)/i);
      var myId = twidMatch ? twidMatch[1] : null;
      if (myId && window.__INITIAL_STATE__ && window.__INITIAL_STATE__.entities && window.__INITIAL_STATE__.entities.users && window.__INITIAL_STATE__.entities.users.entities) {
        var me = window.__INITIAL_STATE__.entities.users.entities[myId];
        if (me && me.screen_name && reportProfilePathIfValid("/" + me.screen_name)) {
          return;
        }
      }
    } catch (_) {}

    // 3. Fallback: parse embedded JSON scripts matching viewer / own screen_name
    try {
      var scripts = document.querySelectorAll("script");
      for (var i = 0; i < scripts.length; i++) {
        var txt = scripts[i].textContent || "";
        if (txt.indexOf('"screen_name"') === -1) continue;
        if (txt.indexOf("twid") === -1 && txt.indexOf("__INITIAL_STATE__") === -1 && txt.indexOf("session") === -1) {
          continue;
        }
        var m = txt.match(/"screen_name"\s*:\s*"([a-zA-Z0-9_]{1,20})"/);
        if (m && reportProfilePathIfValid("/" + m[1])) {
          return;
        }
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

  function activateTab(tab) {
    try {
      tab.click();
      tab.dispatchEvent(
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

      // 1. Switch to Following if it's not currently selected (retry until React hydration accepts it).
      if (followingTab.getAttribute("aria-selected") !== "true") {
        activateTab(followingTab);
        scheduleFollowingRetry();
      } else if (followingRetryTimer !== null) {
        clearInterval(followingRetryTimer);
        followingRetryTimer = null;
        followingRetryAttempts = 0;
      }

      // 2. Hide EVERY other tab in this tablist (For you + all extra Lists/Communities/pinned tabs).
      tabs.forEach(function (tab) {
        if (tab === followingTab) return;
        var wrapper = tab.closest('[role="presentation"]') || tab.parentElement || tab;
        // Make sure we never hide a container holding the Following tab itself.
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
      if (followingRetryAttempts > 20) {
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
            activateTab(tabs[i]);
          }
          break;
        }
      }
    }, 350);
  }

  function hideXBottomBarFallback() {
    if (!config.hideXNavBar) return;
    var path = (window.location.pathname || "/").toLowerCase();
    if (path.indexOf("/compose") === 0) return;

    // X mobile web renders its fixed bottom tab bar with Home/Search/Grok/Notifications/Messages links.
    var navs = document.querySelectorAll('nav, div[role="navigation"], div[style*="position: fixed"]');
    navs.forEach(function (el) {
      if (el.getAttribute("data-socialite-hidden") === "1") return;
      if (el.querySelector("main, article, textarea, [contenteditable='true']")) return;
      var hasCoreLinks =
        el.querySelector('a[href="/home"]') &&
        el.querySelector('a[href="/messages"], a[href="/explore"], a[href="/notifications"]');
      if (!hasCoreLinks) return;

      var rect = el.getBoundingClientRect();
      if (rect.height >= 36 && rect.height <= 96 && rect.bottom >= window.innerHeight - 100) {
        hideNode(el);
      }
    });
  }

  function hidePromotedAndSuggestions() {
    if (!config.hidePromotedAndWhoToFollow) return;

    // 1. Hide Promoted / Ad tweets in the timeline
    var tweets = document.querySelectorAll('article[data-testid="tweet"]');
    tweets.forEach(function (tweet) {
      if (tweet.getAttribute("data-socialite-hidden") === "1") return;
      var spans = tweet.querySelectorAll("span");
      for (var i = 0; i < spans.length; i++) {
        var txt = (spans[i].textContent || "").trim().toLowerCase();
        if (AD_LABELS.has(txt)) {
          // Ensure it's a small metadata badge, not inside tweetText body.
          if (spans[i].closest('[data-testid="tweetText"]')) continue;
          var cell = tweet.closest('[data-testid="cellInnerDiv"]') || tweet;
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

  function cleanDOM() {
    cleanTimer = null;
    if (isCleaning) return;
    isCleaning = true;
    try {
      var metas = document.querySelectorAll('meta[name="apple-itunes-app"]');
      metas.forEach(function (m) { m.remove(); });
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
