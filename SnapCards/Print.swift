import SwiftUI
import UIKit
import PDFKit
import UniformTypeIdentifiers
import CoreTransferable

enum PaperCards {
    static let page = CGRect(x: 0, y: 0, width: 210 * 72 / 25.4, height: 297 * 72 / 25.4)
    static let grid = page.insetBy(dx: 26, dy: 32)
    static let capacity = 8
    private static let cell = CGSize(width: grid.width / 2, height: grid.height / 4)
    private static let ink = UIColor(red: 0.21, green: 0.15, blue: 0.11, alpha: 1)
    private static let forest = UIColor(red: 0.14, green: 0.31, blue: 0.24, alpha: 1)
    private static let rose = UIColor(red: 0.64, green: 0.21, blue: 0.31, alpha: 1)

    static func slot(_ index: Int, back: Bool) -> CGRect {
        let row = index / 2
        let column = back ? 1 - index % 2 : index % 2
        return CGRect(x: grid.minX + CGFloat(column) * cell.width,
                      y: grid.minY + CGFloat(row) * cell.height,
                      width: cell.width, height: cell.height)
    }

    struct Piece {
        let number: Int
        let part: Int
        let total: Int
        let front: String
        let back: String
        let image: Data?
    }

    private static func textBox(in box: CGRect, photo: Bool) -> CGRect {
        let top: CGFloat = photo ? 117 : 29
        return CGRect(x: box.minX + 15, y: box.minY + top,
                      width: box.width - 30, height: box.height - top - 15)
    }

