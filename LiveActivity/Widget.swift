import ActivityKit
import SwiftUI
import WidgetKit

@main
struct YTMUWidgets: WidgetBundle {
    var body: some Widget {
        YTMUDownloadWidget()
    }
}

struct YTMUDownloadWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: YTMUDownloadAttributes.self) { context in
            LockScreenView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    StateIcon(state: context.state).font(.title2)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CountText(state: context.state).font(.headline)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.playlist).font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    DetailsView(context: context)
                }
            } compactLeading: {
                StateIcon(state: context.state)
            } compactTrailing: {
                CountText(state: context.state).font(.caption)
            } minimal: {
                if context.state.isDone {
                    StateIcon(state: context.state)
                } else {
                    ProgressView(value: context.state.progress)
                        .progressViewStyle(.circular)
                        .tint(.red)
                }
            }
            .keylineTint(.red)
        }
    }
}

private struct StateIcon: View {
    let state: YTMUDownloadAttributes.ContentState

    var body: some View {
        Image(systemName: state.isDone ? "checkmark.circle.fill" : "arrow.down.circle.fill")
            .foregroundStyle(state.isDone ? Color.green : Color.red)
    }
}

private struct CountText: View {
    let state: YTMUDownloadAttributes.ContentState

    var body: some View {
        Text(verbatim: "\(state.finished)/\(state.total)")
            .monospacedDigit()
            .foregroundStyle(.white)
    }
}

private struct DetailsView: View {
    let context: ActivityViewContext<YTMUDownloadAttributes>

    private var songText: String {
        let state = context.state
        if state.isDone || state.song.isEmpty { return "" }
        return state.artist.isEmpty ? state.song : "\(state.song) · \(state.artist)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !songText.isEmpty {
                Text(songText).font(.subheadline).lineLimit(1)
            }
            ProgressView(value: context.state.progress)
                .progressViewStyle(.linear)
                .tint(context.state.isDone ? .green : .red)
            Text(context.isStale ? context.attributes.staleStatus : context.state.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .foregroundStyle(.white)
    }
}

private struct LockScreenView: View {
    let context: ActivityViewContext<YTMUDownloadAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                StateIcon(state: context.state)
                Text(context.attributes.playlist).font(.headline).lineLimit(1)
                Spacer()
                CountText(state: context.state).font(.headline)
            }
            DetailsView(context: context)
        }
        .foregroundStyle(.white)
        .padding(16)
    }
}
