import ActivityKit

// Compiled into both the library for the app and the extension. The system matches them by name.
struct YTMUDownloadAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var song: String
        var artist: String
        var status: String
        var finished: Int
        var total: Int
        var progress: Double
        var isDone: Bool
    }

    var playlist: String
    var staleStatus: String // Shown when the app stopped updating it
}