    private static func bodyText(_ text: String, size: CGFloat) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: .semibold),
            .paragraphStyle: style, .foregroundColor: ink
        ])
    }

    private static func measure(_ text: NSAttributedString, in rect: CGRect) -> CGFloat {
        let size = CGSize(width: rect.width, height: .greatestFiniteMagnitude)
        return ceil(text.boundingRect(with: size, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                      context: nil).height)
    }

    private static func pages(_ text: String, photo: Bool) -> [String] {
        let box = textBox(in: slot(0, back: false), photo: photo)
        var remaining = text[...]
        var chunks: [String] = []
        while !remaining.isEmpty {
            let sample = remaining.prefix(2400)
            var count = sample.count
            if measure(bodyText(String(sample), size: 8), in: box) > box.height {
                var low = 1
                while low < count {
                    let mid = (low + count + 1) / 2
                    let slice = bodyText(String(sample.prefix(mid)), size: 8)
                    if measure(slice, in: box) <= box.height {
                        low = mid
                    } else {
                        count = mid - 1
                    }
                }
            }
            chunks.append(String(remaining.prefix(count)))
            remaining = remaining.dropFirst(count)
        }
        return chunks.isEmpty ? [""] : chunks
    }

    static func pieces(for card: Card, number: Int, includePhotos: Bool = false,
                       readPhoto: (Card) -> Data? = { $0.image }) -> [Piece] {
        let attached = card.photoID != nil || card.payload != nil
        let image = includePhotos && attached && !Task.isCancelled ? readPhoto(card) : nil
        let fronts = pages(card.front, photo: image != nil)
        let backs = pages(card.back, photo: false)
        let count = max(fronts.count, backs.count)
        return (0..<count).map { part in
            Piece(number: number, part: part + 1, total: count,
                  front: fronts.count == 1 ? fronts[0] : (part < fronts.count ? fronts[part] : ""),
                  back: backs.count == 1 ? backs[0] : (part < backs.count ? backs[part] : ""), image: image)
        }
    }

    enum Output: Sendable {
        case pdf(Data)
        case unreadablePhoto(Int)
        case cancelled
    }

    static func pdf(cards: [Card], includePhotos: Bool = false) -> Data {
        guard case let .pdf(data) = render(cards: cards, includePhotos: includePhotos) else { return Data() }
        return data
    }

    static func render(cards: [Card], includePhotos: Bool,
                       readPhoto: (Card) -> Data? = { $0.image }) -> Output {
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        var missing: Int?
        let data = renderer.pdfData { context in
            var batch: [(Piece, CGImage?)] = []
            var sheet = 0
            func flush() {
                guard !batch.isEmpty else { return }
                sheet += 1
                for back in [false, true] {
                    context.beginPage()
                    for (index, entry) in batch.enumerated() {
                        autoreleasepool {
                            draw(entry.0, bitmap: entry.1, in: slot(index, back: back), back: back,
                                 context: context.cgContext)
                        }
                    }
                    guides(sheet: sheet, back: back, context: context.cgContext)
                }
                batch.removeAll(keepingCapacity: true)
            }
            var number = 0
            for card in cards where card.deletedAt == nil {
                guard !Task.isCancelled else { return }
                number += 1
                let parts = pieces(for: card, number: number, includePhotos: includePhotos, readPhoto: readPhoto)
                guard !Task.isCancelled else { return }
                var bitmap: CGImage?
                if includePhotos && (card.photoID != nil || card.payload != nil) {
                    guard let bytes = parts.first?.image, let decoded = CardPhoto.read(bytes, maxSize: 1280) else {
                        missing = number
                        return
                    }
                    bitmap = decoded
                }
                for piece in parts {
                    guard !Task.isCancelled else { return }
                    batch.append((piece, bitmap))
                    if batch.count == capacity { flush() }
                }
            }
            flush()
        }
        if Task.isCancelled { return .cancelled }
        if let missing { return .unreadablePhoto(missing) }
        return .pdf(data)
    }

    private static func guides(sheet: Int, back: Bool, context: CGContext) {
        context.saveGState()
        context.setLineWidth(0.55)
        context.setStrokeColor(UIColor(white: 0.47, alpha: 1).cgColor)
        context.setLineDash(phase: 0, lengths: [3, 3])
        for j in 0...2 {
            let x = grid.minX + CGFloat(j) * cell.width
            context.move(to: CGPoint(x: x, y: grid.minY - 5))
            context.addLine(to: CGPoint(x: x, y: grid.maxY + 5))
        }
        for i in 0...4 {
            let y = grid.minY + CGFloat(i) * cell.height
            context.move(to: CGPoint(x: grid.minX - 5, y: y))
            context.addLine(to: CGPoint(x: grid.maxX + 5, y: y))
        }
        context.strokePath()
        context.restoreGState()
        let side = back ? L("背面") : L("正面")
        let label = "\(L("拍照记忆卡"))   ·   \(sheet)   /   \(side)"
        let text = bodyText(label, size: 8)
        text.draw(in: CGRect(x: grid.minX, y: grid.maxY + 8, width: grid.width, height: 14))
    }

    private static func draw(_ piece: Piece, bitmap: CGImage?, in box: CGRect, back: Bool, context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: box.insetBy(dx: 1, dy: 1))
        let color = back ? rose : forest
        let side = back ? L("背面") : L("正面")
        let suffix = piece.total > 1 ? "   ·   \(piece.part)/\(piece.total)" : ""
        let caption = "\(side)   \(piece.number)\(suffix)"
        color.setFill()
        UIBezierPath(roundedRect: CGRect(x: box.minX + 12, y: box.minY + 13, width: 13, height: 4),
                     cornerRadius: 2).fill()
        (caption as NSString).draw(at: CGPoint(x: box.minX + 30, y: box.minY + 9),
                                   withAttributes: [.font: UIFont.boldSystemFont(ofSize: 9),
                                                    .foregroundColor: color])
        let photo = !back && bitmap != nil
        if !back, let bitmap {
            let image = UIImage(cgImage: bitmap)
            let scale = min((box.width - 30) / image.size.width, 82 / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: box.midX - size.width / 2, y: box.minY + 69 - size.height / 2,
                                  width: size.width, height: size.height))
        }
        let rect = textBox(in: box, photo: photo)
        let value = back ? piece.back : piece.front
        for size in stride(from: 26, through: 8, by: -1) {
            let text = bodyText(value, size: CGFloat(size))
            let height = measure(text, in: rect)
            if height <= rect.height || size == 8 {
                var area = rect
                area.origin.y += max(0, (rect.height - height) / 2)
                text.draw(with: area, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                break
            }
        }
    }
}

