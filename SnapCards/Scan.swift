@preconcurrency import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import Vision

private enum PageReader {
    static func recognize(_ data: Data, layout: ScanLayout) async throws ->
        (page: CGImage, thumb: CGImage?, blocks: [TextBlock], pairs: [TextPair]) {
        guard let image = CardPhoto.read(data, maxSize: 3200) else { throw CocoaError(.fileReadCorruptFile) }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "ja-JP", "en-US"]
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let blocks = (request.results ?? []).compactMap { line -> TextBlock? in
            guard let text = line.topCandidates(1).first?.string else { return nil }
            return TextBlock(text: text, box: line.boundingBox)
        }
        let pairs = layout.pairs(blocks)
        return (image, pairs.isEmpty ? nil : CardPhoto.read(data, maxSize: 360), blocks, pairs)
    }
}

private final class ScanCamera: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "snapcards.camera")
    private var pending: (id: Int64, receive: @MainActor (Data?) -> Void)?

    func start(_ ready: @escaping @MainActor (Bool) -> Void) {
        queue.async {
            if self.session.inputs.isEmpty {
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                if let camera, let input = try? AVCaptureDeviceInput(device: camera),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                    if self.session.canAddOutput(self.output) {
                        self.session.addOutput(self.output)
                    } else {
                        self.session.removeInput(input)
                    }
                }
                self.session.commitConfiguration()
            }
            if !self.session.inputs.isEmpty, !self.session.isRunning { self.session.startRunning() }
            let started = self.session.isRunning && self.output.connection(with: .video) != nil
            DispatchQueue.main.async { ready(started) }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func shoot(angle: CGFloat, receive: @escaping @MainActor (Data?) -> Void) {
        queue.async {
            guard self.session.isRunning, self.pending == nil, let link = self.output.connection(with: .video),
                  link.isEnabled, link.isActive else {
                DispatchQueue.main.async { receive(nil) }
                return
            }
            if link.isVideoRotationAngleSupported(angle) { link.videoRotationAngle = angle }
            let settings = AVCapturePhotoSettings()
            self.pending = (settings.uniqueID, receive)
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        finish(photo.resolvedSettings.uniqueID, data: error == nil ? photo.fileDataRepresentation() : nil)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if error != nil { finish(resolvedSettings.uniqueID, data: nil) }
    }

    private func finish(_ id: Int64, data: Data?) {
        queue.async {
            guard let pending = self.pending, pending.id == id else { return }
            self.pending = nil
            DispatchQueue.main.async { pending.receive(data) }
        }
    }
}

private struct PageFinder: UIViewRepresentable {
    let session: AVCaptureSession
    @Binding var angle: CGFloat

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var rotated: ((CGFloat) -> Void)?
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let layer = self.layer as? AVCaptureVideoPreviewLayer, let connection = layer.connection else { return }
            let degrees: CGFloat
            switch window?.windowScene?.interfaceOrientation {
            case .landscapeRight: degrees = 0
            case .portraitUpsideDown: degrees = 270
            case .landscapeLeft: degrees = 180
            default: degrees = 90
            }
            if connection.isVideoRotationAngleSupported(degrees) {
                connection.videoRotationAngle = degrees
                rotated?(degrees)
            }
        }
    }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        let layer = view.layer as? AVCaptureVideoPreviewLayer
        layer?.session = session
        layer?.videoGravity = .resizeAspect
        view.rotated = { degrees in
            if degrees != angle {
                DispatchQueue.main.async { angle = degrees }
            }
        }
        return view
    }

    func updateUIView(_ view: Preview, context: Context) { view.setNeedsLayout() }
}

private struct ScanRow: Identifiable {
    let id = UUID()
    var pair: TextPair
}

private extension ScanLayout {
    var label: String {
        switch self {
        case .vocabulary: return L("词表")
        case .japaneseAbove: return L("日文在上")
        case .englishAbove: return L("英文在上")
        }
    }
}

