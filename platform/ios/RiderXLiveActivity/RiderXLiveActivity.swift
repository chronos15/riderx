import ActivityKit
import SwiftUI
import WidgetKit

struct LiveActivitiesAppAttributes: ActivityAttributes, Identifiable {
    public typealias LiveDeliveryData = ContentState

    public struct ContentState: Codable, Hashable {}

    var id = UUID()
}

extension LiveActivitiesAppAttributes {
    func prefixedKey(_ key: String) -> String { "\(id)_\(key)" }
}

private let riderXDefaults = UserDefaults(suiteName: "group.io.ridex.uberClientApp")!

@available(iOSApplicationExtension 16.1, *)
private struct RiderXActivityView: View {
    let context: ActivityViewContext<LiveActivitiesAppAttributes>

    private func string(_ key: String, fallback: String = "") -> String {
        riderXDefaults.string(forKey: context.attributes.prefixedKey(key)) ?? fallback
    }

    private var progress: Double {
        Double(riderXDefaults.integer(forKey: context.attributes.prefixedKey("progress")))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Rider X")
                    .font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 8)
                driverImage
                vehicleImage
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(string("headline", fallback: "Motorista a caminho"))
                        .font(.system(size: 22, weight: .bold))
                        .lineLimit(1)
                    Text(string("vehicleLine", fallback: "Veículo confirmado"))
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(string("driverName", fallback: "Motorista Rider X"))
                        .font(.system(size: 12, weight: .light))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
            }

            ProgressView(value: max(0, min(progress, 100)), total: 100)
                .tint(Color(red: 47 / 255, green: 107 / 255, blue: 1))
        }
        .padding(16)
        .widgetURL(URL(string: string("deepLink", fallback: "riderx://ride")))
    }

    @ViewBuilder
    private var driverImage: some View {
        let value = string("driverAvatarUrl")
        if let url = URL(string: value), !value.isEmpty {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.crop.circle.fill").resizable()
            }
            .frame(width: 38, height: 38)
            .clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .foregroundStyle(.secondary)
                .frame(width: 38, height: 38)
        }
    }

    @ViewBuilder
    private var vehicleImage: some View {
        let value = string("vehiclePhotoUrl")
        if let url = URL(string: value), !value.isEmpty {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: "car.side.fill").resizable().scaledToFit()
            }
            .frame(width: 74, height: 42)
        } else {
            Image(systemName: "car.side.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(Color(red: 47 / 255, green: 107 / 255, blue: 1))
                .frame(width: 68, height: 38)
        }
    }
}

@available(iOSApplicationExtension 16.1, *)
struct RiderXLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LiveActivitiesAppAttributes.self) { context in
            RiderXActivityView(context: context)
                .activityBackgroundTint(Color(uiColor: .secondarySystemBackground))
                .activitySystemActionForegroundColor(.primary)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Rider X", systemImage: "car.side.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(red: 47 / 255, green: 107 / 255, blue: 1))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(riderXDefaults.string(forKey: context.attributes.prefixedKey("headline")) ?? "A caminho")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(riderXDefaults.string(forKey: context.attributes.prefixedKey("vehicleLine")) ?? "Veículo confirmado")
                            .font(.system(size: 12, weight: .light))
                            .lineLimit(1)
                        ProgressView(
                            value: Double(riderXDefaults.integer(forKey: context.attributes.prefixedKey("progress"))),
                            total: 100
                        )
                        .tint(Color(red: 47 / 255, green: 107 / 255, blue: 1))
                    }
                }
            } compactLeading: {
                Image(systemName: "car.side.fill")
                    .foregroundStyle(Color(red: 47 / 255, green: 107 / 255, blue: 1))
            } compactTrailing: {
                Text("\(riderXDefaults.integer(forKey: context.attributes.prefixedKey("etaMinutes")))m")
                    .font(.system(size: 12, weight: .semibold))
            } minimal: {
                Image(systemName: "car.side.fill")
                    .foregroundStyle(Color(red: 47 / 255, green: 107 / 255, blue: 1))
            }
            .widgetURL(URL(string: riderXDefaults.string(forKey: context.attributes.prefixedKey("deepLink")) ?? "riderx://ride"))
            .keylineTint(Color(red: 47 / 255, green: 107 / 255, blue: 1))
        }
    }
}
