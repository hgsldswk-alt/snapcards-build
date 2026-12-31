import SwiftUI
import UIKit

struct LibraryView: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.horizontalSizeClass) private var width
    @State private var selection: UUID?
    @State private var filter = ""
    private var lessons: [Lesson] {
        Lesson.all.filter { lesson in
            filter.isEmpty || lesson.name.contains(where: { $0.localizedCaseInsensitiveContains(filter) })
        }
    }

    var body: some View {
        let count = Lesson.all.reduce(0) { $0 + $1.cards.count }
        let minimum: CGFloat = size >= .xxLarge ? 260 : (width == .regular ? 182 : 142)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("全部免费学").font(.subheadline.bold()).foregroundStyle(Color.coral)
                        Text("\(Lesson.all.count) 套 · \(count) 张").font(.title.bold())
                            .foregroundStyle(Color.forest).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if !size.isAccessibilitySize {
                        ArtImage(.scanBook).scaledToFit().frame(width: 98, height: 76).accessibilityHidden(true)
                    }
                }.tile()
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.forest).accessibilityHidden(true)
                    TextField("搜索卡组", text: $filter).textFieldStyle(.plain)
                        .accessibilityIdentifier("libraryReady")
                }
                .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 44)
                .paperSurface(radius: 22)
                if lessons.isEmpty { BlankSlate(title: L("没有匹配的卡组")) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 8)], spacing: 16) {
                    ForEach(lessons) { lesson in
                        let existing = store.decks.first(where: { $0.libraryID == lesson.id })
                        Button {
                            if let existing { selection = existing.id }
                            else {
                                store.add(lesson.deck())
                                selection = store.decks.first(where: { $0.libraryID == lesson.id })?.id
                            }
                        } label: {
                            lessonTile(lesson, added: existing != nil)
                        }
                        .buttonStyle(SpringPress())
                        .accessibilityLabel(Text(lesson.name[Lesson.language]))
                        .accessibilityValue(Text("\(lesson.cards.count) 张卡片"))
                        .accessibilityHint(Text(existing == nil ? L("添加并打开") : L("打开卡组")))
                    }
                }
            }.padding(16).frame(maxWidth: 850).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background { PaperBackdrop() }
        .navigationTitle("内置库")
        .navigationDestination(item: $selection) { id in DeckView(id: id) }
        .sensoryFeedback(.success, trigger: store.decks.count)
    }

    @ViewBuilder private func lessonTile(_ lesson: Lesson, added: Bool) -> some View {
        let icon = added ? "checkmark.circle.fill" : "plus.circle.fill"
        if size >= .xxLarge {
            HStack {
                VStack(alignment: .leading, spacing: 7) {
                    Text(lesson.name[Lesson.language]).font(.headline)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text("\(lesson.cards.count) 张卡片").font(.subheadline)
                }
                Spacer()
                Image(systemName: icon).foregroundStyle(added ? Color.forest : Color.coral)
            }
            .foregroundStyle(Color.ink).tile()
        } else {
            Color.clear.aspectRatio(1.74, contentMode: .fit)
                .background {
                    ArtImage(.deckTwine)
                        .shadow(color: .cardInk.opacity(0.26), radius: 4, y: 4)
                }
                .overlay {
                    GeometryReader { proxy in
                        let w = proxy.size.width
                        let h = proxy.size.height
                        Text(lesson.name[Lesson.language]).font(.headline)
                            .multilineTextAlignment(.center)
                            .lineLimit(2).minimumScaleFactor(0.68)
                            .frame(width: w * 0.66, height: h * 0.47).clipped()
                            .position(x: w * 0.59, y: h * 0.365)
                        HStack(spacing: 4) {
                            Text("\(lesson.cards.count) 张卡片").font(.caption.bold())
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Spacer(minLength: 0)
                            Image(systemName: icon).font(.headline)
                                .foregroundStyle(added ? Color.brand : Color.rose)
                        }
                        .frame(width: w * 0.66, height: h * 0.23)
                        .position(x: w * 0.59, y: h * 0.725)
                    }
                    .foregroundStyle(Color.cardInk)
                }
                .contentShape(Rectangle())
        }
    }
}

