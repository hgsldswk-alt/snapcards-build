import ImageIO
import PhotosUI
import SwiftUI
import UIKit

enum CardPhoto {
    static func read(_ data: Data, maxSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize
        ]
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func preview(_ card: Card) async -> CGImage? {
        guard card.photoID != nil || card.payload != nil else { return nil }
        return await Task.detached(priority: .userInitiated) {
            card.image.flatMap { read($0, maxSize: 900) }
        }.value
    }

    static func attachment(from data: Data) async -> Data? {
        guard let cg = read(data, maxSize: 1200) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.78)
    }
}

struct CardDestination {
    var id: UUID?
    var name: String
    var emoji = "📚"
    var color = 0

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var valid: Bool { id != nil || !trimmedName.isEmpty }
}

struct DestinationPicker: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var target: CardDestination
    @State private var customizing = false

    private var choices: [Deck] { store.decks.filter { $0.source == .custom } }

    var body: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                         : AnyLayout(HStackLayout(spacing: 8))
        VStack(alignment: .leading, spacing: 10) {
            layout {
                Label(L("存入卡组"), systemImage: "rectangle.stack")
                    .font(.subheadline.bold()).foregroundStyle(Color.ink)
                if typeSize < .xxLarge { Spacer(minLength: 0) }
                Picker(L("存入卡组"), selection: $target.id) {
                    Text(L("新建卡组")).tag(nil as UUID?)
                    ForEach(choices) { deck in
                        Text(verbatim: deck.emoji + " " + deck.name).tag(Optional(deck.id))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            if target.id == nil {
                HStack(spacing: 12) {
                    Button {
                        customizing = true
                    } label: {
                        Text(verbatim: target.emoji).font(.title2).frame(width: 44, height: 44)
                            .background(palette[target.color].opacity(0.18), in: RoundedRectangle(cornerRadius: 13))
                    }
                    .accessibilityLabel(L("卡组图标和颜色"))
                    TextField(L("卡组名称"), text: $target.name)
                        .font(.headline).submitLabel(.done)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .paperSurface(radius: 18)
        .sheet(isPresented: $customizing) {
            NavigationStack {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 46))], spacing: 12) {
                        ForEach(["📚", "📸", "🪴", "🗺️", "🚀", "🍎", "🧪", "🌙", "🎧", "🎓", "📐", "🌷", "📝", "⭐️", "🧠", "🎨"], id: \.self) { icon in
                            Button {
                                target.emoji = icon
                            } label: {
                                Text(verbatim: icon).font(.title).frame(width: 46, height: 46)
                                    .background(target.emoji == icon ? Color.forest.opacity(0.18) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 14))
                            }
                        }
                    }
                    Divider().padding(.vertical)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 46))], spacing: 12) {
                        ForEach(palette.indices, id: \.self) { index in
                            Button {
                                target.color = index
                            } label: {
                                Circle().fill(palette[index]).frame(width: 44, height: 44)
                                    .overlay {
                                        if target.color == index {
                                            Image(systemName: "checkmark").bold().foregroundStyle(.white)
                                                .padding(5).background(.black.opacity(0.60), in: Circle())
                                        }
                                    }
                            }
                            .accessibilityLabel(L("颜色") + " \(index + 1)")
                            .accessibilityAddTraits(target.color == index ? .isSelected : [])
                        }
                    }
                }
                .padding()
                .background(PaperBackdrop())
                .navigationTitle(L("卡组图标和颜色"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("完成")) { customizing = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var palette: [Color] { (0..<6).map { Color.deck($0) } }
}

struct EditorView: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isTyping: Bool
    @State private var original: Card?
    private var isEditing: Bool { original != nil }
    @State private var destination: CardDestination
    @State private var pair: TextPair
    @State private var draft: Card
    @State private var preview: UIImage?
    @State private var photoRevision = 0
    @State private var photo: PhotosPickerItem?
    @State private var loading = false
    @State private var failed = false
    @State private var reverse = false
    @State private var prepared = false
    @State private var swapped = false
    private var hasPhoto: Bool { draft.photoID != nil || draft.payload != nil }

    init(deckID: UUID?, card: Card?) {
        _original = State(initialValue: card)
        _draft = State(initialValue: card ?? Card(front: "", back: ""))
        _destination = State(initialValue: CardDestination(id: deckID, name: L("新卡组")))
        _pair = State(initialValue: TextPair(front: card?.front ?? "", back: card?.back ?? ""))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if !isEditing {
                        DestinationPicker(target: $destination)
                    }
                    VStack(spacing: 0) {
                        face(L("正面"), text: $pair.front, color: .forest)
                        HStack {
                            Rectangle().fill(.quaternary).frame(height: 1)
                            Button {
                                pair = TextPair(front: pair.back, back: pair.front)
                                swapped.toggle()
                            } label: {
                                Image(systemName: "arrow.up.arrow.down")
                                    .font(.headline).frame(width: 44, height: 44)
                                    .foregroundStyle(.white).background(Color.rose, in: Circle())
                            }
                            .accessibilityLabel(L("互换正反面"))
                            Rectangle().fill(.quaternary).frame(height: 1)
                        }
                        face(L("背面"), text: $pair.back, color: .coral)
                    }
                    .padding(18)
                    .paperSurface(radius: 22)
                    .sensoryFeedback(.selection, trigger: swapped)
                    photoPanel
                    Toggle(L("同时生成反向卡"), isOn: $reverse)
                        .tint(Color.brand)
                        .tile()
                }
                .padding().frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(PaperBackdrop())
            .navigationTitle(isEditing ? L("编辑卡片") : L("添加卡片"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存"), action: save)
                        .disabled(!destination.valid || !pair.complete || loading)
                        .accessibilityIdentifier("saveCard")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(L("完成")) { isTyping = false }
                }
            }
            .onAppear {
                guard !prepared else { return }
                prepared = true
                if destination.id == nil, !store.canCreate {
                    destination.id = store.decks.first { $0.source == .custom }?.id
                }
            }
            .onChange(of: photo) { _, selection in
                guard let selection else { return }
                loading = true
                Task {
                    defer { loading = false; photo = nil }
                    guard let raw = try? await selection.loadTransferable(type: Data.self),
                          let data = await CardPhoto.attachment(from: raw) else {
                        failed = true
                        return
                    }
                    draft.image = data
                    photoRevision += 1
                }
            }
            .alert(L("无法读取图片，请换一张"), isPresented: $failed) {
                Button(L("知道了"), role: .cancel) {}
            }
        }
    }

    private func face(_ label: String, text: Binding<String>, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(.subheadline.bold()).foregroundStyle(color)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(color.opacity(0.09), in: Capsule())
            TextField(label, text: text, axis: .vertical)
                .font(.title3).foregroundStyle(Color.ink).lineLimit(2...8).focused($isTyping)
                .accessibilityLabel(label)
        }
    }

    private var photoPanel: some View {
        VStack(spacing: 12) {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .frame(maxHeight: 190).clipShape(RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel(L("卡片配图"))
            }
            HStack {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label(hasPhoto ? L("更换图片") : L("添加图片"), systemImage: "photo.on.rectangle")
                        .frame(minHeight: 44)
                }
                Spacer()
                if loading {
                    ProgressView()
                } else if hasPhoto {
                    Button(role: .destructive) {
                        draft.image = nil
                        photoRevision += 1
                    } label: {
                        Image(systemName: "trash").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(L("移除图片"))
                }
            }
            .disabled(loading)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .paperSurface(radius: 18)
        .task(id: photoRevision) {
            preview = nil
            let photo = await CardPhoto.preview(draft)
            guard !Task.isCancelled else { return }
            preview = photo.map { UIImage(cgImage: $0) }
        }
    }

    private func save() {
        guard pair.complete, destination.valid, !loading else { return }
        var updated = draft
        updated.front = pair.front.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.back = pair.back.trimmingCharacters(in: .whitespacesAndNewlines)
        var cards = [updated]
        if reverse {
            var reversed = Card(front: updated.back, back: updated.front, image: updated.payload)
            reversed.photoID = updated.photoID
            cards.append(reversed)
        }
        if store.save(cards: cards, to: destination.id, name: destination.trimmedName,
                      emoji: destination.emoji, color: destination.color, scanned: false, editing: original) {
            dismiss()
        }
    }
}
