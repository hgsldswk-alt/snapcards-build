import SwiftUI
import UIKit
import AVFoundation
import NaturalLanguage

private extension Grade {
    var caption: String {
        switch self {
        case .again: return L("忘了")
        case .hard: return L("模糊")
        case .good: return L("记得")
        case .easy: return L("很熟")
        }
    }

    var symbol: String {
        switch self {
        case .again: return "arrow.counterclockwise"
        case .hard: return "questionmark"
        case .good: return "checkmark"
        case .easy: return "bolt.fill"
        }
    }

    var color: Color {
        switch self {
        case .again: return .coral
        case .hard: return .deck(4)
        case .good: return .forest
        case .easy: return .deck(2)
        }
    }
}

private enum ReadingVoice: String, CaseIterable {
    case automatic, chinese, english, japanese

    var label: String {
        switch self {
        case .automatic: return L("自动识别")
        case .chinese: return L("普通话")
        case .english: return L("英语")
        case .japanese: return L("日语")
        }
    }

    func language(for text: String) -> String {
        switch self {
        case .chinese: return "zh-CN"
        case .english: return "en-US"
        case .japanese: return "ja-JP"
        case .automatic:
            if text.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) {
                return "ja-JP"
            }
            let recognizer = NLLanguageRecognizer()
            recognizer.languageConstraints = [.simplifiedChinese, .traditionalChinese, .japanese, .english]
            recognizer.processString(text)
            guard let language = recognizer.dominantLanguage else { return "en-US" }
            switch language {
            case .japanese: return "ja-JP"
            case .simplifiedChinese, .traditionalChinese: return "zh-CN"
            case .english: return "en-US"
            default: return Bundle.main.preferredLocalizations.first ?? "en-US"
            }
        }
    }
}

@MainActor
private final class CardReader: ObservableObject {
    private let speaker = AVSpeechSynthesizer()

    func stop() {
        speaker.stopSpeaking(at: .immediate)
    }

    func read(_ text: String, using voice: ReadingVoice) {
        stop()
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let phrase = String(line)
            let utterance = AVSpeechUtterance(string: phrase)
            utterance.voice = AVSpeechSynthesisVoice(language: voice.language(for: phrase))
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.88
            speaker.speak(utterance)
        }
    }
}

private struct FlipFace: AnimatableModifier {
    var degrees: Double

    var animatableData: Double {
        get { degrees }
        set { degrees = newValue }
    }

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(degrees), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
            .opacity(abs(degrees) < 90 ? 1 : 0)
    }
}

private struct CardShadow: View, Animatable {
    @Environment(\.colorScheme) private var scheme
    var degrees: Double

    var animatableData: Double {
        get { degrees }
        set { degrees = newValue }
    }

    var body: some View {
        Ellipse()
            .fill(scheme == .dark ? Color.black.opacity(0.56) : Color.cardInk.opacity(0.16))
            .frame(height: 11)
            .scaleEffect(x: StudyMotion.shadowWidth(degrees: degrees), y: 1)
            .blur(radius: 5)
            .offset(y: 7)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct CardPile: Layout {
    let lift: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let top = subviews.last else { return .zero }
        let fit = ProposedViewSize(width: proposal.width, height: nil)
        var size = top.sizeThatFits(fit)
        if subviews.count > 1, let below = subviews.first {
            size.height += (below.sizeThatFits(fit).height - size.height) * lift
        }
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, view) in subviews.enumerated() {
            let isBelow = index == 0 && subviews.count > 1
            let size = ProposedViewSize(width: bounds.width, height: isBelow ? bounds.height : nil)
            view.place(at: bounds.origin, anchor: .topLeading, proposal: size)
        }
    }
}

private extension View {
    func cardPose(_ pose: StudyMotion.Pose) -> some View {
        scaleEffect(pose.scale, anchor: .top)
            .rotationEffect(.degrees(pose.tilt))
            .offset(x: pose.x, y: pose.y)
    }
}

