import Foundation

// Moved from ProjectCreator.swift — same type, split for maintainability.
extension ProjectCreator {
    func widgetStarter(_ request: NewProjectRequest, liveActivities: Bool) -> String {
        let name = request.name
        let widget = AppleCapability.widgetTargetName(for: name)
        let bundleItems = liveActivities
            ? "        \(widget)()\n        \(widget)LiveActivity()"
            : "        \(widget)()"
        return """
        import WidgetKit
        import SwiftUI

        struct \(widget)Entry: TimelineEntry {
            let date: Date
            let greeting: String
        }

        struct \(widget)Provider: TimelineProvider {
            func placeholder(in context: Context) -> \(widget)Entry {
                \(widget)Entry(date: Date(), greeting: "Hello from \(name)!")
            }

            func getSnapshot(in context: Context, completion: @escaping (\(widget)Entry) -> Void) {
                completion(\(widget)Entry(date: Date(), greeting: "Hello from \(name)!"))
            }

            func getTimeline(in context: Context, completion: @escaping (Timeline<\(widget)Entry>) -> Void) {
                let now = Date()
                let entry = \(widget)Entry(date: now, greeting: "Hello from \(name)!")
                let refresh = Calendar.current.date(byAdding: .minute, value: 30, to: now) ?? now.addingTimeInterval(1800)
                completion(Timeline(entries: [entry], policy: .after(refresh)))
            }
        }

        struct \(widget)EntryView: View {
            var entry: \(widget)Provider.Entry

            var body: some View {
                VStack(spacing: 8) {
                    Image(systemName: "hand.wave.fill")
                        .font(.title2)
                        .foregroundStyle(.tint)
                    Text(entry.greeting)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text(entry.date, style: .time)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        struct \(widget): Widget {
            let kind: String = "\(widget)"

            var body: some WidgetConfiguration {
                StaticConfiguration(kind: kind, provider: \(widget)Provider()) { entry in
                    if #available(iOS 17.0, *) {
                        \(widget)EntryView(entry: entry)
                            .containerBackground(.fill.tertiary, for: .widget)
                    } else {
                        \(widget)EntryView(entry: entry)
                            .padding()
                            .background()
                    }
                }
                .configurationDisplayName("\(name) Widget")
                .description("A friendly hello and the current time.")
                .supportedFamilies([.systemSmall, .systemMedium])
            }
        }

        @main
        struct \(widget)Bundle: WidgetBundle {
            var body: some Widget {
        \(bundleItems)
            }
        }
        """
        + "\n"
    }

    func liveActivityAttributesStarter(_ request: NewProjectRequest) -> String {
        let attrs = "\(request.name)LiveActivityAttributes"
        return """
        import ActivityKit
        import Foundation

        struct \(attrs): ActivityAttributes {
            public struct ContentState: Codable, Hashable {
                var title: String
                var detail: String
            }

            var name: String
        }
        """
        + "\n"
    }

    func liveActivityWidgetStarter(_ request: NewProjectRequest) -> String {
        let name = request.name
        let widget = AppleCapability.widgetTargetName(for: name)
        let attrs = "\(name)LiveActivityAttributes"
        let liveActivity = "\(widget)LiveActivity"
        return """
        import ActivityKit
        import WidgetKit
        import SwiftUI

        struct \(liveActivity): Widget {
            var body: some WidgetConfiguration {
                ActivityConfiguration(for: \(attrs).self) { context in
                    VStack(spacing: 4) {
                        Text(context.attributes.name)
                            .font(.headline)
                        Text(context.state.title)
                            .font(.subheadline)
                        Text(context.state.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .activityBackgroundTint(Color.accentColor.opacity(0.25))
                    .activitySystemActionForegroundColor(Color.primary)
                } dynamicIsland: { context in
                    DynamicIsland {
                        DynamicIslandExpandedRegion(.leading) {
                            Text(context.attributes.name)
                                .font(.caption)
                        }
                        DynamicIslandExpandedRegion(.trailing) {
                            Text(context.state.detail)
                                .font(.caption)
                        }
                        DynamicIslandExpandedRegion(.bottom) {
                            Text(context.state.title)
                                .font(.headline)
                        }
                    } compactLeading: {
                        Image(systemName: "bolt.horizontal.circle")
                    } compactTrailing: {
                        Text(context.state.detail)
                            .font(.caption2)
                    } minimal: {
                        Image(systemName: "bolt.horizontal.circle")
                    }
                }
            }
        }
        """
        + "\n"
    }
}
