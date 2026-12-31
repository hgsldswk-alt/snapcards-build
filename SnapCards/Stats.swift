import SwiftUI

struct StatsView: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.locale) private var locale
    @State private var selection: Int?
    @State private var detail: ReviewMonth?

    var body: some View {
        let calendar = studyCalendar
        let history = History(store.book.reviews, now: store.clock, calendar: calendar)
        let decks = store.decks
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                summary(history)
                activity(history, calendar: calendar)
                Text("卡组进度").font(.title2.bold()).foregroundStyle(Color.forest)
                if decks.isEmpty {
                    BlankSlate(title: L("开始学习后，在这里查看卡组进度"))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: size.isAccessibilitySize ? 270 : 300),
                                                 spacing: 12)], spacing: 12) {
                        ForEach(decks) { deck in
                            NavigationLink { DeckView(id: deck.id) } label: { progress(deck) }
                                .buttonStyle(SpringPress())
                        }
                    }
                }
            }
            .padding(18).frame(maxWidth: 800).frame(maxWidth: .infinity)
        }
        .foregroundStyle(Color.ink)
        .background { PaperBackdrop() }
        .navigationTitle(L("学习统计"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $detail) { month in
            MonthDetail(month: month).presentationDetents([.medium, .large])
        }
    }

    private var studyCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = .current
        return calendar
    }

    private func summary(_ history: History) -> some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                      : AnyLayout(HStackLayout(spacing: 10))
        let ratio = Double(history.rate) / 100
        let rate = store.book.reviews.isEmpty ? "—" : ratio.formatted(.percent.precision(.fractionLength(0)))
        return layout {
            metric(L("记住率"), rate, color: .forest)
                .accessibilityHint(L("所有复习中，选择记得或很熟的比例"))
            metric(L("连续天数"), history.streak.formatted(), color: .coral)
            if size < .xxLarge {
                ArtImage(.studyTabs).scaledToFit()
                    .frame(width: width == .regular ? 118 : 76, height: 76)
                    .accessibilityHidden(true)
            }
        }
        .tile()
    }

    private func metric(_ title: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(.largeTitle, weight: .heavy)).monospacedDigit()
                .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.subheadline.bold()).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title)).accessibilityValue(Text(value))
    }

    private func activity(_ history: History, calendar: Calendar) -> some View {
        let latest = calendar.component(.year, from: store.clock)
        let earliest = calendar.component(.year, from: history.counts.keys.min() ?? store.clock)
        let year = min(selection ?? latest, latest)
        let months = (1...12).compactMap {
            ReviewMonth(year: year, month: $0, calendar: calendar, counts: history.counts, now: store.clock)
        }
        let total = months.reduce(0) { $0 + $1.total }
        let days = months.reduce(0) { $0 + $1.activeDays }
        let columns = size.isAccessibilitySize ? 2 : (width == .regular ? 6 : 4)
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                     : AnyLayout(HStackLayout(spacing: 4))
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                Text("年度复习").font(.headline).foregroundStyle(Color.forest).accessibilityIdentifier("statsReady")
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 0) {
                    Button { selection = year - 1 } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text("上一年")).disabled(year <= earliest)
                    Text(String(year)).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                    Button { selection = year + 1 } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text("下一年")).disabled(year >= latest)
                }
                .tint(Color.coral)
                .background(Color.coral.opacity(0.08), in: Capsule())
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
                ForEach(months) { month in
                    Button { detail = month } label: { MonthMap(month: month) }
                        .buttonStyle(SpringPress())
                        .accessibilityLabel(month.label)
                        .accessibilityValue(Text("\(month.total) 次复习 · \(month.activeDays) 天"))
                        .accessibilityHint(Text("查看每日复习次数"))
                        .disabled(month.days.isEmpty)
                }
            }
            layout {
                Text("\(total) 次复习 · \(days) 天").font(.subheadline.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Text(verbatim: "0")
                    ForEach([0, 1, 5, 15, 30], id: \.self) { count in
                        RoundedRectangle(cornerRadius: 2).fill(heat(count)).frame(width: 10, height: 10)
                    }
                    Text(verbatim: "30+")
                }
                .font(.caption).accessibilityElement(children: .ignore)
                .accessibilityLabel(L("颜色由浅到深表示每天复习零到三十次以上"))
            }
        }
        .tile()
        .sensoryFeedback(.selection, trigger: year)
    }

    private func progress(_ deck: Deck) -> some View {
        let color = Color.deck(deck.color)
        let done = deck.visibleCards.filter { $0.schedule.interval > 0 }.count
        return HStack(spacing: 12) {
            if !size.isAccessibilitySize {
                Text(deck.emoji).font(.title2).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(deck.name).font(.headline).multilineTextAlignment(.leading)
                ProgressView(value: deck.progress).tint(color).accessibilityHidden(true)
                Text("已学 \(done) / \(deck.visibleCards.count) 张").font(.caption).foregroundStyle(.secondary)
            }
            Ring(value: deck.progress, color: color).fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tile().accessibilityElement(children: .combine)
    }
}

