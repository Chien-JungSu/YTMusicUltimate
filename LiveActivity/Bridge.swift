import ActivityKit
import Foundation

// Loaded by YTMULiveActivity.m, because ActivityKit can only be used from Swift.
@objc(YTMULiveActivityBridge)
public final class YTMULiveActivityBridge: NSObject {
    private static var activity: Activity<YTMUDownloadAttributes>?
    private static var lastTask: Task<Void, Never>?

    // Keeps the order of updates
    private static func enqueue(_ operation: @escaping () async -> Void) {
        let previous = lastTask
        lastTask = Task {
            await previous?.value
            await operation()
        }
    }

    private static func content(_ values: [String: Any]) -> ActivityContent<YTMUDownloadAttributes.ContentState> {
        let state = YTMUDownloadAttributes.ContentState(
            song: String((values["song"] as? String ?? "").prefix(200)),
            artist: String((values["artist"] as? String ?? "").prefix(200)),
            status: values["status"] as? String ?? "",
            finished: values["finished"] as? Int ?? 0,
            total: values["total"] as? Int ?? 0,
            progress: min(max(values["progress"] as? Double ?? 0, 0), 1),
            isDone: values["isDone"] as? Bool ?? false
        )
        return ActivityContent(state: state, staleDate: state.isDone ? nil : Date().addingTimeInterval(120))
    }

    @objc(startWithPlaylist:staleStatus:values:)
    public static func start(playlist: String, staleStatus: String, values: [String: Any]) {
        endAll()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = YTMUDownloadAttributes(playlist: String(playlist.prefix(200)), staleStatus: staleStatus)
        do {
            activity = try Activity.request(attributes: attributes, content: content(values), pushType: nil)
        } catch {
            NSLog("[YTMusicUltimate] Live Activity: %@", String(describing: error))
        }
    }

    @objc(updateWithValues:)
    public static func update(values: [String: Any]) {
        guard let activity else { return }
        let newContent = content(values)
        enqueue { await activity.update(newContent) }
    }

    // Stays for some minutes to show the result
    @objc(finishWithValues:)
    public static func finish(values: [String: Any]) {
        guard let activity else { return }
        self.activity = nil
        let newContent = content(values)
        enqueue { await activity.end(newContent, dismissalPolicy: .after(Date().addingTimeInterval(600))) }
    }

    // Also those from before the app was closed
    @objc public static func endAll() {
        activity = nil
        let activities = Activity<YTMUDownloadAttributes>.activities
        enqueue {
            for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    // MARK: Lyrics

    private static var lyricsActivity: Activity<YTMULyricsAttributes>?

    private static func lyricsContent(_ values: [String: Any]) -> ActivityContent<YTMULyricsAttributes.ContentState> {
        let state = YTMULyricsAttributes.ContentState(
            line: String((values["line"] as? String ?? "").prefix(300)),
            next: String((values["next"] as? String ?? "").prefix(300))
        )
        return ActivityContent(state: state, staleDate: Date().addingTimeInterval(values["staleAfter"] as? Double ?? 60))
    }

    @objc(startLyricsWithStaleStatus:values:)
    public static func startLyrics(staleStatus: String, values: [String: Any]) {
        endLyrics()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            lyricsActivity = try Activity.request(attributes: YTMULyricsAttributes(staleStatus: staleStatus), content: lyricsContent(values), pushType: nil)
        } catch {
            NSLog("[YTMusicUltimate] Lyrics: %@", String(describing: error))
        }
    }

    @objc(updateLyricsWithValues:)
    public static func updateLyrics(values: [String: Any]) {
        guard let activity = lyricsActivity else { return }
        let newContent = lyricsContent(values)
        enqueue { await activity.update(newContent) }
    }

    @objc public static func endLyrics() {
        lyricsActivity = nil
        let activities = Activity<YTMULyricsAttributes>.activities
        enqueue {
            for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