struct PaperDeckOption: Identifiable {
    let deck: Deck
    let title: String
    var id: UUID { deck.id }

    static func list(in book: Book, nonemptyOnly: Bool = false) -> [Self] {
        let decks = book.decks.filter { $0.deletedAt == nil }
        return decks.enumerated().compactMap { index, deck in
            if nonemptyOnly && !deck.cards.contains(where: { $0.deletedAt == nil }) { return nil }
            return Self(deck: deck, title: "\(index + 1). \(deck.emoji) \(deck.name)")
        }
    }
}

enum PaperRange: CaseIterable, Hashable {
    case all, due, retry

    var title: String {
        switch self {
        case .all: return L("整组")
        case .due: return L("已到期（含新卡）")
        case .retry: return L("口语再练")
        }
    }

    func cards(in deck: Deck, at now: Date) -> [Card] {
        guard deck.deletedAt == nil else { return [] }
        switch self {
        case .all: return deck.visibleCards
        case .due: return deck.due(at: now)
        case .retry: return deck.speakingCards(retryOnly: true)
        }
    }
}

struct PaperBatch: Equatable {
    let deckID: UUID
    let name: String
    let range: PaperRange
    let cards: [Card]

    var hasPhotos: Bool { cards.contains { $0.photoID != nil || $0.payload != nil } }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.deckID == rhs.deckID && lhs.name == rhs.name && lhs.range == rhs.range &&
            lhs.cards.count == rhs.cards.count && lhs.cards.elementsEqual(rhs.cards) { a, b in
                a.id == b.id && a.front == b.front && a.back == b.back &&
                    a.photoID == b.photoID && a.payload == b.payload
            }
    }
}

struct PaperChoice: Equatable {
    let batch: PaperBatch
    let hasCandidates: Bool
    let includePhotos: Bool
}

struct PaperRenderRequest: Equatable {
    let choice: PaperChoice?
    let attempt: UUID

    func isCurrent(_ active: PaperChoice?, attempt activeAttempt: UUID) -> Bool {
        attempt == activeAttempt && choice == active
    }

    func canRetry(_ failed: PaperResult, visibleID: UUID?, printing: Bool) -> Bool {
        !printing && failed.id == visibleID && failed.missingPhoto != nil &&
            failed.choice.includePhotos && failed.choice == choice
    }
}

struct PaperSelection {
    let deckID: UUID
    let range: PaperRange
    var pickedIDs: Set<UUID>? {
        didSet { if pickedIDs != oldValue { photoApproval = nil } }
    }
    var photoApproval: PaperBatch?

    init(deckID: UUID, range: PaperRange = .all) {
        self.deckID = deckID
        self.range = range
    }

    mutating func select(deckID: UUID, range: PaperRange) {
        guard deckID != self.deckID || range != self.range else { return }
        self = PaperSelection(deckID: deckID, range: range)
    }

    mutating func reconcile(with batch: PaperBatch?) {
        if let batch, batch.deckID != deckID || batch.range != range { return }
        if let approved = photoApproval, approved != batch { photoApproval = nil }
        guard let ids = pickedIDs else { return }
        let remaining = ids.intersection(batch?.cards.map(\.id) ?? [])
        if remaining != ids { pickedIDs = remaining }
    }