struct DeckView: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    let id: UUID
    @State private var search = ""
    @State private var confirm = false
    @State private var shared: ShareFile?
    @State private var busy = false
    @State private var renaming = false
    @State private var listening = false
    @State private var maskCard: UUID?
    @State private var shareChoice: Deck?
    @State private var name = ""

    var body: some View {
        Group {
            if let deck = store.decks.first(where: { $0.id == id }) {
                details(deck)
                    .toolbar { ToolbarItem(placement: .primaryAction) { options(deck) } }
            } else { BlankSlate(title: L("卡组已移到回收站")) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .background { PaperBackdrop() }
        .sheet(item: $shared) { FileShareSheet(file: $0) }
        .navigationDestination(isPresented: $listening) { WeakListeningView(deckID: id) }
        .navigationDestination(item: $maskCard) { cardID in PhotoMaskView(deckID: id, cardID: cardID) }
        .confirmationDialog("将卡组移到回收站？", isPresented: $confirm, titleVisibility: .visible) {
            Button("移到回收站", role: .destructive) {
                store.mark(id, deleted: true)
                if !store.decks.contains(where: { $0.id == id }) { dismiss() }
            }
        }
        .alert("重命名", isPresented: $renaming) {
            TextField("卡组名称", text: $name)
            Button("保存") {
                let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    store.commit { book in
                        if let i = book.decks.firstIndex(where: { $0.id == id }) { book.decks[i].name = clean }
                    }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func details(_ deck: Deck) -> some View {
        let due = deck.due(at: store.clock)
        let cards = deck.cards.filter {
            search.isEmpty || $0.front.localizedCaseInsensitiveContains(search) || $0.back.localizedCaseInsensitiveContains(search)
        }
        return List {
            Section {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        Text(deck.emoji).font(.largeTitle).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        Text(deck.name).font(.title2.bold()).foregroundStyle(Color.forest)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Ring(value: deck.progress, color: .deck(deck.color)).fixedSize()
                    }
                    let counts = size.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout())
                    counts {
                        Text("\(deck.cards.count) 张卡片")
                        if !size.isAccessibilitySize { Spacer() }
                        Text("待复习 \(due.count) 张").bold().foregroundStyle(Color.coral)
                    }.font(.subheadline)
                    Button {
                        store.sheet = due.isEmpty ? .study(deck.cards, deck.name) : .spacedStudy(due, deck.name)
                    } label: {
                        Label(due.isEmpty ? L("练习全部") : L("开始复习"), systemImage: "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .tint(Color.brand).foregroundStyle(.white).disabled(deck.cards.isEmpty)
                    SpeakingEntry(deck: deck)
                    if !deck.speakingCards(retryOnly: true).isEmpty {
                        Button { listening = true } label: {
                            Label("弱句听练", systemImage: "headphones").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderless).tint(Color.forest).accessibilityIdentifier("listenOpen")
                    }
                    Button { store.sheet = .paper(deck) } label: {
                        Label("打印纸卡", systemImage: "printer").frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderless).tint(Color.coral).disabled(deck.cards.isEmpty)
                }.padding(.vertical, 6)
            }.listRowBackground(PaperSurface())

            if !deck.cards.isEmpty {
                TextField("搜索正反面", text: $search).listRowBackground(Color.panel)
            }
            if cards.isEmpty { BlankSlate(title: L("没有卡片")).listRowBackground(Color.clear) }
            ForEach(cards) { card in
                Button {
                    store.sheet = .study([card], deck.name)
                } label: {
                    HStack(spacing: 12) {
                        if card.photoID != nil || card.payload != nil {
                            CardThumbnail(card: card)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(card.front).font(.headline)
                            Text(card.back).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if card.schedule.due <= store.clock {
                            Circle().fill(Color.coral).frame(width: 8, height: 8).accessibilityLabel(Text("待复习"))
                        }
                    }.padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if deck.source == .custom {
                        Button { store.sheet = .editor(id, card) } label: { Label("编辑卡片", systemImage: "pencil") }
                    }
                    Button { store.sheet = .study([card], deck.name) } label: {
                        Label("复习一张卡", systemImage: "play")
                    }
                    if deck.source != .builtIn {
                        Button(role: .destructive) { store.mark(id, card: card.id, deleted: true) } label: {
                            Label("移到回收站", systemImage: "trash")
                        }
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if deck.source != .builtIn {
                        Button(role: .destructive) { store.mark(id, card: card.id, deleted: true) } label: {
                            Label("移到回收站", systemImage: "trash")
                        }
                    }
                    if deck.source == .custom {
                        Button { store.sheet = .editor(id, card) } label: { Label("编辑卡片", systemImage: "pencil") }
                            .tint(Color.brand)
                    }
                }
                .listRowBackground(Color.panel)
                if card.photoID != nil || card.payload != nil {
                    Button { maskCard = card.id } label: {
                        Label("遮挡复习", systemImage: "rectangle.dashed")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.borderless).tint(Color.coral)
                    .accessibilityHint(Text("在这张照片上框选要背的内容"))
                    .accessibilityIdentifier("maskOpen")
                    .listRowBackground(Color.panel)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            if deck.source == .custom {
                Button { store.sheet = .editor(id, nil) } label: {
                    Label("添加卡片", systemImage: "plus").font(.headline).frame(maxWidth: 560, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .tint(Color.brand).foregroundStyle(.white)
                .padding(12).frame(maxWidth: .infinity).background(Color.paper)
            }
        }
    }

    private func options(_ deck: Deck) -> some View {
        Menu {
            Button {
                if deck.hasSharePhotos { self.shareChoice = deck }
                else { self.export(.textDeck(deck)) }
            } label: { Label("分享卡组文件", systemImage: "square.and.arrow.up") }
                .disabled(deck.cards.isEmpty || busy)
                .accessibilityIdentifier("shareDeck")
            Button { export(.csv(deck)) } label: { Label("导出 CSV", systemImage: "tablecells") }
                .disabled(deck.cards.isEmpty || busy)
            Button { store.sheet = .spacedStudy(deck.cards.shuffled(), deck.name) } label: {
                Label("打乱练习", systemImage: "shuffle")
            }.disabled(deck.cards.isEmpty)
            if deck.source != .builtIn {
                Button { name = deck.name; renaming = true } label: { Label("重命名", systemImage: "pencil") }
            }
            if deck.source != .custom {
                Button {
                    let cards = deck.cards.map { card -> Card in
                        var copy = Card(front: card.front, back: card.back, image: card.payload)
                        copy.photoID = card.photoID
                        return copy
                    }
                    if store.save(cards: cards, to: nil, name: deck.name + " · " + L("副本"),
                                  emoji: deck.emoji, color: deck.color, scanned: false) {
                        store.message = L("已在首页创建可编辑的副本。")
                    }
                } label: { Label("复制为自建卡组", systemImage: "doc.on.doc") }
                    .disabled(deck.cards.isEmpty)
            }
            Button(role: .destructive) { confirm = true } label: { Label("移到回收站", systemImage: "trash") }
        } label: {
            if busy { ProgressView() } else { Image(systemName: "ellipsis.circle") }
        }.accessibilityLabel(Text("更多操作"))
        .confirmationDialog("分享卡组时包含照片吗？", isPresented: Binding(
            get: { self.shareChoice != nil }, set: { if !$0 { self.shareChoice = nil } }
        ), titleVisibility: .visible, presenting: shareChoice) { snapshot in
            Button("仅分享文字") { self.export(.textDeck(snapshot)) }
                .accessibilityIdentifier("shareTextOnly")
            Button("包含完整原图") { self.export(.deck(snapshot)) }
                .accessibilityIdentifier("shareOriginals")
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("将分享整组卡片的正反面文字。若包含原图，复习时遮住的内容也会显示。")
        }
    }

    private func export(_ item: Transfer.Item) {
        guard !self.busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let url = try await Task.detached { try Transfer.write(item) }.value
                shared = ShareFile(url: url)
            } catch { store.message = L("导出失败，请检查存储空间。") }
        }
    }
}

private struct CardThumbnail: View {
    let card: Card
    @State private var picture: UIImage?

    var body: some View {
        ZStack {
            Color.paper
            if let picture { Image(uiImage: picture).resizable().scaledToFill() }
        }
        .frame(width: 48, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
        .task(id: card.photoID) {
            let card = self.card
            let result = await Task.detached(priority: .utility) {
                card.image.flatMap { CardPhoto.read($0, maxSize: 180) }
            }.value
            if !Task.isCancelled { picture = result.map { UIImage(cgImage: $0) } }
        }
    }
}

struct TrashView: View {
    @EnvironmentObject private var store: StudyStore

    var body: some View {
        let removed = store.book.decks.filter { $0.deletedAt != nil }
        let parents = store.book.decks.filter { $0.deletedAt == nil && $0.cards.contains { $0.deletedAt != nil } }
        List {
            Text("删除后保留 30 天，恢复卡组会一并恢复组内卡片。")
                .font(.subheadline).foregroundStyle(.secondary).listRowBackground(Color.clear)
            if removed.isEmpty && parents.isEmpty { BlankSlate(title: L("回收站是空的")).listRowBackground(Color.clear) }
            ForEach(removed) { deck in
                row(deck.emoji + " " + deck.name, deck.deletedAt) { store.mark(deck.id, deleted: false) }
            }
            ForEach(parents) { deck in
                Section(deck.name) {
                    ForEach(deck.cards.filter { $0.deletedAt != nil }) { card in
                        row(card.front, card.deletedAt) { store.mark(deck.id, card: card.id, deleted: false) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background { PaperBackdrop() }
        .navigationTitle("回收站")
    }

    private func row(_ name: String, _ date: Date?, restore: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(name).font(.headline)
                if let date, let limit = Calendar.current.date(byAdding: .day, value: 30, to: date) {
                    Text(L("保留至") + " " + limit.formatted(date: .abbreviated, time: .omitted)).font(.caption)
                }
            }
            Spacer()
            Button("恢复", action: restore).buttonStyle(.bordered)
        }.listRowBackground(Color.panel)
    }
}
