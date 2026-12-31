import SwiftUI

struct SpeakingEntry: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dynamicTypeSize) private var size
    let deck: Deck

    var body: some View {
        let count = deck.speakingCards(retryOnly: true).count
        let layout = size >= .xLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Button { store.sheet = .speaking(deck, retryOnly: false) } label: {
                Label("口语练习", systemImage: "text.bubble")
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .accessibilityIdentifier("speakingStart")
            .disabled(deck.speakingCards(retryOnly: false).isEmpty)
            if count > 0 {
                Button { store.sheet = .speaking(deck, retryOnly: true) } label: {
                    Text("只练弱句（\(count)）").frame(maxWidth: .infinity, minHeight: 32)
                }
                .tint(Color.coral).accessibilityIdentifier("speakingRetry")
            }
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Color.forest)
        .font(.subheadline.bold()).multilineTextAlignment(.center)
    }
}

struct SpeakingView: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var typeScale: CGFloat = 1
    @AccessibilityFocusState private var focus: Part?
    @State private var round: SpeakingRound
    private let deckID: UUID
    private enum Part: Hashable { case prompt, answer, summary }

    init(deck: Deck, retryOnly: Bool) {
        deckID = deck.id
        _round = State(initialValue: SpeakingRound(deck: deck, retryOnly: retryOnly))
    }

    var body: some View {
        NavigationStack {
            Group {
                if let deck = store.book.decks.first(where: { $0.id == deckID && $0.deletedAt == nil }) {
                    if let card = round.current {
                        practice(card, name: deck.name).id(card.id)
                    } else if round.count > 0 {
                        summary(deck)
                    } else {
                        BlankSlate(title: round.retryOnly ? L("没有需要重练的卡片") : L("没有卡片"))
                    }
                } else { BlankSlate(title: L("卡组已移到回收站")) }
            }
            .background { PaperBackdrop() }
            .navigationTitle(round.retryOnly ? L("弱句复练") : L("口语练习"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.accessibilityIdentifier("speakingClose")
                }
            }
            .sensoryFeedback(.selection, trigger: round.index)
        }
    }

    private func practice(_ card: Card, name: String) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(verbatim: name).font(.headline).foregroundStyle(Color.forest)
                    HStack {
                        ProgressView(value: Double(round.index), total: Double(round.count))
                            .tint(Color.forest).accessibilityHidden(true)
                        Text(verbatim: "\(round.index + 1) / \(round.count)").monospacedDigit()
                            .accessibilityIdentifier("speakingPosition")
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        Label("看提示，先开口回答", systemImage: "text.bubble")
                            .font(.headline).foregroundStyle(Color.forest)
                        face(card.front, part: .prompt)
                        if round.revealed {
                            Divider()
                            Label("参考答案", systemImage: "checkmark.bubble")
                                .font(.headline).foregroundStyle(Color.coral).id(Part.answer)
                            face(card.back, part: .answer)
                        }
                    }
                    .tile(padding: 20)
                    if round.revealed {
                        rating(card)
                    } else {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { round.reveal(card.id) }
                        } label: {
                            Label("查看答案", systemImage: "eye").frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                        .tint(Color.brand).foregroundStyle(.white).accessibilityIdentifier("speakingReveal")
                    }
                    Text("自己对照答案，不录音、不自动评分。需重练的卡会保存在本卡组，不影响普通复习。")
                        .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(20).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .onAppear { focus = .prompt }
            .onChange(of: round.revealed) { _, visible in
                if visible {
                    proxy.scrollTo(Part.answer, anchor: .top)
                    focus = .answer
                }
            }
        }
    }

    private func face(_ text: String, part: Part) -> some View {
        Text(verbatim: text)
            .font(.system(size: CGFloat(store.cardSize) * typeScale, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .accessibilityIdentifier(part == .prompt ? "speakingPrompt" : "speakingAnswer")
            .accessibilityFocused($focus, equals: part)
    }

    private func rating(_ card: Card) -> some View {
        VStack(spacing: 10) {
            Button { answer(card, needsRetry: true) } label: {
                Label("需重练", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered).tint(Color.coral).accessibilityIdentifier("speakingAgain")
            Button { answer(card, needsRetry: false) } label: {
                Label("已掌握", systemImage: "checkmark").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent).tint(Color.brand).foregroundStyle(.white)
            .accessibilityIdentifier("speakingMastered")
        }
        .buttonBorderShape(.capsule).controlSize(.large)
    }

    private func answer(_ card: Card, needsRetry: Bool) {
        round.answer(card.id, needsRetry: needsRetry) { current, retry in
            store.commit { try $0.recordSpeaking(current, in: deckID, needsRetry: retry) }
        }
    }

    private func summary(_ deck: Deck) -> some View {
        let remaining = deck.speakingCards(retryOnly: true).count
        return ScrollView {
            VStack(spacing: 20) {
                ArtImage(.cardFan).scaledToFit().frame(width: 144, height: 104).accessibilityHidden(true)
                Text("口语练习完成").font(.title2.bold()).foregroundStyle(Color.forest)
                    .accessibilityIdentifier("speakingComplete").accessibilityFocused($focus, equals: .summary)
                Text("本轮掌握 \(round.mastered) / \(round.count) 张").font(.headline).foregroundStyle(Color.ink)
                if remaining > 0 {
                    Button { round = SpeakingRound(deck: deck, retryOnly: true) } label: {
                        Text("只练弱句（\(remaining)）").frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent).tint(Color.brand).foregroundStyle(.white)
                    .accessibilityIdentifier("speakingRepeat")
                } else {
                    Text("没有需要重练的卡片").foregroundStyle(Color.forest)
                }
                Button("完成") { dismiss() }.buttonStyle(.bordered).tint(Color.forest)
                    .accessibilityIdentifier("speakingDone")
            }
            .buttonBorderShape(.capsule).controlSize(.large).multilineTextAlignment(.center)
            .tile(padding: 24).padding(20).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .onAppear { focus = .summary }
    }
}
