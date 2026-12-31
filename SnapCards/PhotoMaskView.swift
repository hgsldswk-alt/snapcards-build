import SwiftUI

private struct MaskPhotoSource: Hashable {
    let card: UUID
    let photo: UUID?
    let temporary: Data?
}

struct PhotoMaskView: View {
    @EnvironmentObject private var store: StudyStore
    let deckID: UUID
    let cardID: UUID

    var body: some View {
        Group {
            if let deck = store.book.decks.first(where: { $0.id == deckID && $0.deletedAt == nil }),
               let card = deck.cards.first(where: { $0.id == cardID && $0.deletedAt == nil }),
               card.photoID != nil || card.payload != nil {
                MaskPage(card: card, persistent: !store.isDemo && card.photoID != nil && card.payload == nil)
                    .id(MaskPhotoSource(card: card.id, photo: card.photoID, temporary: card.payload))
            } else { BlankSlate(title: L("照片已更换或移除，请返回卡组。")) }
        }
        .navigationTitle("遮挡复习").navigationBarTitleDisplayMode(.inline)
        .background { PaperBackdrop() }
    }
}

private struct MaskPage: View {
    let card: Card
    let persistent: Bool
    #if DEBUG
    @EnvironmentObject private var store: StudyStore
    #endif
    @Environment(\.scenePhase) private var phase
    @State private var image: CGImage?
    @State private var session = MaskSession()
    @State private var drawing = true
    @State private var practiceID: UUID?
    @State private var loadError: String?
    @State private var saveError = false
    @State private var confirmClear = false
    @GestureState private var draft: CGRect?

    var body: some View {
        Group {
            if let loadError { BlankSlate(title: loadError) }
            else if let image, let id = practiceID {
                MaskPracticeView(image: image, regions: session.regions, session: id, presented: $practiceID)
                    .id(id)
            }
            else if let image {
                VStack(spacing: 10) {
                    Picker("遮挡模式", selection: $drawing) {
                        Text("框选").tag(true)
                        Text("点开核对").tag(false)
                    }
                    .pickerStyle(.segmented).accessibilityIdentifier("maskMode")
                    Text(drawing ? L("拖动框选多处，再切到「点开核对」。") : L("点一处看答案，再点一次遮住。"))
                        .font(.subheadline).foregroundStyle(Color.forest).fixedSize(horizontal: false, vertical: true)
                    GeometryReader { proxy in
                        let pixels = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
                        let fitted = PhotoMask.fitted(pixels, in: proxy.size)
                        board(image, size: fitted)
                            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    }
                    .privacySensitive()
                    .opacity(phase == .active ? 1 : 0)
                    .accessibilityHidden(phase != .active)
                    .allowsHitTesting(phase == .active)
                    controls
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
            } else { ProgressView() }
        }
        .task { await load() }
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { session.conceal() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if practiceID == nil && !session.regions.isEmpty {
                    Button {
                        guard phase == .active, practiceID == nil, draft == nil, !session.regions.isEmpty else { return }
                        practiceID = UUID()
                    } label: { Label("逐个练", systemImage: "play.circle.fill").labelStyle(.titleOnly) }
                    .font(.headline).foregroundStyle(Color.forest)
                    .accessibilityIdentifier("maskPractice")
                }
            }
        }
        .confirmationDialog("移除这张照片上的所有遮挡框？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("移除所有框", role: .destructive) { apply(.clear) }
            Button("取消", role: .cancel) {}
        }
        .alert("遮挡框未保存，请检查存储空间或重新打开。", isPresented: $saveError) { Button("好") {} }
    }

