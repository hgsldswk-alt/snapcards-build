import AppIntents
import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

struct ReviewCardIntent: AppIntent {
    static var title: LocalizedStringResource = "复习一张卡"
    static var openAppWhenRun = false
    static var isDiscoverable: Bool { false }
    @Parameter(title: "卡片") var cardID: String
    @Parameter(title: "操作") var operation: Int
    @Parameter(title: "背面") var wasBack: Bool
    @Parameter(title: "复习时间") var due: Double

    init() {}
    init(card: Card, action: WidgetReview.Action, review: WidgetReview) {
        cardID = WidgetTarget(cardID: card.id, restoreID: review.restoreID).encoded
        due = card.schedule.due.timeIntervalSinceReferenceDate
        operation = action.rawValue
        wasBack = review.showingBack
    }

    func perform() async throws -> some IntentResult {
        defer { WidgetCenter.shared.reloadTimelines(ofKind: WidgetReview.kind) }
        guard let target = WidgetTarget(encoded: cardID), let action = WidgetReview.Action(rawValue: operation) else {
            return .result()
        }
        do {
            try Archive().update { book in
                try target.apply(action, wasBack: wasBack, in: &book, now: Date(),
                                 premium: Archive.unlocked, expectedDue: Date(timeIntervalSinceReferenceDate: due))
            }
        } catch Archive.Failure.changed {
            return .result()
        }
        return .result()
    }
}

private struct Entry: TimelineEntry {
    let date: Date
    let review: WidgetReview?
    let premium: Bool
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        let cards = (1...12).map { _ in Card(front: "海", back: "うみ · sea") }
        let deck = Deck(name: "", emoji: "", color: 0, cards: cards)
        let now = Date()
        let reviews = (0..<7).map { Review(date: now.addingTimeInterval(-86400 * Double($0)), grade: .good) }
        return Entry(date: now, review: WidgetReview(book: Book(decks: [deck], reviews: reviews), now: now), premium: true)
    }

    private func current() -> Entry {
        let now = Date()
        let review = (try? Archive().load()).map { WidgetReview(book: $0, now: now) }
        return Entry(date: now, review: review, premium: Archive.unlocked)
    }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = current()
        let retry = entry.date.addingTimeInterval(900)
        let midnight = Calendar.current.dateInterval(of: .day, for: entry.date)?.end ?? retry
        let next = min(midnight, entry.review?.next ?? midnight)
        completion(Timeline(entries: [entry], policy: .after(entry.review == nil ? retry : next)))
    }
}

private struct WidgetArt {
    let paper = WidgetArt.load(.widgetPaper)
    let cards = WidgetArt.load(.widgetCards)

    private static func load(_ asset: ArtAsset) -> Image {
        guard let input = UIImage(named: asset.rawValue) else { return Image(asset.rawValue) }
        return Image(uiImage: input.preparingForDisplay() ?? input)
    }

    func fan(_ width: CGFloat) -> some View {
        cards.resizable().scaledToFit().frame(width: width, height: width * 0.76)
            .accessibilityHidden(true)
    }
}

private struct WidgetPaper: View {
    @Environment(\.colorScheme) private var scheme
    let art: WidgetArt

    var body: some View {
        Color(uiColor: .secondarySystemBackground)
            .overlay {
                art.paper.resizable().scaledToFill()
                    .opacity(scheme == .dark ? 0.09 : 0.85)
            }
            .clipped().accessibilityHidden(true)
    }
}

