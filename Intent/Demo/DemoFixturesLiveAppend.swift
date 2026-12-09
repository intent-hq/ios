#if DEBUG
import Foundation

extension DemoFixtures {
    static let liveAppendTriggerFileArgumentPrefix = "--demo-chat-append-trigger-file="
    static let liveAppendWakeText = "[Background hook \"Watch deflake CI\"] CI finished on the deflake branch."
    static let liveAppendReplyText = """
    CI finished on the deflake branch. The payment suite passed three runs in a row, and the webhook retries \
    no longer race the refund worker.

    Next I will open the pull request with the stabilized fixtures, the retry budget change, and the notes on \
    the two tests that stay quarantined until the sandbox gateway is fixed.
    """
    private static let liveAppendReplyDelayMilliseconds = 1200
    private static let liveAppendReplyDelay: Duration = .milliseconds(liveAppendReplyDelayMilliseconds)
    private static let liveAppendMinutesAgo = 1.0

    static func liveAppendTrigger(for method: String, params: [String: Any]) -> URL? {
        guard method == "chat.subscribe", params["agentId"] as? String == longConversationAgentId else { return nil }
        return triggerFile(from: LaunchOptions.current.arguments, prefix: liveAppendTriggerFileArgumentPrefix)
    }

    @MainActor
    static func appendLiveRows(after trigger: URL, route: (SubscriptionPush) -> Void) async {
        do {
            try await wait(for: .triggerFile(trigger))
            route(liveAppendPush(seq: 1, entity: liveAppendWakeEntity))
            try await Task.sleep(for: liveAppendReplyDelay)
            route(liveAppendPush(seq: 2, entity: liveAppendReplyEntity))
        } catch {
            return
        }
    }

    private static func liveAppendPush(seq: Int, entity: [String: Any]) -> SubscriptionPush {
        SubscriptionPush(
            subscriptionId: chatSubscriptionId(agentId: longConversationAgentId),
            seq: seq,
            delta: SubscriptionPush.DeltaPayload(added: [entity], updated: [], removedIds: [])
        )
    }

    private static var liveAppendWakeEntity: [String: Any] {
        [
            "messageId": "demo-live-append-wake",
            "role": "user",
            "timestamp": transcriptIso(minutesAgo: liveAppendMinutesAgo),
            "streamingComplete": true,
            "block": ["id": "demo-live-append-wake-text", "type": "text", "text": liveAppendWakeText],
            "metadata": [
                "type": "hook_wake", "hookName": "Watch deflake CI", "hookId": "demo-live-append-hook",
                "reason": "dispatched", "hookStillActive": true
            ]
        ]
    }

    private static var liveAppendReplyEntity: [String: Any] {
        [
            "messageId": "demo-live-append-reply",
            "role": "assistant",
            "timestamp": transcriptIso(minutesAgo: liveAppendMinutesAgo),
            "streamingComplete": true,
            "block": ["id": "demo-live-append-reply-text", "type": "text", "text": liveAppendReplyText]
        ]
    }
}
#endif