private struct ScanPhotoBounds: PreferenceKey {
    enum Slot: Hashable { case finder, thumbnail }
    static let defaultValue: [Slot: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Slot: Anchor<CGRect>], nextValue: () -> [Slot: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct ScanView: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var camera: ScanCamera?
    @State private var angle: CGFloat = 90
    @State private var ready = false
    @State private var unavailable = false
    @State private var active = true
    @State private var requestID: UUID?
    @State private var scanLayout = ScanLayout.vocabulary
    @State private var blocks: [TextBlock] = []
    @State private var baseline: [TextPair] = []
    @State private var pendingLayout: ScanLayout?
    @State private var saving = false
    private var loading: Bool { requestID != nil }
    @State private var item: PhotosPickerItem?
    @State private var page: UIImage?
    @State private var pageThumb: UIImage?
    @State private var preview = false
    @State private var retake = false
    @State private var message: String?
    @State private var rows: [ScanRow]
    @State private var destination: CardDestination
    @State private var editing = false
    @State private var transitionStart: Date?
    @State private var prepared = false
    @State private var swapped = false
    private let demo: Bool

    init(demo: Bool) {
        self.demo = demo
        _editing = State(initialValue: demo)
        let name = demo ? L("四季日语") : L("拍照笔记") + " " + Date.now.formatted(date: .numeric, time: .omitted)
        _destination = State(initialValue: CardDestination(id: nil, name: name, emoji: demo ? "🌷" : "📸"))
        if demo && ProcessInfo.processInfo.arguments.contains("-sentenceExample") {
            let sample = Self.sentenceExample
            let pairs = ScanLayout.japaneseAbove.pairs(sample)
            _blocks = State(initialValue: sample)
            _baseline = State(initialValue: pairs)
            _scanLayout = State(initialValue: .japaneseAbove)
            _rows = State(initialValue: pairs.map { ScanRow(pair: $0) })
        } else {
            _rows = State(initialValue: demo ? Self.samples.map { ScanRow(pair: $0) } : [])
        }
    }

    private static var sentenceExample: [TextBlock] {
        ["桜が咲きました。", "The cherry blossoms are out.", "空を見て。", "Look at the sky."].enumerated().map { i, text in
            TextBlock(text: text, box: CGRect(x: 0.1, y: 0.88 - CGFloat(i) * 0.08, width: 0.65, height: 0.05))
        }
    }

    private static var samples: [TextPair] {
        let words = [
            ("桜", L("樱花")), ("青空", L("蓝天")), ("木漏れ日", L("树叶间洒下的阳光")),
            ("夕焼け", L("晚霞")), ("紅葉", L("红叶")), ("初雪", L("初雪")),
            ("花火", L("烟花")), ("虹", L("彩虹"))
        ]
        return words.map { TextPair(front: $0.0, back: $0.1) }
    }

    var body: some View {
        NavigationStack {
            stages
            .background(PaperBackdrop())
            .navigationTitle(editing ? L("核对卡片") : L("拍照建卡"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消")) { dismiss() }
                }
                if editing {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button {
                                for index in rows.indices { swapRow(index) }
                                swapped.toggle()
                            } label: {
                                Label(L("全部互换正反面"), systemImage: "arrow.left.arrow.right")
                            }
                            if !demo {
                                Button {
                                    retake = true
                                } label: {
                                    Label(L("重新拍照"), systemImage: "camera")
                                }
                            }
                        } label: {
                            Label(L("更多操作"), systemImage: "ellipsis.circle")
                        }
                        .disabled(transitionStart != nil)
                    }
                }
            }
            .onAppear {
                active = true
                guard !prepared else { return }
                prepared = true
                if !demo, !store.canCreate {
                    destination.id = store.decks.first { $0.source == .custom }?.id
                }
            }
            .onDisappear {
                active = false
                requestID = nil
                ready = false
                camera?.stop()
                if transitionStart != nil { finishTransition() }
            }
            .onChange(of: reduceMotion) { _, reduced in
                if reduced, transitionStart != nil { finishTransition() }
            }
            .onChange(of: phase) { _, value in
                if value == .active, active, !editing, !loading, !demo {
                    Task { await armCamera() }
                } else if value == .background {
                    camera?.stop()
                    ready = false
                    if transitionStart != nil { finishTransition() }
                }
            }
            .onChange(of: item) { _, photo in
                guard let photo, !demo, !loading, !editing, transitionStart == nil else { return }
                let id = UUID(), layout = scanLayout
                requestID = id
                Task { @MainActor in
                    let raw = try? await photo.loadTransferable(type: Data.self)
                    guard requestID == id else { return }
                    item = nil
                    process(raw, id: id, layout: layout)
                }
            }
            .confirmationDialog(L("舍弃本次修改并重新拍照？"), isPresented: $retake, titleVisibility: .visible) {
                Button(L("重新拍照"), role: .destructive) {
                    move(toReview: false)
                }
                Button(L("取消"), role: .cancel) {}
            }
            .alert(L("重新配对会替换刚才的文字修改。"), isPresented: Binding(
                get: { pendingLayout != nil }, set: { if !$0 { pendingLayout = nil } }
            ), presenting: pendingLayout) { next in
                Button(L("重新配对"), role: .destructive) { applyLayout(next) }
                Button(L("保留修改"), role: .cancel) {}
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button(L("知道了"), role: .cancel) {}
            }
            .sheet(isPresented: $preview) {
                if let page {
                    NavigationStack {
                        ScrollView([.horizontal, .vertical]) {
                            Image(uiImage: page).accessibilityLabel(L("原图"))
                        }
                        .background(PaperBackdrop())
                        .navigationTitle(L("原图"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(L("完成")) { preview = false }
                            }
                        }
                    }
                }
            }
        }
    }

    private func move(toReview: Bool) {
        guard editing != toReview, transitionStart == nil else { return }
        editing = toReview
        if reduceMotion || phase != .active {
            finishTransition()
        } else {
            transitionStart = .now
        }
    }

    private func finishTransition() {
        transitionStart = nil
        if !editing {
            rows = []
            blocks = []
            baseline = []
            page = nil
            pageThumb = nil
        }
    }

    private var stages: some View {
        let missing = incomplete
        return TimelineView(.animation(paused: transitionStart == nil || reduceMotion)) { tick in
            let motion = ScanMotion(reviewing: editing, elapsed: transitionStart.map { tick.date.timeIntervalSince($0) },
                                    reduceMotion: reduceMotion)
            let finished = motion.finished(rowCount: rows.count)
            ZStack {
                if !editing || motion.movingPhoto {
                    capture.opacity(1 - Double(motion.position))
                }
                if editing || motion.movingPhoto {
                    review(motion, incomplete: missing).opacity(Double(motion.position))
                }
            }
            .overlayPreferenceValue(ScanPhotoBounds.self) { bounds in
                if motion.movingPhoto, let page, let finder = bounds[.finder], let thumbnail = bounds[.thumbnail] {
                    GeometryReader { proxy in
                        let pose = motion.photo(page.size, finder: proxy[finder], thumbnail: proxy[thumbnail])
                        Image(uiImage: page).resizable()
                            .frame(width: pose.imageSize.width, height: pose.imageSize.height)
                            .frame(width: pose.frame.width, height: pose.frame.height)
                            .background(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: pose.radius, style: .continuous))
                            .position(x: pose.frame.midX, y: pose.frame.midY)
                    }
                    .clipped().allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .disabled(!finished)
            .accessibilityHidden(!finished)
            .onChange(of: finished ? transitionStart : nil, initial: true) { _, completed in
                if let completed, completed == transitionStart { finishTransition() }
            }
        }
    }

    private var capture: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > 540 && proxy.size.height < 460
            let layout = landscape ? AnyLayout(HStackLayout(spacing: 18)) : AnyLayout(VStackLayout(spacing: 18))
            ScrollView {
                layout {
                    viewfinder
                        .frame(height: max(200, proxy.size.height - (landscape ? 32 : 252)))
                    captureControls
                        .frame(maxWidth: landscape ? 240 : 510)
                }
                .padding(16).frame(maxWidth: landscape ? 1060 : 752)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .task(id: transitionStart) { await armCamera() }
    }

    private var viewfinder: some View {
        ZStack {
            if transitionStart != nil {
                Color.clear
            } else if unavailable {
                ScrollView {
                    VStack(spacing: 10) {
                        ArtImage(.scanBook).scaledToFit().frame(maxWidth: 170, maxHeight: 100)
                            .accessibilityHidden(true)
                        Text(L("相机暂不可用")).font(.headline)
                        Text(L("可从相册选图，或在系统设置中允许访问相机。"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center).foregroundStyle(Color.ink)
                    .padding().frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(typeSize.isAccessibilitySize ? .top : .center)
                .scrollBounceBehavior(.basedOnSize)
            } else {
                Color.black
                if let camera { PageFinder(session: camera.session, angle: $angle) }
                if !ready && !loading { ProgressView().tint(.white) }
            }
            if loading {
                Color.black.opacity(0.65)
                ProgressView(L("正在配对文字")).tint(.white).foregroundStyle(.white)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .anchorPreference(key: ScanPhotoBounds.self, value: .bounds) { [.finder: $0] }
        .padding(7)
        .paperSurface(radius: 25)
    }

    private var layoutPicker: some View {
        let selection = Binding<ScanLayout>(get: { scanLayout }, set: { next in
            guard !loading, !saving, transitionStart == nil, next != scanLayout else { return }
            if !editing { scanLayout = next }
            else if rows.map(\.pair) == baseline { applyLayout(next) }
            else { pendingLayout = next }
        })
        let picker = Picker(L("原页排版"), selection: selection) {
            ForEach(ScanLayout.allCases, id: \.self) { value in Text(value.label).tag(value) }
        }
        .disabled(loading || saving || transitionStart != nil)
        .accessibilityIdentifier("scanLayout")
        return ViewThatFits(in: .horizontal) {
            picker.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
            picker.pickerStyle(.menu).frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
    }

    private func applyLayout(_ layout: ScanLayout) {
        guard editing, !blocks.isEmpty, !saving else { return }
        let pairs = layout.pairs(blocks)
        scanLayout = layout
        baseline = pairs
        rows = pairs.map { ScanRow(pair: $0) }
    }

    private var captureControls: some View {
        VStack(spacing: 10) {
            layoutPicker
            Text(scanLayout == .vocabulary ? L("拍下左右两栏，或用横线、冒号分隔的词表。")
                 : L("日英例句各占一行，按原页选上面那种语言。日文放在卡片正面。"))
                .font(.subheadline.weight(.medium)).foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
            ZStack {
                HStack {
                    PhotosPicker(selection: $item, matching: .images) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.title2).frame(width: 56, height: 56)
                            .foregroundStyle(Color.forest)
                            .paperSurface(radius: 20)
                    }
                    .accessibilityLabel(L("从相册选择"))
                    Spacer()
                }
                Button {
                    guard let camera, ready, !loading, !editing, transitionStart == nil else { return }
                    let id = UUID(), layout = scanLayout
                    requestID = id
                    camera.shoot(angle: angle) { data in process(data, id: id, layout: layout) }
                } label: {
                    Circle().fill(Color.rose).padding(5).frame(width: 76, height: 76)
                        .background(Color.brand, in: Circle())
                        .shadow(color: .black.opacity(0.17), radius: 6, y: 4)
                }
                .buttonStyle(SpringPress())
                .opacity(ready ? 1 : 0.5)
                .accessibilityLabel(L("拍照"))
                .accessibilityIdentifier("shutter")
                .disabled(!ready)
            }
            .frame(maxWidth: 380).disabled(loading || demo)
        }
    }

    @MainActor private func armCamera() async {
        guard active, !demo, !store.isDemo, !editing, !loading, transitionStart == nil, phase == .active else { return }
        guard store.canScan else {
            store.showPaywall()
            return
        }
        let allowed = await AVCaptureDevice.requestAccess(for: .video)
        guard !Task.isCancelled, active, !editing, !loading, transitionStart == nil, phase == .active else { return }
        guard allowed else {
            unavailable = true
            ready = false
            return
        }
        let device = camera ?? ScanCamera()
        if camera == nil { camera = device }
        device.start { running in
            guard active, !editing, transitionStart == nil, phase == .active else {
                device.stop()
                return
            }
            ready = running
            unavailable = !running
        }
    }

    @MainActor private func process(_ data: Data?, id: UUID, layout: ScanLayout) {
        Task { @MainActor in
            guard requestID == id else { return }
            defer {
                if requestID == id {
                    requestID = nil
                    if active, !editing, !ready, !unavailable, phase == .active {
                        Task { await armCamera() }
                    }
                }
            }
            guard active, !editing else { return }
            guard let data else { message = L("无法读取图片，请换一张"); return }
            do {
                let (image, thumb, source, pairs) = try await PageReader.recognize(data, layout: layout)
                guard requestID == id, active, !editing, !Task.isCancelled else { return }
                guard !pairs.isEmpty else {
                    message = L("没有识别到文字，请靠近一些再拍。")
                    return
                }
                page = UIImage(cgImage: image)
                pageThumb = thumb.map { UIImage(cgImage: $0) }
                blocks = source
                baseline = pairs
                rows = pairs.map { ScanRow(pair: $0) }
                camera?.stop()
                ready = false
                move(toReview: true)
            } catch {
                guard active, requestID == id else { return }
                message = L("识别失败，请换一张更清晰的照片。")
            }
        }
    }

    private var incomplete: Int { rows.filter { !$0.pair.complete }.count }

    private func review(_ motion: ScanMotion, incomplete: Int) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                summary(hideThumbnail: motion.movingPhoto)
                if !blocks.isEmpty { layoutPicker }
                DestinationPicker(target: $destination)
                if !typeSize.isAccessibilitySize {
                    HStack(spacing: 4) {
                        Text(L("正面")).frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(Color.forest)
                        Image(systemName: "arrow.right").frame(width: 44).accessibilityHidden(true)
                        Text(L("背面")).frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(Color.coral)
                    }
                    .font(.subheadline.bold()).foregroundStyle(.secondary)
                    .padding(.leading, 16).padding(.trailing, 52).padding(.top, 4)
                }
                LazyVStack(spacing: 12) {
                    ForEach(rows) { row in
                        rowEditor(row.id, pair: binding(for: row), motion: motion)
                    }
                    Button {
                        rows.append(ScanRow(pair: TextPair(front: "", back: "")))
                    } label: {
                        Label(L("添加一行"), systemImage: "plus.circle").frame(minHeight: 44)
                    }
                }
            }
            .padding().frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if incomplete > 0 {
                    Text(String(format: L("还有 %lld 张需要补全"), Int64(incomplete)))
                        .font(.footnote.bold()).foregroundStyle(Color.coral)
                }
                Button(action: save) {
                    Label(String(format: L("保存 %lld 张卡片"), Int64(rows.count)), systemImage: "checkmark")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 40)
                        .foregroundStyle(.white)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(Color.brand)
                .disabled(rows.isEmpty || incomplete > 0 || !destination.valid || saving)
                .accessibilityIdentifier("scanReady")
            }
            .padding(.horizontal).padding(.vertical, 8)
            .frame(maxWidth: 720).frame(maxWidth: .infinity).background(PaperBackdrop())
        }
        .sensoryFeedback(.selection, trigger: swapped)
    }

    private func summary(hideThumbnail: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                  : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            if let page {
                Button { preview = true } label: {
                    Image(uiImage: pageThumb ?? page).resizable().scaledToFill()
                        .frame(width: 78, height: 94).clipShape(RoundedRectangle(cornerRadius: 9))
                        .anchorPreference(key: ScanPhotoBounds.self, value: .bounds) { [.thumbnail: $0] }
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.bold()).foregroundStyle(.white).padding(6)
                                .background(Color.brand, in: Circle())
                        }
                        .opacity(hideThumbnail ? 0 : 1)
                        .padding(3).background(.white, in: RoundedRectangle(cornerRadius: 12))
                }
                .accessibilityLabel(L("查看原图"))
            } else {
                ArtImage(.scanBook).scaledToFit().frame(width: 102, height: 88)
                    .shadow(color: .black.opacity(0.16), radius: 4, y: 4)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(scanLayout == .vocabulary ? L("一页词表，一叠卡片") : L("日英例句核对"))
                    .font(.title3.bold()).foregroundStyle(Color.ink)
                Text(scanLayout == .vocabulary ? L("点文字修改，点箭头互换。")
                     : L("红框行可补全、合并或删除。仅保存文字，不附原图。"))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tile(.panel, padding: 16)
    }

    private func binding(for row: ScanRow) -> Binding<TextPair> {
        Binding(get: {
            rows.first { $0.id == row.id }?.pair ?? row.pair
        }, set: { value in
            if let index = rows.firstIndex(where: { $0.id == row.id }) {
                rows[index].pair = value
            }
        })
    }

    private func rowEditor(_ id: UUID, pair: Binding<TextPair>, motion: ScanMotion) -> some View {
        let index = rows.firstIndex { $0.id == id }
        let pose = motion.row(index ?? 0)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                 : AnyLayout(HStackLayout(spacing: 4))
        return HStack(spacing: 4) {
            layout {
                if typeSize.isAccessibilitySize {
                    Text(L("正面")).font(.caption.bold()).foregroundStyle(Color.forest)
                }
                TextField(L("正面"), text: pair.front, axis: .vertical)
                    .font(.headline).lineLimit(1...6).frame(maxWidth: .infinity)
                    .foregroundStyle(Color.ink).accessibilityLabel(L("正面"))
                Button {
                    if let i = rows.firstIndex(where: { $0.id == id }) {
                        swapRow(i)
                        swapped.toggle()
                    }
                } label: {
                    Image(systemName: typeSize.isAccessibilitySize ? "arrow.up.arrow.down" : "arrow.left.arrow.right")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white).frame(width: 32, height: 32)
                        .background(Color.rose, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L("互换正反面"))
                if typeSize.isAccessibilitySize {
                    Text(L("背面")).font(.caption.bold()).foregroundStyle(Color.coral)
                }
                TextField(L("背面"), text: pair.back, axis: .vertical)
                    .lineLimit(1...6).frame(maxWidth: .infinity)
                    .foregroundStyle(Color.ink).accessibilityLabel(L("背面"))
            }
            Menu {
                Button {
                    guard let i = rows.firstIndex(where: { $0.id == id }), i + 1 < rows.count else { return }
                    withAnimation(reduceMotion ? nil : .snappy) {
                        rows[i].pair = scanLayout.merge(rows[i].pair, rows[i + 1].pair)
                        rows.remove(at: i + 1)
                    }
                } label: {
                    Label(L("合并下一行"), systemImage: "arrow.triangle.merge")
                }
                .disabled((index ?? rows.count) + 1 >= rows.count)
                Button(role: .destructive) {
                    withAnimation(reduceMotion ? nil : .snappy) {
                        rows.removeAll { $0.id == id }
                    }
                } label: {
                    Label(L("删除此行"), systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 44, height: 44)
            }
            .accessibilityLabel(L("行操作") + " \((index ?? 0) + 1)")
        }
        .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 9)
        .paperSurface(radius: 16)
        .overlay {
            if !pair.wrappedValue.complete {
                RoundedRectangle(cornerRadius: 16).stroke(Color.coral, lineWidth: 1.5).allowsHitTesting(false)
            }
        }
        .rotation3DEffect(.degrees(pose.angle), axis: (x: 1, y: 0, z: 0), anchor: .top)
        .offset(y: pose.offset)
        .opacity(pose.opacity)
    }

    private func swapRow(_ i: Int) {
        let pair = rows[i].pair
        rows[i].pair = TextPair(front: pair.back, back: pair.front)
    }

    private func save() {
        guard !saving, editing, transitionStart == nil, destination.valid, !rows.isEmpty, incomplete == 0 else { return }
        saving = true
        let cards = rows.map {
            Card(front: $0.pair.front.trimmingCharacters(in: .whitespacesAndNewlines),
                 back: $0.pair.back.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if store.save(cards: cards, to: destination.id, name: destination.trimmedName, emoji: destination.emoji,
                      color: destination.color, scanned: true) {
            dismiss()
        } else {
            saving = false
        }
    }
}