private func heat(_ count: Int) -> Color {
    switch count {
    case 0: return Color.ink.opacity(0.09)
    case 1...4: return Color.forest.opacity(0.27)
    case 5...14: return Color.forest.opacity(0.49)
    case 15...29: return Color.forest.opacity(0.74)
    default: return .forest
    }
}

private struct ReviewMonth: Identifiable {
    struct Day: Identifiable {
        let id: Date
        let count: Int
    }

    let id: Date
    let label: String
    let offset: Int
    let length: Int
    let days: [Day]
    var total: Int { days.reduce(0) { $0 + $1.count } }
    var activeDays: Int { days.filter { $0.count > 0 }.count }

    init?(year: Int, month: Int, calendar: Calendar, counts: [Date: Int], now: Date) {
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let range = calendar.range(of: .day, in: .month, for: start) else { return nil }
        id = start
        label = calendar.shortStandaloneMonthSymbols[month - 1]
        offset = (calendar.component(.weekday, from: start) + 7 - calendar.firstWeekday) % 7
        length = range.count
        days = range.compactMap { day in
            guard let date = calendar.date(byAdding: .day, value: day - 1, to: start), date <= now else { return nil }
            let key = calendar.startOfDay(for: date)
            return Day(id: key, count: counts[key, default: 0])
        }
    }
}

private struct MonthMap: View {
    let month: ReviewMonth

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(month.label).font(.caption.bold()).foregroundStyle(Color.ink)
            Canvas { context, bounds in
                let step = min(bounds.width / 7, bounds.height / 6)
                for day in 0..<month.length {
                    let index = day + month.offset
                    let cell = CGRect(x: CGFloat(index % 7) * step, y: CGFloat(index / 7) * step,
                                      width: step, height: step).insetBy(dx: step * 0.09, dy: step * 0.09)
                    let shape = Path(roundedRect: cell, cornerRadius: step * 0.18)
                    if month.days.indices.contains(day) {
                        context.fill(shape, with: .color(heat(month.days[day].count)))
                    } else {
                        context.stroke(shape, with: .color(Color.ink.opacity(0.12)), lineWidth: 0.6)
                    }
                }
            }
            .aspectRatio(7.0 / 6.0, contentMode: .fit)
        }.contentShape(Rectangle())
    }
}

private struct MonthDetail: View {
    @Environment(\.dismiss) private var dismiss
    let month: ReviewMonth

    var body: some View {
        NavigationStack {
            List(month.days.reversed()) { day in
                HStack {
                    RoundedRectangle(cornerRadius: 4).fill(heat(day.count)).frame(width: 17, height: 17)
                    Text(day.id, format: .dateTime.month().day().weekday())
                    Spacer()
                    Text("\(day.count) 次复习").font(.callout.monospacedDigit())
                }.accessibilityElement(children: .combine)
                    .listRowBackground(Color.panel)
            }
            .scrollContentBackground(.hidden)
            .background { PaperBackdrop() }
            .navigationTitle(month.id.formatted(.dateTime.year().month(.wide)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }
}
