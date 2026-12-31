import SwiftUI
import UniformTypeIdentifiers

struct WeakListeningView: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @StateObject private var audio = WeakListening()
    @State private var front = WeakLanguage.automatic
    @State private var back = WeakLanguage.automatic
    @State private var saving = false
    @State private var result: String?
    let deckID: UUID

    var body: some View {
        Group {
            if let deck = store.book.decks.first(where: { $0.id == deckID && $0.deletedAt == nil }) {
                WeakPreview(deck: deck, front: front, back: back) { lines in
                    if lines.isEmpty { BlankSlate(title: L("没有需要重练的卡片")) }
                    else { content(deck.name, lines) }
                }
            } else { BlankSlate(title: L("卡组已移到回收站")) }
        }
        .background { PaperBackdrop() }
        .navigationTitle("弱句听练").navigationBarTitleDisplayMode(.inline)
        .onDisappear { audio.stop() }
        .onChange(of: phase) { _, value in if value != .active && !saving { audio.stop() } }
        .onChange(of: store.paywall) { _, shown in if shown { audio.stop() } }
        .onChange(of: store.sheet?.id) { _, sheet in if sheet != nil { audio.stop() } }
        .onChange(of: audio.file != nil) { _, ready in if ready { saving = true } }
        .fileExporter(isPresented: $saving, document: audio.file, contentType: .wav, defaultFilename: "SnapCards-Practice") { outcome in
            audio.file = nil
            switch outcome {
            case .success: result = L("音频已保存")
            case .failure: result = L("导出失败，请检查存储空间。")
            }
        }
        .onChange(of: saving) { _, shown in if !shown { audio.file = nil } }
    }

    private func content(_ name: String, _ lines: [WeakLine]) -> some View {
        let count = lines.count / 2
        let index = min(count - 1, audio.position / 2)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: name).font(.title2.bold()).foregroundStyle(Color.forest)
                    Text("本组 \(count) 条弱句 · 正面 → 停 2 秒 → 背面").font(.headline)
                        .accessibilityIdentifier("listenScope")
                    Text("下方按顺序列出所有内容。只用本机普通系统语音，不录音。WAV 包含全部提示和答案，仅供个人练习，最长 15 分钟。")
                        .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    languagePicker(L("正面"), $front)
                    languagePicker(L("背面"), $back)
                    if audio.mode == .rendering {
                        ProgressView(value: Double(audio.position), total: Double(lines.count)) { Text("正在生成音频…") }
                            .tint(Color.forest)
                        Button("取消") { audio.stop() }.buttonStyle(.bordered).tint(Color.coral)
                            .accessibilityIdentifier("listenCancel")
                    } else {
                        Button { result = nil; audio.start(lines, export: true) } label: {
                            Label("导出全部弱句 WAV", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Color.forest)
                        .accessibilityIdentifier("listenExport")
                    }
                    if let message = audio.note ?? result {
                        Text(message).font(.subheadline.bold()).foregroundStyle(Color.coral)
                    }
                }.tile()
                ForEach(0..<count, id: \.self) { i in
                    let prompt = lines[i * 2], answer = lines[i * 2 + 1]
                    VStack(alignment: .leading, spacing: 10) {
                        Text(verbatim: "\(i + 1) · \(prompt.language.title) → \(answer.language.title)")
                            .font(.caption.bold()).foregroundStyle(Color.coral)
                        Text(verbatim: prompt.text).font(.headline)
                        Divider()
                        Text(verbatim: answer.text).font(.body)
                    }
                    .foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading).tile()
                    .overlay { if index == i { RoundedRectangle(cornerRadius: 18).stroke(Color.forest, lineWidth: 2) } }
                    .accessibilityElement(children: .combine).accessibilityIdentifier("listenCard\(i)")
                }
            }
            .padding(16).frame(maxWidth: 680).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            if audio.mode != .rendering { transport(lines, index: index) }
        }
        .onChange(of: lines) { _, _ in audio.stop(); result = nil }
        .onDisappear { audio.stop() }
    }

    private func languagePicker(_ title: String, _ language: Binding<WeakLanguage>) -> some View {
        LabeledContent(title) {
            Picker(title, selection: language) {
                ForEach(WeakLanguage.allCases, id: \.self) { item in Text(item.title).tag(item) }
            }.labelsHidden().accessibilityLabel(title).tint(Color.forest)
        }
        .disabled(audio.mode == .rendering)
    }

    private func transport(_ lines: [WeakLine], index: Int) -> some View {
        let label = audio.mode == .playing ? L("暂停") : audio.mode == .paused ? L("继续") : L("播放")
        return VStack(spacing: 6) {
            Text(verbatim: "\(index + 1) / \(lines.count / 2) · " + (audio.position.isMultiple(of: 2) ? L("正面") : L("背面")))
                .font(.subheadline.bold().monospacedDigit()).foregroundStyle(Color.forest)
            HStack(spacing: 8) {
                Button { result = nil; audio.start(lines, at: index - 1) } label: {
                    Image(systemName: "backward.end.fill").frame(width: 44, height: 44)
                }.accessibilityLabel(Text("上一句")).disabled(index == 0).accessibilityIdentifier("listenPrevious")
                Button {
                    result = nil
                    if audio.mode == .idle { audio.start(lines, at: index) } else { audio.togglePause() }
                } label: {
                    Label(label, systemImage: audio.mode == .playing ? "pause.fill" : "play.fill")
                        .labelStyle(.iconOnly).frame(maxWidth: 140, minHeight: 44)
                }
                .accessibilityLabel(label).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .tint(Color.brand).foregroundStyle(.white).accessibilityIdentifier("listenPlay")
                Button { result = nil; audio.start(lines, at: index + 1) } label: {
                    Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
                }.accessibilityLabel(Text("下一句")).disabled(index + 1 == lines.count / 2).accessibilityIdentifier("listenNext")
                Button { audio.stop() } label: {
                    Image(systemName: "stop.fill").frame(width: 44, height: 44)
                }.accessibilityLabel(Text("停止")).disabled(audio.mode == .idle).accessibilityIdentifier("listenStop")
            }
            .font(size.isAccessibilitySize ? .body : .title3).tint(Color.forest)
        }
        .padding(10).frame(maxWidth: .infinity).background(Color.paper)
    }
}

private struct WeakPreview<Content: View>: View {
    let deck: Deck
    let front: WeakLanguage
    let back: WeakLanguage
    @ViewBuilder let content: ([WeakLine]) -> Content
    @State private var lines: [WeakLine] = []

    var body: some View {
        let source = deck.speakingCards(retryOnly: true).map { Source(id: $0.id, front: $0.front, back: $0.back) }
        content(lines)
            .onChange(of: source, initial: true) { _, _ in refresh() }
            .onChange(of: front) { _, _ in refresh() }
            .onChange(of: back) { _, _ in refresh() }
    }

    private func refresh() { lines = WeakLine.plan(deck, front: front, back: back) }
    private struct Source: Equatable { let id: UUID; let front: String; let back: String }
}
