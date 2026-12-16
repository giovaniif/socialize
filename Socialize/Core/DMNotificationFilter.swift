import Foundation

struct IncomingDM: Equatable {
    let platform: SocialPlatformID
    let threadID: String
    let itemID: String
    let senderName: String
    let previewText: String
    let isRealMessage: Bool
    let isReelOrShare: Bool
}

struct DMCheckResult: Equatable {
    let realMessages: [IncomingDM]
    let skippedReelsCount: Int
    let allItemIDs: [String]
}

/// Pure, unit-testable parser that inspects Instagram's `direct_v2/inbox` JSON
/// and separates genuine human DMs (text, voice notes, direct photos, story replies)
/// from Reels (`clip`), shared posts, and muted/self messages.
enum InstagramInboxParser {
    private static let reelItemTypes: Set<String> = [
        "clip",
        "felix_share",
        "xma_clip",
        "reels_share"
    ]

    private static let nonMessageTypes: Set<String> = [
        "action_log",
        "placeholder",
        "video_call_event",
        "generic_xma",
        "profile",
        "hashtag",
        "location"
    ]

    static func parse(
        data: Data,
        ownUserID: String?,
        ignoreReelsAndShares: Bool = true
    ) -> DMCheckResult {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let inbox = root["inbox"] as? [String: Any],
              let threads = inbox["threads"] as? [[String: Any]] else {
            return DMCheckResult(realMessages: [], skippedReelsCount: 0, allItemIDs: [])
        }

        var realMessages: [IncomingDM] = []
        var skippedReels = 0
        var allIDs: [String] = []

        for thread in threads {
            guard let threadID = stringValue(thread["thread_id"]),
                  let item = thread["last_permanent_item"] as? [String: Any],
                  let itemID = stringValue(item["item_id"]) else {
                continue
            }

            allIDs.append(itemID)

            // Skip muted threads and messages sent by the user themselves.
            if (thread["muted"] as? Bool) == true { continue }
            let senderID = stringValue(item["user_id"])
            if let ownUserID, !ownUserID.isEmpty, senderID == ownUserID {
                continue
            }

            // Only notify for unread threads when read_state is provided (1 = unread, 0 = read).
            if let readState = thread["read_state"] as? Int, readState == 0 {
                continue
            }

            let senderName = resolveSenderName(thread: thread, senderID: senderID)
            let itemType = (item["item_type"] as? String ?? "").lowercased()

            let classification = classify(
                item: item,
                itemType: itemType,
                ignoreReelsAndShares: ignoreReelsAndShares
            )

            switch classification {
            case .real(let preview):
                realMessages.append(
                    IncomingDM(
                        platform: .instagram,
                        threadID: threadID,
                        itemID: itemID,
                        senderName: senderName,
                        previewText: preview,
                        isRealMessage: true,
                        isReelOrShare: false
                    )
                )
            case .reelOrShare:
                skippedReels += 1
            case .ignore:
                break
            }
        }

        return DMCheckResult(
            realMessages: realMessages,
            skippedReelsCount: skippedReels,
            allItemIDs: allIDs
        )
    }

    private enum ItemClass {
        case real(String)
        case reelOrShare
        case ignore
    }

    private static func classify(
        item: [String: Any],
        itemType: String,
        ignoreReelsAndShares: Bool
    ) -> ItemClass {
        // 1. Explicit Reel / Clip share
        if reelItemTypes.contains(itemType) || item["clip"] != nil {
            return ignoreReelsAndShares ? .reelOrShare : .real("Sent a Reel")
        }

        // 2. XMA shared cards (Instagram increasingly wraps Reels in xma_media_share / xma_link)
        if itemType.hasPrefix("xma_") || item["xma_media_share"] != nil {
            if isXMAReelOrPostShare(item) {
                return ignoreReelsAndShares ? .reelOrShare : .real("Shared a post")
            }
            if let text = nonEmptyText(item["text"]), !isBareInstagramReelURL(text) {
                return .real(text)
            }
            return ignoreReelsAndShares ? .reelOrShare : .real("Sent a message")
        }

        // 3. Feed post share (not a direct message unless accompanied by real text)
        if itemType == "media_share" {
            if let text = nonEmptyText(item["text"]), !isBareInstagramReelURL(text) {
                return .real(text)
            }
            return ignoreReelsAndShares ? .reelOrShare : .real("Shared a post")
        }

        // 4. Story reply (`reel_share` in Instagram's API is actually a Story reply/mention!)
        if itemType == "reel_share" {
            if let storyShare = item["reel_share"] as? [String: Any],
               let replyText = nonEmptyText(storyShare["text"]) {
                return .real("Replied to your story: \(replyText)")
            }
            return .ignore
        }

        // 5. Plain text message — block if it's just a bare instagram.com/reel/... URL!
        if itemType == "text" {
            guard let text = nonEmptyText(item["text"]) else { return .ignore }
            if ignoreReelsAndShares && isBareInstagramReelURL(text) {
                return .reelOrShare
            }
            return .real(text)
        }

        // 6. Link message — allow real links, ignore Instagram Reel links
        if itemType == "link" {
            let linkObj = item["link"] as? [String: Any]
            let text = nonEmptyText(linkObj?["text"]) ?? nonEmptyText(item["text"]) ?? "Sent a link"
            if ignoreReelsAndShares && isBareInstagramReelURL(text) {
                return .reelOrShare
            }
            return .real(text)
        }

        // 7. Voice note, direct photo/video, GIF
        if itemType == "voice_media" {
            return .real("Sent a voice message")
        }
        if itemType == "media" || itemType == "raven_media" {
            return .real("Sent a photo")
        }
        if itemType == "animated_media" {
            return .real("Sent a GIF")
        }

        if nonMessageTypes.contains(itemType) {
            return .ignore
        }

        // Unknown type with real text fallback
        if let text = nonEmptyText(item["text"]), !isBareInstagramReelURL(text) {
            return .real(text)
        }

        return .ignore
    }