    private func board(_ photo: CGImage, size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Image(decorative: photo, scale: 1).resizable().frame(width: size.width, height: size.height)
                .accessibilityHidden(true)
            ForEach(Array(session.regions.enumerated()), id: \.element.id) { index, box in
                let frame = box.frame(in: size)
                let revealed = session.open.contains(box.id)
                Button { apply(.toggle(box.id)) } label: {
                    Rectangle().fill(revealed ? Color.clear : Color.rose)
                        .overlay { Rectangle().strokeBorder(Color.brand, lineWidth: revealed ? 2 : 1) }
                        .frame(width: frame.width, height: frame.height).contentShape(Rectangle())
                }
                .buttonStyle(.plain).offset(x: frame.minX, y: frame.minY)
                .accessibilityLabel(Text("遮挡区 \(index + 1)"))
                .accessibilityValue(Text(revealed ? L("已揭开") : L("已遮住")))
                .accessibilityIdentifier("maskRegion\(index)")
                .allowsHitTesting(!drawing).accessibilityHidden(drawing)
            }
            if drawing {
                Color.clear.frame(width: size.width, height: size.height).contentShape(Rectangle())
                    .gesture(selection(in: size)).accessibilityHidden(true)
                if let draft {
                    Rectangle().fill(Color.rose.opacity(0.55)).overlay { Rectangle().strokeBorder(Color.brand, lineWidth: 2) }
                        .frame(width: draft.width, height: draft.height).offset(x: draft.minX, y: draft.minY)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading).clipped()
    }

    private func selection(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .local)
            .updating($draft) { value, state, _ in
                state = PhotoMask(from: value.startLocation, to: value.location, in: size)?.frame(in: size)
            }
            .onEnded { value in
                guard let box = PhotoMask(from: value.startLocation, to: value.location, in: size) else { return }
                apply(.add(box))
            }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { apply(.undo) } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text("撤销")).accessibilityIdentifier("maskUndo").disabled(!session.canUndo)
            Button { apply(.hideAll); drawing = false } label: {
                Text("全部遮住").bold().frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(Color.brand).foregroundStyle(.white)
            .disabled(session.open.isEmpty && !drawing || session.regions.isEmpty).accessibilityIdentifier("maskReset")
            Menu {
                Text(persistent ? L("遮挡框只留在本机，同一张照片可共用。分享原图时不会遮挡，可选「仅分享文字」。") : L("临时照片的遮挡框仅本次有效。分享原图时不会遮挡。"))
                ForEach(Array(session.regions.enumerated()), id: \.element.id) { index, box in
                    Menu {
                        Button(session.open.contains(box.id) ? L("遮住") : L("揭开")) {
                            drawing = false
                            apply(.toggle(box.id))
                        }
                        Button("移除此框", role: .destructive) { apply(.remove(box.id)) }
                    } label: { Text("遮挡区 \(index + 1)") }
                }
                Button("移除所有框", role: .destructive) { confirmClear = true }.disabled(session.regions.isEmpty)
            } label: {
                Label { Text(verbatim: String(session.regions.count)) } icon: { Image(systemName: "square.stack.3d.up") }
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(Text("管理遮挡框")).accessibilityValue(Text(verbatim: String(session.regions.count)))
            .accessibilityIdentifier("maskManage")
        }
        .tint(Color.forest)
    }

    private func load() async {
        guard image == nil else { return }
        let source = card
        let decoded = await Task.detached(priority: .userInitiated) {
            source.image.flatMap { CardPhoto.read($0, maxSize: 3200) }
        }.value
        guard !Task.isCancelled else { return }
        guard let decoded else { loadError = L("照片已更换或移除，请返回卡组。"); return }
        do {
            if persistent, let id = source.photoID { session = MaskSession(try PhotoMaskVault().read(id)) }
            #if DEBUG
            if store.demo == .home, !persistent, ProcessInfo.processInfo.arguments.contains("-mask-fixture") {
                let page = CGSize(width: 100, height: 100)
                let samples = [CGRect(x: 14, y: 63, width: 58, height: 19),
                               CGRect(x: 43, y: 22, width: 42, height: 22),
                               CGRect(x: 17, y: 23, width: 36, height: 21)]
                session = MaskSession(samples.compactMap { rect in
                    PhotoMask(from: rect.origin, to: CGPoint(x: rect.maxX, y: rect.maxY), in: page)
                })
            }
            #endif
            drawing = session.regions.isEmpty
            image = decoded
        } catch { loadError = L("无法读取遮挡框，原有标记已保留。") }
    }

    private func apply(_ action: MaskSession.Action) {
        guard phase == .active, practiceID == nil else { return }
        do {
            try session.perform(action) { updated, old in
                if persistent, let id = card.photoID { try PhotoMaskVault().save(updated, replacing: old, for: id) }
            }
            if session.regions.isEmpty { drawing = true }
        } catch { saveError = true }
    }
}
