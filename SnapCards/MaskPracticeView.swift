import SwiftUI

struct MaskAnswerGraphic: View {
    let crop: CGImage
    let number: Int

    init?(image: CGImage, item: MaskPractice.Item) {
        let pixels = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
        guard let rect = item.cropRect(in: pixels), let region = image.cropping(to: rect) else { return nil }
        crop = region
        number = item.number
    }

    var body: some View {
        Image(crop, scale: 1, label: Text("遮挡区 \(number) 的答案")).resizable().scaledToFit()
    }
}

struct MaskPracticeView: View {
    let image: CGImage
    let regions: [PhotoMask]
    let session: UUID
    @Binding private var presented: UUID?
    @State private var round: MaskPractice
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var focus: Focus?
    private enum Focus: Hashable { case question, answer, summary }

    init(image: CGImage, regions: [PhotoMask], session: UUID, presented: Binding<UUID?>) {
        self.image = image
        self.regions = regions
        self.session = session
        _presented = presented
        _round = State(initialValue: MaskPractice(regions))
    }

    var body: some View {
        let turn = round.token
        GeometryReader { proxy in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 12) {
                        if let item = round.current {
                            HStack {
                                Text("遮挡区 \(item.number)").font(.headline)
                                    .accessibilityIdentifier("practiceBox")
                                    .accessibilityFocused($focus, equals: .question)
                                Spacer(minLength: 4)
                                Text(verbatim: "\(round.index + 1) / \(round.queue.count)")
                                    .monospacedDigit().accessibilityIdentifier("practicePosition")
                            }
                            .foregroundStyle(Color.forest).id(Focus.question)
                            ProgressView(value: Double(round.index), total: Double(round.queue.count))
                                .tint(Color.forest).accessibilityHidden(true)
                            let wide = proxy.size.width > 560 && proxy.size.height < 450 && !size.isAccessibilitySize
                            let layout = wide ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 14))
                            layout {
                                coveredPage(item)
                                    .frame(height: max(160, proxy.size.height * (wide ? 0.68 : 0.48)))
                                actions(item, turn: round.token)
                            }
                        } else {
                            summary(turn: round.token).id(Focus.summary)
                        }
                    }
                    .padding(16).frame(maxWidth: 900).frame(maxWidth: .infinity)
                }
                .onChange(of: round.token) { _, _ in
                    let target: Focus = round.current == nil ? .summary : .question
                    scroll.scrollTo(target, anchor: .top)
                    focus = target
                }
                .onChange(of: round.revealed) { _, shown in
                    if shown { scroll.scrollTo(Focus.answer, anchor: .top); focus = .answer }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("结束练习") { exit(turn) }.accessibilityIdentifier("practiceExit")
            }
        }
        .sensoryFeedback(.selection, trigger: round.index)
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
        .allowsHitTesting(phase == .active)
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { round.conceal() }
        }
    }

    private func exit(_ turn: UUID) {
        guard phase == .active else { return }
        round.close(turn, session: session, presented: &presented)
    }

    private func coveredPage(_ item: MaskPractice.Item) -> some View {
        GeometryReader { proxy in
            let fitted = PhotoMask.fitted(pixels, in: proxy.size)
            let rect = item.box.frame(in: fitted)
            let page = ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1).resizable()
                    .frame(width: fitted.width, height: fitted.height)
                ForEach(regions) { region in
                    let frame = region.frame(in: fitted)
                    Rectangle().fill(Color.rose)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }
                Rectangle().fill(Color.brand)
                    .overlay { Rectangle().strokeBorder(.white, lineWidth: 2) }
                    .overlay { Rectangle().stroke(Color.brand, lineWidth: 2) }
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: rect)
            }
            .frame(width: fitted.width, height: fitted.height, alignment: .topLeading)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-mask-fixture") {
                page.accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "Practice page"))
                    .accessibilityIdentifier("practicePage")
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            } else {
                page.accessibilityHidden(true).position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            #else
            page.accessibilityHidden(true).position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            #endif
        }
    }

    private var pixels: CGSize { CGSize(width: CGFloat(image.width), height: CGFloat(image.height)) }

    private func actions(_ item: MaskPractice.Item, turn: UUID) -> some View {
        VStack(spacing: 10) {
            if round.revealed {
                if let answer = MaskAnswerGraphic(image: image, item: item) {
                    answer
                        .frame(maxWidth: .infinity, minHeight: 48, maxHeight: 128)
                        .id(Focus.answer)
                        .accessibilityIdentifier("practiceAnswer")
                        .accessibilityFocused($focus, equals: .answer)
                    let layout = size >= .xLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Button { round.rate(turn, again: true) } label: {
                            Text("需重练").frame(maxWidth: .infinity, minHeight: 34)
                        }.tint(Color.rose).accessibilityIdentifier("practiceAgain")
                        Button { round.rate(turn, again: false) } label: {
                            Text("记得").frame(maxWidth: .infinity, minHeight: 34)
                        }.tint(Color.brand).accessibilityIdentifier("practiceGotIt")
                    }
                } else {
                    Text("无法显示这一处，请返回重新框选。").id(Focus.answer)
                    Button("返回框选") { exit(turn) }
                }
            } else {
                Text("回想深绿框里的内容，再核对答案。")
                    .font(.subheadline).foregroundStyle(Color.forest)
                Button { round.reveal(turn) } label: {
                    Label("查看答案", systemImage: "eye").frame(maxWidth: .infinity, minHeight: 34)
                }.tint(Color.brand).accessibilityIdentifier("practiceReveal")
            }
            if regions.contains(where: { $0.id != item.id && $0.frame(in: pixels).intersects(item.box.frame(in: pixels)) }) {
                Text("框有重叠，答案可能包含邻框的一部分。")
                    .font(.footnote).foregroundStyle(Color.coral).accessibilityIdentifier("practiceOverlap")
            }
        }
        .font(.headline).multilineTextAlignment(.center)
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        .tile(padding: 12)
    }

    private func summary(turn: UUID) -> some View {
        VStack(spacing: 18) {
            ArtImage(.cardFan).scaledToFit().frame(height: 130)
            Text("本轮完成").font(.title2.bold()).accessibilityIdentifier("practiceComplete")
                .accessibilityFocused($focus, equals: .summary)
            Text("本轮记住 \(round.remembered) / \(round.queue.count) 处")
                .font(.headline).monospacedDigit().accessibilityIdentifier("practiceScore")
            if round.retryCount > 0 {
                Button { round.retry(turn) } label: {
                    Text("只练没记住的 \(round.retryCount) 处").frame(maxWidth: .infinity, minHeight: 34)
                }.tint(Color.rose).accessibilityIdentifier("practiceRetry")
            }
            Button { exit(turn) } label: {
                Text("返回原图").frame(maxWidth: .infinity, minHeight: 34)
            }.tint(Color.brand).accessibilityIdentifier("practiceDone")
            Text("仅本次练习，不改变卡片的复习时间。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center).buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule).tile()
    }
}
