import Foundation

enum Demo: String, CaseIterable {
    case home, scan, front, back, library, stats, print, paywall

    static func fromArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> Demo? {
        guard let index = arguments.firstIndex(of: "-demo"), arguments.indices.contains(index + 1) else { return nil }
        return Demo(rawValue: arguments[index + 1])
    }

    static let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12)) ?? Date()

    static func sample(forHome: Bool = false) -> Book {
        #if DEBUG
        if !forHome, fromArguments() == .front,
           ProcessInfo.processInfo.arguments.contains("-study20-fixture"),
           let lesson = Lesson.all.first(where: { $0.id == "nato" }) {
            var deck = lesson.deck(language: 1)
            deck.cards = Array(deck.cards.prefix(20))
            return Book(decks: [deck])
        }
        #endif
        let terms = [
            ["木漏れ日", "こもれび", "透过树叶的阳光", "Sunlight filtering through leaves", "葉の間から差す日光"],
            ["夕焼け", "ゆうやけ", "晚霞", "Sunset glow", "日暮れに空が赤くなること"],
            ["青空", "あおぞら", "蓝天", "Blue sky", "晴れ渡った空"],
            ["花火", "はなび", "烟花", "Fireworks", "夜空に咲く火の花"],
            ["朝露", "あさつゆ", "晨露", "Morning dew", "朝に草木につく露"],
            ["春風", "はるかぜ", "春风", "Spring breeze", "春に吹く穏やかな風"],
            ["星空", "ほしぞら", "星空", "Starry sky", "星が輝く夜空"],
            ["初雪", "はつゆき", "初雪", "First snow", "その冬の最初の雪"],
            ["雨音", "あまおと", "雨声", "Sound of rain", "雨が降る音"],
            ["紅葉", "もみじ", "红叶", "Autumn leaves", "秋に赤く色づいた葉"],
            ["潮風", "しおかぜ", "海风", "Sea breeze", "海から吹く風"],
            ["真夏", "まなつ", "盛夏", "Midsummer", "夏の最も暑い時期"]
        ]
        let words = terms.map { Card(front: $0[0], back: $0[1] + "\n" + $0[2 + Lesson.language]) }
        let title = forHome ? L("季节词语") : L("日语里的四季")
        var decks = [Deck(name: title, emoji: "🍁", color: 1, cards: words)]
        let lessons = forHome ? ["flags", "verbs", "elements"] : ["flags", "verbs", "elements", "hiragana"]
        let dueCounts = forHome ? [5, 6, 4, 3] : [5, 6, 4, 2, 1]
        for id in lessons {
            guard let lesson = Lesson.all.first(where: { $0.id == id }) else { continue }
            var deck = lesson.deck()
            if forHome && id == "flags" { deck.name = L("国旗与首都") }
            if forHome && id == "verbs" { deck.name = L("不规则动词") }
            decks.append(deck)
        }
        for i in decks.indices {
            for j in decks[i].cards.indices {
                let learned = j >= [2, 4, 3, 2, 1][i] && j < decks[i].cards.count * (9 - i) / 10
                var schedule = Schedule()
                if learned { schedule = schedule.next(.easy, at: now) }
                schedule.due = now.addingTimeInterval(j < dueCounts[i] ? -600 : 86400)
                decks[i].cards[j].schedule = schedule
            }
        }
        var reviews: [Review] = []
        for day in 0..<350 where day < 16 || (day > 16 && (day * 13 % 17) > 3) {
            let date = Calendar.current.date(byAdding: .day, value: -day, to: now) ?? now
            for j in 0..<(3 + (day * 23 + 11) % 35) {
                reviews.append(Review(date: date, grade: (j + day) % 8 == 0 ? .hard : .good))
            }
        }
        return Book(decks: decks, reviews: reviews)
    }
}