    func choice(in book: Book, at now: Date) -> PaperChoice? {
        guard let deck = book.decks.first(where: { $0.id == deckID && $0.deletedAt == nil }) else { return nil }
        let candidates = range.cards(in: deck, at: now)
        let cards = candidates.filter { pickedIDs?.contains($0.id) ?? true }
        let batch = PaperBatch(deckID: deckID, name: deck.name, range: range, cards: cards)
        return PaperChoice(batch: batch, hasCandidates: !candidates.isEmpty,
                           includePhotos: batch.hasPhotos && photoApproval == batch)
    }
}

private struct CardPDF: Transferable {
    let load: @MainActor @Sendable () -> Data?

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { (file: CardPDF) in
            guard let data = await file.load() else { throw CancellationError() }
            return data
        }
        .suggestedFileName("SnapCards.pdf")
    }
}

struct PaperDocument {
    let document: PDFDocument
    var sheets: Int { document.pageCount / 2 }

    init?(data: Data) {
        guard let pdf = PDFDocument(data: data), pdf.pageCount >= 2, pdf.pageCount.isMultiple(of: 2) else {
            return nil
        }
        document = pdf
    }
}

struct PaperResult: Identifiable {
    let id = UUID()
    let choice: PaperChoice
    private let data: Data
    let preview: PaperDocument?
    let missingPhoto: Int?

    init(choice: PaperChoice, data: Data) {
        self.init(choice: choice, output: .pdf(data))
    }

    init(choice: PaperChoice, output: PaperCards.Output) {
        self.choice = choice
        switch output {
        case .pdf(let bytes):
            data = bytes
            preview = PaperDocument(data: bytes)
            missingPhoto = nil
        case .unreadablePhoto(let number):
            data = Data()
            preview = nil
            missingPhoto = number
        case .cancelled:
            data = Data()
            preview = nil
            missingPhoto = nil
        }
    }

    func exportData(for previewID: UUID, current: PaperChoice?) -> Data? {
        guard id == previewID, preview != nil, choice == current else { return nil }
        return data
    }
}

private struct PaperPreview: UIViewRepresentable {
    let document: PDFDocument
    let page: Int

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.backgroundColor = .clear
        view.displayMode = .singlePage
        view.displayDirection = .horizontal
        view.displaysPageBreaks = false
        view.document = document
        view.autoScales = true
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
        if let target = document.page(at: page), view.currentPage !== target {
            view.go(to: target)
            view.autoScales = true
        }
    }
}

@MainActor
private final class PrintHost: NSObject, ObservableObject, UIPrintInteractionControllerDelegate {
    weak var anchor: UIView?

    func printInteractionController(_ printInteractionController: UIPrintInteractionController,
                                    choosePaper paperList: [UIPrintPaper]) -> UIPrintPaper {
        UIPrintPaper.bestPaper(forPageSize: PaperCards.page.size, withPapersFrom: paperList)
    }
}

private struct PrintAnchor: UIViewRepresentable {
    let host: PrintHost

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        host.anchor = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

@MainActor
struct PrintView: View {
    let deck: Deck

    var body: some View {
        PaperSetup(deckID: deck.id).id(deck.id)
    }
}

@MainActor
private struct PaperSetup: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    @StateObject private var host = PrintHost()
    @State private var selection: PaperSelection
    @State private var choosingCards = false
    @State private var result: PaperResult?
    @State private var attempt = UUID()
    @State private var sheet = 0
    @State private var back = false
    @State private var printing = false
    @State private var failed = false

    init(deckID: UUID) {
        _selection = State(initialValue: PaperSelection(deckID: deckID))
    }

    private var choice: PaperChoice? {
        selection.choice(in: store.book, at: store.clock)
    }