@MainActor
struct StudyView: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicType
    @StateObject private var reader = CardReader()
    @State private var voice: ReadingVoice = .automatic
    @State private var cards: [Card]
    @State private var photos: [UUID: UIImage] = [:]
    @State private var marks: [Grade] = []
    @State private var openedAt = Date()
    @State private var back: Bool
    @State private var flipping = false
    @State private var motion: StudyMotion?
    @GestureState private var drag: CGFloat = 0
    @ScaledMetric(relativeTo: .title) private var typeScale: CGFloat = 1
    let title: String

    init(cards: [Card], title: String, showBack: Bool = false) {
        _cards = State(initialValue: cards)
        self.title = title
        _back = State(initialValue: showBack)
    }

    private var displayedIndex: Int { marks.count - (motion?.grade == nil ? 0 : 1) }
    private var busy: Bool { flipping || motion != nil }

    var body: some View {
        NavigationStack {
            Group {
                if cards.isEmpty {
                    BlankSlate(title: L("暂时没有待复习的卡片"))
                } else if displayedIndex == cards.count {
                    RoundResult(title: title, marks: marks)
                } else {
                    review(cards[displayedIndex], index: displayedIndex)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PaperBackdrop())
            .foregroundStyle(Color.ink)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭")) { dismiss() }
                }
                if displayedIndex < cards.count {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker(L("朗读语言"), selection: $voice) {
                                ForEach(ReadingVoice.allCases, id: \.self) { option in
                                    Text(option.label).tag(option)
                                }
                            }
                        } label: {
                            Image(systemName: "globe")
                        }
                        .accessibilityLabel(L("朗读语言"))
                    }
                }
            }
        }
        .reviewActivity(completed: marks.count, total: cards.count, enabled: !store.isDemo)
        .onDisappear {
            reader.stop()
            finishMotion()
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced {
                flipping = false
                finishMotion()
            }
        }
        .sensoryFeedback(.selection, trigger: back)
        .sensoryFeedback(.impact(weight: .light), trigger: marks.count)
    }

    private func review(_ card: Card, index: Int) -> some View {
        GeometryReader { proxy in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 22) {
                        HStack(spacing: 14) {
                            if !dynamicType.isAccessibilitySize {
                                ArtImage(.studyTabs).scaledToFit().frame(width: 54, height: 40)
                                    .accessibilityHidden(true)
                            }
                            ProgressView(value: Double(index + 1), total: Double(cards.count))
                                .tint(Color.forest)
                                .accessibilityLabel(L("复习进度"))
                            Text(verbatim: "\(index + 1) / \(cards.count)")
                                .font(.subheadline.bold().monospacedDigit())
                                .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                                .contentTransition(.numericText())
                        }
                        .id("progress")

                        stack(card, index: index, viewport: proxy.size)
                            .id(card.id)
                            .task(id: card.id) { await preparePhotos(for: card.id) }

                        if back {
                            controls(card)
                        } else {
                            Button { flip() } label: {
                                Text(L("查看答案")).font(.title3.bold())
                                    .frame(maxWidth: .infinity, minHeight: 54)
                                    .foregroundStyle(.white)
                                    .background(Color.brand, in: Capsule())
                            }
                            .buttonStyle(SpringPress())
                            .accessibilityIdentifier("frontReady")
                            Text(L("先试着回忆，再点卡片翻面"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(busy)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 610)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: card.id) { _, _ in scroll.scrollTo("progress", anchor: .top) }
            }
        }
    }

    private func preparePhotos(for id: UUID) async {
        guard displayedIndex < cards.count, cards[displayedIndex].id == id else { return }
        let queue = cards.dropFirst(displayedIndex).prefix(2)
        photos = photos.filter { entry in queue.contains { $0.id == entry.key } }
        for item in queue where photos[item.id] == nil {
            guard !Task.isCancelled else { return }
            let thumb = await CardPhoto.preview(item)
            guard !Task.isCancelled, displayedIndex < cards.count, cards[displayedIndex].id == id else { return }
            if let thumb { photos[item.id] = UIImage(cgImage: thumb) }
        }
    }

    private func stack(_ card: Card, index: Int, viewport: CGSize) -> some View {
        let height = min(480, max(250, viewport.height - 270))
        let movement = motion
        return TimelineView(.animation(paused: movement == nil)) { timeline in
            let frame = movement?.frame(at: timeline.date, viewportWidth: viewport.width)
                ?? StudyMotion.dragging(reduceMotion ? 0 : drag)
            CardPile(lift: frame.lift) {
                if !reduceMotion, (drag != 0 || movement != nil), cards.indices.contains(index + 1) {
                    face(cards[index + 1], isBack: false, height: height)
                        .background(alignment: .bottom) { CardShadow(degrees: 0) }
                        .fixedSize(horizontal: false, vertical: true)
                        .cardPose(frame.below)
                        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                        .mask { Rectangle().padding(-16) }
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                flippingCard(card, height: height)
                    .cardPose(frame.top)
            }
            .onChange(of: frame.finished, initial: true) { _, finished in
                if finished { finishMotion() }
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .updating($drag) { value, state, _ in
                    guard back, !busy else { return }
                    let delta = value.translation
                    if abs(delta.width) > abs(delta.height) { state = delta.width }
                }
                .onEnded { value in
                    guard back, !busy else { return }
                    let delta = value.translation
                    if let grade = StudyMotion.grade(for: delta) {
                        rate(card, grade: grade, release: delta.width)
                    } else {
                        recenter(abs(delta.width) > abs(delta.height) ? delta.width : drag)
                    }
                }
        )
    }

    private func flippingCard(_ card: Card, height: CGFloat) -> some View {
        let angle: Double = back ? 180 : 0
        let hint = motion?.grade == nil ? drag : motion?.release ?? 0
        return ZStack {
            ForEach([false, true], id: \.self) { isBack in
                face(card, isBack: isBack, height: height)
                    .layoutPriority(isBack == back ? 1 : 0)
                    .modifier(FlipFace(degrees: isBack ? angle - 180 : angle))
                    .accessibilityHidden(isBack != back)
                    .allowsHitTesting(isBack == back)
            }
        }
        .background(alignment: .bottom) { CardShadow(degrees: angle) }
        .id(reduceMotion)
        .overlay(alignment: .center) {
            if abs(hint) > 45 {
                let grade: Grade = hint < 0 ? .again : .good
                Label(grade.caption, systemImage: grade.symbol)
                    .font(.headline)
                    .padding()
                    .background(.thickMaterial, in: Capsule())
                    .overlay(Capsule().stroke(grade.color, lineWidth: 3))
            }
        }
    }

    private func face(_ card: Card, isBack: Bool, height: CGFloat) -> some View {
        let text = isBack ? card.back : card.front
        let tint = isBack ? Color.coral : Color.forest
        let button = isBack ? Color.rose : Color.brand
        return VStack(spacing: 12) {
            HStack {
                Text(isBack ? L("背面") : L("正面")).font(.subheadline.bold())
                    .padding(.horizontal, 15).padding(.vertical, 7)
                    .foregroundStyle(.white).background(button, in: Capsule())
                Spacer()
                Button { reader.read(text, using: voice) } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .frame(width: 44, height: 44)
                        .foregroundStyle(tint)
                        .background(Color.panel, in: Circle())
                }
                .accessibilityLabel(L("朗读"))
                .disabled(text.isEmpty)
            }
            Button { flip() } label: {
                VStack(spacing: 16) {
                    if isBack {
                        Text(card.front)
                            .font(.headline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Capsule().fill(tint).frame(width: 36, height: 3)
                    } else if let photo = photos[card.id] {
                        Image(uiImage: photo).resizable().scaledToFit()
                            .frame(maxHeight: 170)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .accessibilityLabel(L("卡片图片"))
                    }
                    Text(verbatim: text)
                        .font(.system(size: CGFloat(store.cardSize) * typeScale,
                                      weight: .bold, design: .serif))
                        .foregroundStyle(Color.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: height - 138)
                .padding(.bottom, 42)
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.title3).foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(isBack ? "answerFace" : "promptFace")
            .accessibilityHint(L("翻到另一面"))
        }
        .padding(20)
        .paperSurface(radius: 24)
    }

    private var roundStart: Date { store.isDemo ? store.clock : openedAt }

    private func controls(_ card: Card) -> some View {
        let practice = card.schedule.isPractice(at: roundStart)
        let count = dynamicType.isAccessibilitySize ? 1 : (dynamicType >= .xxLarge ? 2 : 4)
        return VStack(spacing: 16) {
            if practice {
                Text(L("仅本次练习，不改变卡片的复习时间。"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.forest)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("practiceOnly")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: count), spacing: 8) {
                ForEach(Grade.allCases, id: \.rawValue) { grade in
                    let filled = grade == .again || grade == .good
                    Button { rate(card, grade: grade) } label: {
                        VStack(spacing: 5) {
                            Image(systemName: grade.symbol).font(.headline)
                            Text(grade.caption).font(.subheadline.bold()).minimumScaleFactor(0.78)
                            if !practice {
                                Text(interval(card, grade: grade)).font(.caption.monospacedDigit())
                            }
                        }
                        .foregroundStyle(filled ? Color.white : Color.ink)
                        .frame(maxWidth: .infinity, minHeight: 78).padding(.vertical, 8)
                        .background {
                            if filled {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(grade == .again ? Color.rose : Color.brand)
                            } else {
                                PaperSurface(radius: 16)
                            }
                        }
                    }
                    .buttonStyle(SpringPress())
                    .accessibilityIdentifier(grade == .good ? "backReady" : "grade\(grade.rawValue)")
                }
            }
            Text(L("左滑忘了，右滑记得"))
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func interval(_ card: Card, grade: Grade) -> String {
        if grade == .again { return L("10 分钟") }
        let days = card.schedule.next(grade, at: Date()).interval
        return String(format: L("%lld 天"), Int64(days))
    }

    private func flip() {
        guard !busy else { return }
        reader.stop()
        guard !reduceMotion else {
            back.toggle()
            return
        }
        flipping = true
        withAnimation(.easeInOut(duration: 0.38), completionCriteria: .removed) {
            back.toggle()
        } completion: {
            flipping = false
        }
    }

    private func rate(_ card: Card, grade: Grade, release: CGFloat = 0) {
        guard !busy, back, marks.count < cards.count, cards[marks.count].id == card.id else { return }
        reader.stop()
        guard store.grade(card, grade, roundStart: roundStart) else {
            recenter(release)
            return
        }
        marks.append(grade)
        if reduceMotion {
            back = false
        } else {
            motion = StudyMotion(started: .now, release: release, grade: grade)
        }
    }

    private func recenter(_ release: CGFloat) {
        guard !reduceMotion, release != 0 else { return }
        motion = StudyMotion(started: .now, release: release, grade: nil)
    }

    private func finishMotion() {
        if motion?.grade != nil { back = false }
        motion = nil
    }
}

private struct RoundResult: View {
    @Environment(\.dismiss) private var dismiss
    @State private var picture: UIImage?
    let title: String
    let marks: [Grade]

    private var fraction: Double {
        Double(marks.filter(\.recalled).count) / Double(max(1, marks.count))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                scorecard
                if let picture {
                    ShareLink(item: Image(uiImage: picture),
                              preview: SharePreview(Text(L("复习成绩")), image: Image(uiImage: picture))) {
                        Label(L("分享成绩图"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Color.brand)
                    .foregroundStyle(.white)
                    .controlSize(.large)
                }
                Button(L("完成")) { dismiss() }.font(.headline)
            }
            .frame(maxWidth: 500).padding(20).frame(maxWidth: .infinity)
        }
        .task { makePicture() }
    }

    private var scorecard: some View {
        VStack(spacing: 18) {
            ArtImage(.cardFan).scaledToFit().frame(width: 108, height: 72).accessibilityHidden(true)
            Text(L("本轮完成")).font(.title2.bold())
            Text(title).font(.headline).multilineTextAlignment(.center).lineLimit(3)
            ZStack {
                Circle().stroke(Color.coral.opacity(0.75), lineWidth: 14)
                Circle().trim(from: 0, to: CGFloat(fraction))
                    .stroke(Color.forest, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 4) {
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.largeTitle.bold().monospacedDigit())
                    Text(L("记住率")).font(.caption)
                }.padding(18).minimumScaleFactor(0.6)
            }
            .frame(width: 176, height: 176).padding(.vertical, 8)
            Text(String(format: L("共复习 %lld 张"), Int64(marks.count)))
                .font(.headline)
            ForEach(Grade.allCases, id: \.rawValue) { grade in
                HStack {
                    Image(systemName: grade.symbol).foregroundStyle(grade.color).frame(width: 26)
                    Text(grade.caption)
                    Spacer()
                    Text(verbatim: "\(marks.filter { $0 == grade }.count)").bold().monospacedDigit()
                }
            }
            Divider()
            Text(L("拍照记忆卡")).font(.footnote.bold()).foregroundStyle(.secondary)
        }
        .padding(24)
        .foregroundStyle(Color.ink)
        .paperSurface(radius: 24)
    }

    @MainActor private func makePicture() {
        let artwork = scorecard.frame(width: 360).padding(24).background(PaperBackdrop())
            .environment(\.colorScheme, .light).environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: artwork)
        renderer.scale = 3
        picture = renderer.uiImage
    }
}
