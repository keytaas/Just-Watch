import SwiftUI
import WidgetKit

struct ContinueTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: ContinueSnapshot?
}

struct ContinueProvider: TimelineProvider {
    func placeholder(in context: Context) -> ContinueTimelineEntry {
        ContinueTimelineEntry(date: .now, snapshot: ContinueSnapshot(entries: [
            .init(id: "1", title: "Frieren", subtitle: "Episodio 5", progress: 0.4, poster: nil),
            .init(id: "2", title: "Dandadan", subtitle: "Episodio 2", progress: 0.7, poster: nil),
        ], updated: .now))
    }
    func getSnapshot(in context: Context, completion: @escaping (ContinueTimelineEntry) -> Void) {
        completion(ContinueTimelineEntry(date: .now, snapshot: ContinueSnapshot.load() ?? placeholder(in: context).snapshot))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ContinueTimelineEntry>) -> Void) {
        // La app pide recargar al cambiar «Continuar viendo»; por si acaso, cada hora.
        completion(Timeline(entries: [ContinueTimelineEntry(date: .now, snapshot: ContinueSnapshot.load())],
                            policy: .after(.now.addingTimeInterval(3600))))
    }
}

private let accent = LinearGradient(colors: [Color(red: 0.55, green: 0.45, blue: 1), Color(red: 1, green: 0.42, blue: 0.75)],
                                    startPoint: .leading, endPoint: .trailing)

private struct Poster: View {
    let name: String?
    var body: some View {
        Group {
            if let name, let url = ContinueSnapshot.folder?.appendingPathComponent(name),
               let img = UIImage(contentsOfFile: url.path) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.08).overlay(Image(systemName: "play.fill").foregroundStyle(.secondary))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct Bar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule().fill(accent).frame(width: max(4, g.size.width * value))
            }
        }
        .frame(height: 4)
    }
}

struct ContinueWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ContinueTimelineEntry

    var body: some View {
        let items = entry.snapshot?.entries ?? []
        Group {
            if items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "play.circle.fill").font(.title).foregroundStyle(accent)
                    Text("Nada a medias").font(.caption.bold())
                    Text("Lo que empiece a ver en Just-Play saldrá aquí.").font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            } else if family == .systemSmall, let e = items.first {
                VStack(alignment: .leading, spacing: 6) {
                    Poster(name: e.poster).frame(maxWidth: .infinity, maxHeight: .infinity)
                    Text(e.title).font(.caption.bold()).lineLimit(1)
                    if let s = e.subtitle { Text(s).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                    Bar(value: e.progress)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Continuar viendo").font(.caption.bold()).foregroundStyle(accent)
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(items.prefix(family == .systemLarge ? 3 : 3)) { e in
                            VStack(alignment: .leading, spacing: 4) {
                                Poster(name: e.poster).aspectRatio(2 / 3, contentMode: .fit)
                                Text(e.title).font(.caption2.bold()).lineLimit(1)
                                Bar(value: e.progress)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .containerBackground(for: .widget) { Color(red: 0.05, green: 0.05, blue: 0.08) }
        .widgetURL(URL(string: "justplay://continuar"))
    }
}

struct ContinueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ContinueWidget", provider: ContinueProvider()) { ContinueWidgetView(entry: $0) }
            .configurationDisplayName("Continuar viendo")
            .description("Lo que dejó a medias en Just-Play.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct JustPlayWidgets: WidgetBundle {
    var body: some Widget { ContinueWidget() }
}