    var body: some View {
        let requested = choice
        let job = PaperRenderRequest(choice: requested, attempt: attempt)
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        instructions()
                        if let requested {
                            options(requested, width: proxy.size.width)
                            output(requested, size: proxy.size)
                        } else {
                            BlankSlate(title: L("卡组已移到回收站"))
                        }
                    }
                    .frame(maxWidth: 620).padding(.horizontal, 20).padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .background { PaperBackdrop() }
            .foregroundStyle(Color.ink)
            .navigationTitle(L("打印纸卡"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭")) { dismiss() }.disabled(printing)
                }
            }
            .sheet(isPresented: $choosingCards) {
                PaperCardPicker(selection: $selection, picked: Set(choice?.batch.cards.map(\.id) ?? []))
            }
            .alert(L("打印失败，请检查打印机连接"), isPresented: $failed) {
                Button(L("好"), role: .cancel) {}
            }
            .onChange(of: requested?.batch) { _, batch in
                selection.reconcile(with: batch)
            }
            .task(id: job) { await render(job) }
        }
        .interactiveDismissDisabled(printing)
    }

    private func render(_ request: PaperRenderRequest) async {
        let requested = request.choice
        guard !Task.isCancelled, request.isCurrent(choice, attempt: attempt) else { return }
        if let result, result.choice == requested { return }
        result = nil
        sheet = 0
        back = false
        guard let requested, !requested.batch.cards.isEmpty else { return }

        let job = Task.detached(priority: .userInitiated) {
            PaperCards.render(cards: requested.batch.cards, includePhotos: requested.includePhotos)
        }
        let output = await withTaskCancellationHandler {
            await job.value
        } onCancel: {
            job.cancel()
        }
        guard !Task.isCancelled, request.isCurrent(choice, attempt: attempt) else { return }
        result = PaperResult(choice: requested, output: output)
    }

    private func instructions() -> some View {
        let decks = PaperDeckOption.list(in: store.book)
        let selected = decks.first { $0.id == selection.deckID }
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Menu {
                    ForEach(decks) { deck in
                        Button {
                            selection.select(deckID: deck.id, range: selection.range)
                        } label: {
                            if deck.id == selection.deckID {
                                Label(deck.title, systemImage: "checkmark")
                            } else {
                                Text(verbatim: deck.title)
                            }
                        }
                    }
                } label: {
                    HStack {
                        Text(verbatim: selected?.title ?? L("选择要打印的卡组"))
                            .font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
                        if decks.count > 1 || selected == nil {
                            Image(systemName: "chevron.up.chevron.down").font(.caption)
                        }
                    }
                    .frame(minHeight: 44)
                }
                .tint(Color.forest)
                .accessibilityHint(L("选择要打印的卡组"))
                .accessibilityIdentifier("paperDeck")
                .disabled(printing || decks.isEmpty || (decks.count == 1 && selected != nil))
                Text(L("A4 双面打印，沿长边翻页，按虚线裁开"))
                    .font(.footnote).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !dynamicType.isAccessibilitySize {
                ArtImage(.printKit).scaledToFit().frame(width: 80, height: 58)
                    .accessibilityHidden(true)
            }
        }
        .tile(padding: 12)
    }

    private func options(_ request: PaperChoice, width: CGFloat) -> some View {
        let batch = request.batch
        let layout = dynamicType >= .xLarge || width < 380
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 8) {
            layout {
                Menu {
                    Picker(L("打印范围"), selection: Binding(
                        get: { selection.range },
                        set: { selection.select(deckID: selection.deckID, range: $0) }
                    )) {
                        ForEach(PaperRange.allCases, id: \.self) { range in
                            Text(range.title).tag(range)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(batch.range.title).fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityLabel(L("打印范围"))
                .accessibilityValue(batch.range.title)
                .accessibilityIdentifier("paperRange")
                if request.hasCandidates {
                    Button { choosingCards = true } label: {
                        Label("选择卡片", systemImage: "checklist").frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("paperChooseCards")
                }
            }
            .font(.subheadline.bold()).tint(Color.forest)
            if batch.range == .retry {
                Text("只包含你在口语练习中标为“需重练”的卡片。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if batch.hasPhotos {
                Toggle(isOn: Binding(
                    get: { request.includePhotos },
                    set: { selection.photoApproval = $0 ? batch : nil }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("PDF 和打印包含原图").font(.subheadline.bold())
                        Text("默认只排正反面文字。打开后，复习时遮住的内容也会显示。")
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Color.brand)
                .accessibilityIdentifier("paperIncludePhotos")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(printing)
    }

    @ViewBuilder private func output(_ request: PaperChoice, size: CGSize) -> some View {
        let count = request.batch.cards.count
        if count == 0 {
            summary(cards: 0, sheets: 0)
            BlankSlate(title: L("没有可打印的卡片"))
            if request.hasCandidates {
                Button("全选") {
                    guard let deck = store.book.decks.first(where: { $0.id == selection.deckID }) else { return }
                    let available = selection.range.cards(in: deck, at: store.clock)
                    selection.pickedIDs = Set(available.map(\.id))
                }
                    .buttonStyle(.bordered).controlSize(.large).disabled(printing)
            }
        } else if let result, result.choice == request {
            if let preview = result.preview {
                summary(cards: count, sheets: preview.sheets)
                pageControls(preview.sheets, width: size.width)
                PaperPreview(document: preview.document, page: 2 * sheet + (back ? 1 : 0))
                    .id(result.id)
                    .aspectRatio(PaperCards.page.width / PaperCards.page.height, contentMode: .fit)
                    .frame(maxHeight: max(310, size.height - 340))
                    .shadow(color: .black.opacity(0.19), radius: 9, y: 5)
                    .accessibilityLabel(L("纸卡预览"))
                actions(result, width: size.width)
            } else if let number = result.missingPhoto {
                ContentUnavailableView {
                    Label(L("无法生成纸卡"), systemImage: "exclamationmark.triangle")
                } description: {
                    Text(String(format: L("无法读取所选第 %lld 张卡片的原图。请更换照片，或关闭原图开关只打印文字。"), Int64(number)))
                } actions: {
                    Button(L("重新读取原图")) {
                        let active = PaperRenderRequest(choice: choice, attempt: attempt)
                        guard active.canRetry(result, visibleID: self.result?.id, printing: printing) else { return }
                        self.result = nil
                        attempt = UUID()
                    }
                    .buttonStyle(.bordered).controlSize(.large).disabled(printing)
                    .accessibilityIdentifier("paperRetryPhoto")
                }
                .accessibilityIdentifier("paperPhotoUnavailable")
            } else {
                ContentUnavailableView(L("无法生成纸卡"), systemImage: "exclamationmark.triangle")
            }
        } else {
            Text("将打印 \(count) 张卡片").font(.headline)
            ProgressView(L("正在排版纸卡"))
        }
    }

    private func summary(cards: Int, sheets: Int) -> some View {
        Text("将打印 \(cards) 张卡片，双面打印用 \(sheets) 张纸")
            .font(.headline.monospacedDigit()).foregroundStyle(Color.forest)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("paperCounts")
    }

    private func actions(_ result: PaperResult, width: CGFloat) -> some View {
        let layout = dynamicType >= .xxLarge || width < 360
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        let previewID = result.id
        let file = CardPDF { exportData(for: previewID) }
        return layout {
            ShareLink(item: file, preview: SharePreview(Text(result.choice.batch.name))) {
                Label(L("分享 PDF"), systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .id(previewID)
            .buttonStyle(.borderedProminent).tint(Color.rose).foregroundStyle(.white)
            Button { printCards(previewID) } label: {
                Label(L("打印"), systemImage: store.canPrint ? "printer.fill" : "lock.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(Color.brand)
            .foregroundStyle(.white)
            .background(PrintAnchor(host: host))
            .disabled(store.isDemo)
            .accessibilityIdentifier("printReady")
        }
        .disabled(printing)
        .controlSize(.large).buttonBorderShape(.capsule)
    }

    private func pageControls(_ count: Int, width: CGFloat) -> some View {
        let layout = dynamicType >= .xxLarge || width < 380 || count >= 100
            ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            let sides = Picker(L("纸卡预览"), selection: $back) {
                Text(L("正面")).tag(false)
                Text(L("背面")).tag(true)
            }
            if dynamicType.isAccessibilitySize {
                sides.pickerStyle(.menu).frame(minHeight: 44)
            } else {
                sides.pickerStyle(.segmented)
            }
            HStack(spacing: 2) {
                Button { sheet -= 1 } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel(L("上一张纸"))
                .disabled(sheet == 0)
                Text(verbatim: "\(sheet + 1)/\(count)")
                    .font(.subheadline.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                Button { sheet += 1 } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .accessibilityLabel(L("下一张纸"))
                .disabled(sheet + 1 >= count)
            }
            .tint(Color.forest)
        }
    }

    private func exportData(for previewID: UUID) -> Data? {
        result?.exportData(for: previewID, current: choice)
    }

    private func printCards(_ previewID: UUID) {
        guard !store.isDemo, !printing, let output = result, let data = exportData(for: previewID) else { return }
        guard store.canPrint else { store.showPaywall(); return }
        guard UIPrintInteractionController.isPrintingAvailable, let anchor = host.anchor else {
            failed = true
            return
        }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = output.choice.batch.name
        info.outputType = .general
        info.orientation = .portrait
        info.duplex = .longEdge
        controller.printInfo = info
        controller.printingItem = data
        controller.delegate = host
        controller.showsPageRange = false
        printing = true
        let finish: (UIPrintInteractionController, Bool, Error?) -> Void = { controller, completed, error in
            guard printing else { return }
            controller.delegate = nil
            controller.printingItem = nil
            printing = false
            if completed && error == nil && !store.premium {
                _ = store.usePrint()
            } else if error != nil {
                failed = true
            }
        }
        let presented: Bool
        if UIDevice.current.userInterfaceIdiom == .pad {
            presented = controller.present(from: anchor.bounds, in: anchor,
                                           animated: true, completionHandler: finish)
        } else {
            presented = controller.present(animated: true, completionHandler: finish)
        }
        if !presented {
            controller.delegate = nil
            controller.printingItem = nil
            printing = false
            failed = true
        }
    }
}

@MainActor
private struct PaperCardPicker: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: PaperSelection
    @State var picked: Set<UUID>

    private var cards: [Card] {
        guard let deck = store.book.decks.first(where: { $0.id == selection.deckID }) else { return [] }
        return selection.range.cards(in: deck, at: store.clock)
    }

    var body: some View {
        let candidates = cards
        let count = candidates.filter { picked.contains($0.id) }.count
        NavigationStack {
            List {
                if candidates.isEmpty {
                    BlankSlate(title: L("没有可打印的卡片")).listRowBackground(Color.clear)
                } else {
                    Section {
                        Text("已选 \(count) / \(candidates.count) 张")
                            .font(.headline.monospacedDigit())
                        Button("全选") { picked = Set(candidates.map(\.id)) }
                            .disabled(count == candidates.count)
                    }
                    .listRowBackground(Color.panel)
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { index, card in
                        Toggle(isOn: Binding(
                            get: { picked.contains(card.id) },
                            set: { included in
                                if included { picked.insert(card.id) }
                                else { picked.remove(card.id) }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: "\(index + 1). \(card.front)").font(.headline)
                                Text(verbatim: card.back).font(.subheadline).foregroundStyle(.secondary)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 44)
                        }
                        .tint(Color.brand)
                    }
                    .listRowBackground(Color.panel)
                }
            }
            .scrollContentBackground(.hidden)
            .background { PaperBackdrop() }
            .navigationTitle(L("选择卡片"))
            .onChange(of: candidates.map(\.id)) { _, ids in
                picked.formIntersection(ids)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        selection.pickedIDs = picked.intersection(cards.map(\.id))
                        dismiss()
                    }
                }
            }
        }
    }
}
