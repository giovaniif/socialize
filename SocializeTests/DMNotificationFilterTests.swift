import XCTest
@testable import Socialize

final class DMNotificationFilterTests: XCTestCase {
    func testInstagramParserNotifiesRealMessagesAndSilencesReels() throws {
        let payload: [String: Any] = [
            "inbox": [
                "threads": [
                    // 1. Real text message -> NOTIFY
                    [
                        "thread_id": "t1",
                        "thread_title": "Ana",
                        "read_state": 1,
                        "muted": false,
                        "users": [["pk": "200", "full_name": "Ana Silva", "username": "anasilva"]],
                        "last_permanent_item": [
                            "item_id": "m1",
                            "user_id": "200",
                            "item_type": "text",
                            "text": "Vamos jantar hoje?"
                        ]
                    ],
                    // 2. Shared Reel (clip) -> SILENCE
                    [
                        "thread_id": "t2",
                        "thread_title": "Pedro",
                        "read_state": 1,
                        "muted": false,
                        "users": [["pk": "201", "full_name": "Pedro", "username": "pedro"]],
                        "last_permanent_item": [
                            "item_id": "m2",
                            "user_id": "201",
                            "item_type": "clip",
                            "clip": ["clip": ["id": "reel123"]]
                        ]
                    ],
                    // 3. Bare Reel URL pasted as text -> SILENCE
                    [
                        "thread_id": "t3",
                        "thread_title": "Lucas",
                        "read_state": 1,
                        "muted": false,
                        "users": [["pk": "202", "full_name": "Lucas", "username": "lucas"]],
                        "last_permanent_item": [
                            "item_id": "m3",
                            "user_id": "202",
                            "item_type": "text",
                            "text": "https://www.instagram.com/reel/C9xyz123/?igsh=abc"
                        ]
                    ],
                    // 4. XMA Reel share -> SILENCE
                    [
                        "thread_id": "t4",
                        "thread_title": "Carla",
                        "read_state": 1,
                        "muted": false,
                        "users": [["pk": "203", "full_name": "Carla", "username": "carla"]],
                        "last_permanent_item": [
                            "item_id": "m4",
                            "user_id": "203",
                            "item_type": "xma_media_share",
                            "xma_media_share": [["target_url": "https://www.instagram.com/reel/ABC/"]]
                        ]
                    ],
                    // 5. Voice note -> NOTIFY
                    [
                        "thread_id": "t5",
                        "thread_title": "Marina",
                        "read_state": 1,
                        "muted": false,
                        "users": [["pk": "204", "full_name": "Marina", "username": "marina"]],
                        "last_permanent_item": [
                            "item_id": "m5",
                            "user_id": "204",
                            "item_type": "voice_media"
                        ]
                    ],
                    // 6. Story reply (reel_share with text) -> NOTIFY
                    [
                        "thread_id": "t6",
                        "thread_title": "Bruno",
                        "read_state": 1,
                        "muted": false,
                        "users": [["pk": "205", "full_name": "Bruno", "username": "bruno"]],
                        "last_permanent_item": [
                            "item_id": "m6",
                            "user_id": "205",
                            "item_type": "reel_share",
                            "reel_share": ["type": "reply", "text": "Que lugar irado!"]
                        ]
                    ],
                    // 7. Message sent by self -> IGNORE
                    [
                        "thread_id": "t7",
                        "thread_title": "Self",
                        "read_state": 1,
                        "muted": false,
                        "users": [],
                        "last_permanent_item": [
                            "item_id": "m7",
                            "user_id": "100",
                            "item_type": "text",
                            "text": "My own message"
                        ]
                    ],
                    // 8. Muted thread -> IGNORE
                    [
                        "thread_id": "t8",
                        "thread_title": "Group",
                        "read_state": 1,
                        "muted": true,
                        "users": [["pk": "206", "full_name": "Group", "username": "grp"]],
                        "last_permanent_item": [
                            "item_id": "m8",
                            "user_id": "206",
                            "item_type": "text",
                            "text": "Muted chatter"
                        ]
                    ]
                ]
            ]
        ]

        let data = try JSONSerialization.data(withJSONObject: payload)
        let result = InstagramInboxParser.parse(data: data, ownUserID: "100", ignoreReelsAndShares: true)

        XCTAssertEqual(result.skippedReelsCount, 3)
        XCTAssertEqual(result.realMessages.map(\.itemID), ["m1", "m5", "m6"])
        XCTAssertEqual(result.realMessages[0].senderName, "Ana Silva")
        XCTAssertEqual(result.realMessages[0].previewText, "Vamos jantar hoje?")
        XCTAssertEqual(result.realMessages[1].previewText, "Sent a voice message")
        XCTAssertEqual(result.realMessages[2].previewText, "Replied to your story: Que lugar irado!")
    }

    func testXInboxParserFiltersReadAndSelfMessages() throws {
        let payload: [String: Any] = [
            "inbox_initial_state": [
                "users": [
                    "500": ["name": "Rafa", "screen_name": "rafa"]
                ],
                "conversations": [
                    "c1": ["last_read_event_id": "1000", "notifications_disabled": false]
                ],
                "entries": [
                    // Unread message from Rafa -> NOTIFY
                    [
                        "message": [
                            "id": "1005",
                            "conversation_id": "c1",
                            "message_data": ["sender_id": "500", "text": "Bora jogar?"]
                        ]
                    ],
                    // Already read message -> IGNORE
                    [
                        "message": [
                            "id": "999",
                            "conversation_id": "c1",
                            "message_data": ["sender_id": "500", "text": "Old message"]
                        ]
                    ],
                    // Message from self -> IGNORE
                    [
                        "message": [
                            "id": "1006",
                            "conversation_id": "c1",
                            "message_data": ["sender_id": "9999", "text": "Sent by me"]
                        ]
                    ]
                ]
            ]
        ]

        let data = try JSONSerialization.data(withJSONObject: payload)
        let result = XInboxParser.parse(data: data, ownUserID: "9999")

        XCTAssertEqual(result.realMessages.count, 1)
        XCTAssertEqual(result.realMessages.first?.itemID, "1005")
        XCTAssertEqual(result.realMessages.first?.senderName, "Rafa")
        XCTAssertEqual(result.realMessages.first?.previewText, "Bora jogar?")
    }
}