    private static func isXMAReelOrPostShare(_ item: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: item),
              let raw = String(data: data, encoding: .utf8)?.lowercased() else {
            return true
        }
        return raw.contains("/reel/") ||
            raw.contains("/reels/") ||
            raw.contains("instagram_clip") ||
            raw.contains("ig_reel") ||
            raw.contains("clips_media") ||
            raw.contains("/p/")
    }

    static func isBareInstagramReelURL(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.contains("instagram.com/reel/") || trimmed.contains("instagram.com/reels/") else {
            return false
        }
        // If there are no other words besides the URL, it's just a forwarded Reel link.
        return !trimmed.contains(" ")
    }

    private static func resolveSenderName(thread: [String: Any], senderID: String?) -> String {
        if let users = thread["users"] as? [[String: Any]], let senderID {
            for user in users {
                if stringValue(user["pk"]) == senderID || stringValue(user["id"]) == senderID {
                    if let full = nonEmptyText(user["full_name"]) { return full }
                    if let username = nonEmptyText(user["username"]) { return username }
                }
            }
        }
        if let title = nonEmptyText(thread["thread_title"]) {
            return title
        }
        return "Instagram"
    }

    private static func nonEmptyText(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }
}

/// Pure, unit-testable parser for X's `dm/inbox_initial_state.json`.
enum XInboxParser {
    static func parse(data: Data, ownUserID: String?) -> DMCheckResult {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = root["inbox_initial_state"] as? [String: Any],
              let entries = state["entries"] as? [[String: Any]] else {
            return DMCheckResult(realMessages: [], skippedReelsCount: 0, allItemIDs: [])
        }

        let users = state["users"] as? [String: [String: Any]] ?? [:]
        let conversations = state["conversations"] as? [String: [String: Any]] ?? [:]

        var realMessages: [IncomingDM] = []
        var allIDs: [String] = []

        for entry in entries {
            guard let msg = entry["message"] as? [String: Any],
                  let msgID = stringValue(msg["id"]),
                  let convID = stringValue(msg["conversation_id"]),
                  let msgData = msg["message_data"] as? [String: Any] else {
                continue
            }

            allIDs.append(msgID)

            let senderID = stringValue(msgData["sender_id"])
            if let ownUserID, !ownUserID.isEmpty, senderID == ownUserID {
                continue
            }

            // Skip if user has already read up to or past this message ID.
            if let conv = conversations[convID],
               let lastRead = stringValue(conv["last_read_event_id"]),
               let lastReadInt = UInt64(lastRead),
               let msgIDInt = UInt64(msgID),
               msgIDInt <= lastReadInt {
                continue
            }

            // Skip muted conversations
            if let conv = conversations[convID], (conv["notifications_disabled"] as? Bool) == true {
                continue
            }

            let rawText = (msgData["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let preview = rawText.isEmpty ? "Sent a message" : rawText

            let senderName: String
            if let senderID, let user = users[senderID] {
                senderName = (user["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? (user["screen_name"] as? String).map { "@\($0)" }
                    ?? "X"
            } else {
                senderName = "X"
            }

            realMessages.append(
                IncomingDM(
                    platform: .x,
                    threadID: convID,
                    itemID: msgID,
                    senderName: senderName,
                    previewText: preview,
                    isRealMessage: true,
                    isReelOrShare: false
                )
            )
        }

        return DMCheckResult(realMessages: realMessages, skippedReelsCount: 0, allItemIDs: allIDs)
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }
}
