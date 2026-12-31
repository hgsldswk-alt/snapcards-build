import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage("showDeckDetails") private var showDetails = false
    @State private var demoDetails = false
    @State private var picking = false
    @State private var library = false
    @State private var stats = false
    @State private var settings = false
    @State private var search = ""

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let wide = proxy.size.width >= 740 && proxy.size.width > proxy.size.height && !size.isAccessibilitySize
                let width = min(wide ? 1060 : 552, proxy.size.width * 0.893)
                let column = wide ? width * 0.48 : width
                let compact = proxy.size.height < column * 1.99
                let gap = column * (compact ? 0.041 : 0.059)
                let top = compact ? column * 0.02 : min(column * 0.11, max(column * 0.055, (proxy.size.height - column * 1.79) / 3))
                ScrollView {
                    VStack(spacing: gap) {
                        masthead(column).frame(maxWidth: 552)
                            .padding(.bottom, compact ? 0 : column * 0.022)
                        let layout = wide
                            ? AnyLayout(HStackLayout(alignment: .top, spacing: width - 2 * column))
                            : AnyLayout(VStackLayout(spacing: gap))
                        layout {
                            TodayCard(openLibrary: { library = true }).frame(width: column)
                            VStack(spacing: gap) { decks(column) }.frame(width: column)
                        }
                    }
                    .frame(width: width)
                    .padding(.top, top)
                    .padding(.bottom, compact ? 8 : 16)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom, spacing: 0) { cameraButton(min(552, width)) }
            }
            .background { PaperBackdrop() }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $library) { LibraryView() }
            .navigationDestination(isPresented: $stats) { StatsView() }
            .navigationDestination(isPresented: $settings) { SettingsView() }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .snapdeck, .snapbackup]) { result in
                if let url = try? result.get() { Task { await store.receive(url) } }
            }
            .sensoryFeedback(.success, trigger: store.decks.count)
        }
    }

    private func masthead(_ width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Menu {
                Button(action: scan) { Label("拍照建卡", systemImage: "camera") }
                Button { store.sheet = .editor(nil, nil) } label: { Label("手动建卡", systemImage: "pencil") }
                Button { picking = true } label: { Label("导入文件", systemImage: "square.and.arrow.down") }
                Button { library = true } label: { Label("内置库", systemImage: "books.vertical") }
            } label: { menuIcon("plus.circle") }
            .accessibilityLabel(Text("添加卡片"))

            Text("拍照记忆卡")
                .font(.system(size: min(68, width * 0.147), weight: .heavy))
                .foregroundStyle(Color.forest).lineLimit(1).minimumScaleFactor(0.62)
                .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)

            Menu {
                Button { stats = true } label: { Label("学习统计", systemImage: "chart.bar") }
                Button { settings = true } label: { Label("设置", systemImage: "gearshape") }
                Toggle("显示卡组详情", isOn: store.isDemo ? $demoDetails : $showDetails)
            } label: { menuIcon("ellipsis.circle") }
            .accessibilityLabel(Text("更多操作"))
        }
    }

    private func menuIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 21, weight: .medium))
            .foregroundStyle(Color.forest.opacity(0.78))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    @ViewBuilder
    private func decks(_ width: CGFloat) -> some View {
        let all = store.decks
        let matches = all.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        if all.count > 6 || !search.isEmpty {
            TextField("搜索卡组", text: $search).textFieldStyle(.roundedBorder)
        }
        if matches.isEmpty {
            VStack(spacing: 4) {
                BlankSlate(title: search.isEmpty ? L("拍一页单词表，或从内置库开始") : L("没有匹配的卡组"))
                if search.isEmpty {
                    Button("浏览内置卡组") { library = true }.buttonStyle(.bordered).controlSize(.large)
                }
            }
        } else {
            let columns = size.isAccessibilitySize || width < 272 ? 1 : (width >= 540 && matches.count > 4 ? 3 : 2)
            let gap = width * 0.039
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns),
                      spacing: gap * 1.08) {
                ForEach(matches) { deck in
                    NavigationLink {
                        DeckView(id: deck.id)
                    } label: {
                        DeckTile(deck: deck, now: store.clock,
                                 details: (store.isDemo ? demoDetails : showDetails) || size.isAccessibilitySize)
                    }
                    .buttonStyle(SpringPress())
                }
            }
        }
    }

    private func cameraButton(_ width: CGFloat) -> some View {
        Button(action: scan) {
            Text("拍照生成卡片")
                .font(.title3.bold()).multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .frame(width: width).frame(minHeight: max(50, min(66, width * 0.139)))
                .background(Color.banner(store.theme), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(SpringPress())
        .padding(.top, 16).padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(stops: [.init(color: .paper.opacity(0), location: 0),
                                   .init(color: .paper, location: 0.25),
                                   .init(color: .paper, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func scan() {
        if store.canScan { store.sheet = .scan } else { store.showPaywall() }
    }
}

private struct TodayCard: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dynamicTypeSize) private var size
    @State private var printing = false
    let openLibrary: () -> Void

    var body: some View {
        let due = store.due
        VStack(spacing: 14) {
            Color.clear.aspectRatio(1372.0 / 940, contentMode: .fit)
                .overlay {
                    GeometryReader { proxy in
                        let w = proxy.size.width
                        let h = proxy.size.height
                        let rim = w * 0.025
                        let radius = w * 0.065
                        ZStack {
                            RoundedRectangle(cornerRadius: radius).fill(.white)
                                .shadow(color: .cardInk.opacity(0.24), radius: w * 0.034, y: w * 0.028)
                            ArtImage(.deskHero)
                                .frame(width: w - 2 * rim, height: h - 2 * rim)
                                .clipShape(RoundedRectangle(cornerRadius: radius - rim))
                            if size.isAccessibilitySize {
                                reviewCount(due.count, width: w).position(x: w / 2, y: h * 0.79)
                            } else {
                                reviewCount(due.count, width: w).position(x: w * 0.18, y: h * 0.79)
                                startButton(due, diameter: w * 0.222)
                                    .position(x: w * 0.842, y: h * 0.621)
                                shortcuts(width: w)
                                    .position(x: w * 0.752, y: max(h * 0.873, h * 0.621 + w * 0.111 + 22))
                            }
                        }
                        .frame(width: w, height: h)
                    }
                }
            if size.isAccessibilitySize {
                startButton(due, diameter: nil)
                shortcuts(width: nil)
            }
        }
        .confirmationDialog("选择要打印的卡组", isPresented: $printing, titleVisibility: .visible) {
            ForEach(PaperDeckOption.list(in: store.book, nonemptyOnly: true)) { option in
                Button(option.title) { store.sheet = .paper(option.deck) }
            }
        }
    }

    private func reviewCount(_ count: Int, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text(String(count)).font(.system(size: width * 0.14, weight: .heavy))
                .monospacedDigit().contentTransition(.numericText())
                .lineLimit(1).minimumScaleFactor(0.4)
            Text("今日复习").font(.system(size: width * 0.04, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: width * 0.273)
        .foregroundStyle(Color.brand)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("今日复习")).accessibilityValue(Text(String(count)))
    }

    private func startButton(_ due: [Card], diameter: CGFloat?) -> some View {
        let title = due.isEmpty ? L("浏览内置卡组") : L("开始复习")
        return Button { review(due) } label: {
            if let diameter {
                Text(due.isEmpty ? L("浏览\n卡组") : L("开始\n复习"))
                    .multilineTextAlignment(.center)
                    .font(.system(size: diameter * 0.22, weight: .bold))
                    .foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.6)
                    .padding(diameter * 0.12)
                    .frame(width: diameter, height: diameter)
                    .background(Color.rose, in: Circle())
                    .overlay(Circle().strokeBorder(Color.brand, lineWidth: diameter * 0.065))
                    .contentShape(Circle())
                    .shadow(color: .cardInk.opacity(0.32), radius: diameter * 0.085, y: diameter * 0.063)
            } else {
                Text(title).font(.headline).foregroundStyle(.white).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(14)
                    .background(Color.rose, in: RoundedRectangle(cornerRadius: 24))
            }
        }
        .buttonStyle(SpringPress())
        .accessibilityLabel(Text(title))
        .accessibilityIdentifier("homeReady")
    }

    private func review(_ due: [Card]) {
        if due.isEmpty { openLibrary() }
        else { store.sheet = .spacedStudy(due, L("今日复习")) }
    }

    private func shortcuts(width: CGFloat?) -> some View {
        let layout = width.map { AnyLayout(HStackLayout(spacing: $0 * 0.017)) }
            ?? AnyLayout(VStackLayout(spacing: 8))
        return layout {
            Button {
                let decks = PaperDeckOption.list(in: store.book, nonemptyOnly: true)
                if decks.count > 1 { printing = true }
                else if let option = decks.first { store.sheet = .paper(option.deck) }
                else { openLibrary() }
            } label: { pill("双面打印", width: width) }
            NavigationLink { WidgetGuide() } label: { pill("锁屏复习", width: width) }
        }
        .buttonStyle(SpringPress())
    }

    @ViewBuilder private func pill(_ title: LocalizedStringKey, width: CGFloat?) -> some View {
        if let width {
            Text(title)
                .font(.system(size: max(11, width * 0.035), weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 4)
                .frame(width: width * 0.19, height: max(24, width * 0.068))
                .foregroundStyle(.white).background(Color.rose, in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
        } else {
            Text(title).font(.headline).foregroundStyle(Color.coral)
                .frame(maxWidth: .infinity, minHeight: 44).tile(padding: 8)
        }
    }
}

private struct DeckTile: View {
    let deck: Deck
    let now: Date
    let details: Bool

    var body: some View {
        let due = deck.due(at: now).count
        let progress = deck.progress
        VStack(spacing: 5) {
            Color.clear.aspectRatio(660.0 / 430, contentMode: .fit)
                .overlay {
                    GeometryReader { proxy in
                        let w = proxy.size.width
                        let h = proxy.size.height
                        ArtImage(.deckTwine)
                            .frame(width: w / 0.89, height: h)
                            .offset(x: w - w / 0.89)
                            .shadow(color: .cardInk.opacity(0.29), radius: w * 0.022, y: w * 0.035)
                        Text(verbatim: deck.name)
                            .font(.system(size: w * 0.106, weight: .bold))
                            .foregroundStyle(Color.cardInk).multilineTextAlignment(.center)
                            .lineLimit(2).minimumScaleFactor(0.69)
                            .frame(width: w * 0.70, height: h * 0.43, alignment: .bottom)
                            .clipped().position(x: w * 0.52, y: h * 0.36)
                        deckRing(progress, diameter: w * 0.156)
                            .position(x: w * 0.835, y: h * 0.715)
                    }
                }
            if details {
                HStack(spacing: 6) {
                    Text(verbatim: deck.emoji)
                    Text("待复习 \(due) 张").font(.subheadline.bold()).foregroundStyle(Color.deck(deck.color))
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: deck.name))
        .accessibilityValue(Text("待复习 \(due) 张") + Text(verbatim: " · ") + Text("卡组进度") + Text(progress, format: .percent))
    }

    private func deckRing(_ progress: Double, diameter: CGFloat) -> some View {
        let line = diameter * 0.15
        return ZStack {
            Circle().strokeBorder(Color.petal, lineWidth: line)
            Circle().inset(by: line / 2).trim(from: 0, to: progress)
                .stroke(Color.brand, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: diameter, height: diameter)
    }
}