private struct CardWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    let art: WidgetArt
    let entry: Entry
    private var locked: Bool { !entry.premium && family != .systemSmall }
    private let green = Color(red: 0.14, green: 0.30, blue: 0.24)
    private let rose = Color(red: 0.68, green: 0.22, blue: 0.32)

    var body: some View {
        Group {
            if locked {
                VStack(spacing: 3) {
                    Image(systemName: "lock.fill")
                    if family != .accessoryCircular { Text("解锁高级版").font(.caption.bold()) }
                }
                .accessibilityLabel(Text("解锁高级版"))
            } else if let item = entry.review {
                content(item)
            } else {
                Image(systemName: "lock.open").accessibilityLabel(Text("打开应用"))
            }
        }
        .widgetURL(URL(string: locked ? "snapcards://unlock" : "snapcards://review"))
        .containerBackground(for: .widget) {
            if family == .systemSmall || family == .systemMedium { WidgetPaper(art: art) }
            else { Color.clear }
        }
    }

    @ViewBuilder private func content(_ item: WidgetReview) -> some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    art.fan(22)
                    Text(String(item.count)).font(.headline.monospacedDigit()).minimumScaleFactor(0.5)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("待复习 \(item.count) 张"))
        case .systemSmall:
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Text("今日复习").font(.caption.bold()).widgetAccentable()
                    Spacer(minLength: 0)
                    art.fan(36)
                }
                Spacer(minLength: 0)
                Text(String(item.count)).font(.system(size: 51, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.4)
                    .foregroundStyle(scheme == .dark ? Color(red: 0.69, green: 0.88, blue: 0.76) : green)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
                Label("连续 \(item.streak) 天", systemImage: "flame.fill").font(.caption.bold())
                    .foregroundStyle(scheme == .dark ? Color(red: 1, green: 0.68, blue: 0.73) : rose)
            }
            .frame(maxWidth: .infinity, alignment: .leading).lineLimit(1).minimumScaleFactor(0.7)
        default:
            if let card = item.card {
                VStack(spacing: 5) {
                    Button(intent: ReviewCardIntent(card: card, action: .flip, review: item)) {
                        HStack(spacing: 5) {
                            art.fan(family == .accessoryRectangular ? 22 : 42)
                            Text(item.showingBack ? card.back : card.front)
                                .font(family == .accessoryRectangular ? .headline : .title3.bold())
                                .lineLimit(2).minimumScaleFactor(0.65).privacySensitive()
                            Spacer(minLength: 2)
                            Image(systemName: "arrow.triangle.2.circlepath").widgetAccentable()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityHint(Text("轻点翻面"))
                    if family == .systemMedium {
                        HStack {
                            score(card, .again, item, "忘了", rose)
                            score(card, .good, item, "记得", green)
                        }
                    }
                }
            } else {
                HStack {
                    art.fan(32)
                    Text("今天复习完了").font(.headline).lineLimit(2).minimumScaleFactor(0.7)
                }
            }
        }
    }

    private func score(_ card: Card, _ action: WidgetReview.Action, _ review: WidgetReview, _ title: String, _ color: Color) -> some View {
        Button(intent: ReviewCardIntent(card: card, action: action, review: review)) {
            Text(L(title)).font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(.borderedProminent).tint(color)
    }
}

private struct SnapCardsWidget: Widget {
    var art = WidgetArt()
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetReview.kind, provider: Provider()) { entry in
            CardWidgetView(art: art, entry: entry)
        }
        .configurationDisplayName("拍照记忆卡")
        .description("查看待复习数，翻卡并打分。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .systemSmall, .systemMedium])
    }
}

private struct ReviewProgressWidget: Widget {
    var art = WidgetArt()

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReviewAttributes.self) { context in
            HStack(spacing: 14) {
                art.fan(68)
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("复习进度").font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer()
                        count(context)
                    }
                    bar(context)
                }
            }
            .padding(16)
            .background { WidgetPaper(art: art) }
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack {
                        art.fan(38)
                        Text("复习进度").font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) { count(context) }
                DynamicIslandExpandedRegion(.bottom) { bar(context).padding(.vertical, 6) }
            } compactLeading: {
                art.fan(24)
            } compactTrailing: {
                Text(String(max(0, context.attributes.total - context.state.completed)))
                    .font(.caption.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.55)
                    .accessibilityLabel(Text("待复习 \(max(0, context.attributes.total - context.state.completed)) 张"))
            } minimal: {
                art.fan(22)
            }
        }
    }

    private func count(_ context: ActivityViewContext<ReviewAttributes>) -> some View {
        Text(verbatim: "\(context.state.completed) / \(context.attributes.total)")
            .font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            .contentTransition(.numericText())
    }

    private func bar(_ context: ActivityViewContext<ReviewAttributes>) -> some View {
        ProgressView(value: Double(context.state.completed), total: Double(max(1, context.attributes.total)))
            .tint(Color(red: 0.78, green: 0.36, blue: 0.45))
            .accessibilityLabel(Text("复习进度"))
    }
}

@main
struct SnapCardsWidgets: WidgetBundle {
    private let art = WidgetArt()

    var body: some Widget {
        SnapCardsWidget(art: art)
        ReviewProgressWidget(art: art)
    }
}
