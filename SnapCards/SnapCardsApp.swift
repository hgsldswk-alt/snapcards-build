import BackgroundTasks
import Combine
import SwiftUI
import WidgetKit

enum DailyBackup {
    static let id = "com.hgsldswk.snapcards.backup"
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = Calendar.current.dateInterval(of: .day, for: Date())?.end
        try? BGTaskScheduler.shared.submit(request)
    }
}

@main
@MainActor
struct SnapCardsApp: App {
    @StateObject private var store = StudyStore()
    @Environment(\.scenePhase) private var phase

    init() {
        if Demo.fromArguments() == nil { ReviewActivity.endInterruptedSessions() }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(Color.deck(store.theme))
                .task {
                    await Artwork.shared.preload()
                    await store.start()
                }
                .task { await store.watchTransactions() }
                .onChange(of: phase) { _, state in
                    #if DEBUG
                    if state == .background, store.isDemo { store.replaceDemoPhotoIfRequested() }
                    #endif
                    guard !store.isDemo else { return }
                    if state == .active {
                        store.reload()
                        Task { await store.refreshPurchases() }
                    } else if state == .background {
                        DailyBackup.schedule()
                    }
                }
        }
        .backgroundTask(.appRefresh(DailyBackup.id)) {
            guard Demo.fromArguments() == nil else { return }
            DailyBackup.schedule()
            _ = try? Archive().update(maintenance: true) { _ in }
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetReview.kind)
        }
    }
}

private struct RootView: View {
    @ObservedObject private var artwork = Artwork.shared
    @EnvironmentObject private var store: StudyStore
    @Environment(\.scenePhase) private var phase
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if artwork.ready { content }
            else { Color.paper.ignoresSafeArea() }
        }
            .modifier(Notices(modal: false))
            .sheet(item: $store.sheet) { presentation in
                presented(presentation)
                    .modifier(Notices(modal: true))
                    .tint(Color.deck(store.theme))
            }
            .onReceive(timer) { now in
                guard phase == .active, !store.isDemo else { return }
                if !Calendar.current.isDate(store.clock, inSameDayAs: now) { store.reload() }
                else { store.clock = now }
            }
            .onOpenURL { url in
                guard !store.isDemo else { return }
                if url.isFileURL {
                    Task { await store.openDocument(url) }
                } else if url.scheme == "snapcards" {
                    store.reload()
                    if url.host == "unlock" && !store.premium { store.showPaywall() }
                    else if url.host == "review", !store.due.isEmpty, store.sheet == nil {
                        store.paywall = false
                        store.sheet = .spacedStudy(store.due, L("今日复习"))
                    }
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch store.demo {
        case .none, .some(.home): HomeView()
        case .some(.scan): ScanView(demo: true)
        case .some(.front), .some(.back):
            if let deck = store.decks.first {
                StudyView(cards: deck.cards, title: deck.name, showBack: store.demo == .back)
            }
        case .some(.library): NavigationStack { LibraryView() }
        case .some(.stats): NavigationStack { StatsView() }
        case .some(.print):
            if let deck = store.decks.first { PrintView(deck: deck) }
            else {
                BlankSlate(title: L("没有可打印的卡片"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { PaperBackdrop() }
            }
        case .some(.paywall): PaywallView()
        }
    }

    @ViewBuilder private func presented(_ item: Presentation) -> some View {
        switch item {
        case .scan: ScanView(demo: store.isDemo)
        case .editor(let id, let card): EditorView(deckID: id, card: card)
        case .study(let cards, let title): StudyView(cards: cards, title: title)
        case .speaking(let deck, let retryOnly): SpeakingView(deck: deck, retryOnly: retryOnly)
        case .paper(let deck): PrintView(deck: deck)
        }
    }
}

private struct Notices: ViewModifier {
    @EnvironmentObject private var store: StudyStore
    let modal: Bool
    private var active: Bool { modal == (store.sheet != nil) }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { active && store.paywall }, set: { store.paywall = $0 })) {
                PaywallView()
            }
            .alert("拍照记忆卡", isPresented: Binding(get: { active && store.message != nil },
                                                  set: { if !$0 { store.message = nil } })) {
                Button("好") { store.message = nil }
            } message: { Text(store.message ?? "") }
            .alert("用备份替换当前数据？", isPresented: Binding(get: { active && store.pendingRestore != nil },
                                                              set: { if !$0 { store.pendingRestore = nil } }),
                   presenting: store.pendingRestore) { copy in
                Button("恢复", role: .destructive) { store.restore(copy) }
                Button("取消", role: .cancel) {}
            } message: { copy in
                Text("将恢复 \(copy.active.count) 个卡组，替换当前卡片、回收站和复习记录。")
            }
    }
}
