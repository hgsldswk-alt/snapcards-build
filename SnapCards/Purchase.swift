import StoreKit
import SwiftUI
import WidgetKit

extension StudyStore {
    static let unlockID = "com.hgsldswk.snapcards.unlock"

    func loadProduct() async {
        guard !isDemo, product == nil else { return }
        product = try? await Product.products(for: [Self.unlockID]).first { $0.type == .nonConsumable }
    }

    func watchTransactions() async {
        guard !isDemo else { return }
        for await result in StoreKit.Transaction.updates {
            guard case .verified(let transaction) = result, transaction.productID == Self.unlockID else { continue }
            setPremium(transaction.revocationDate == nil)
            await transaction.finish()
        }
    }

    func refreshPurchases() async {
        guard !isDemo else { return }
        var owned = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Self.unlockID, transaction.revocationDate == nil {
                owned = true
            }
        }
        setPremium(owned)
    }

    private func setPremium(_ value: Bool) {
        premium = value
        Archive.defaults?.set(value, forKey: "premium")
        if value { paywall = false }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetReview.kind)
    }

    func purchase() async {
        guard !isDemo, !buying else { return }
        buying = true
        purchaseNote = nil
        defer { buying = false }
        guard let product else {
            await loadProduct()
            if self.product == nil { purchaseNote = L("商店暂不可用，请稍后重试。") }
            return
        }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                guard transaction.productID == Self.unlockID, transaction.revocationDate == nil else {
                    purchaseNote = L("无法验证购买。")
                    return
                }
                setPremium(true)
                await transaction.finish()
            case .success(.unverified(_, _)): purchaseNote = L("无法验证购买。")
            case .pending: purchaseNote = L("购买待确认，完成后会自动解锁。")
            case .userCancelled: break
            @unknown default: purchaseNote = L("商店暂不可用，请稍后重试。")
            }
        } catch { purchaseNote = L("购买未完成，请稍后重试。") }
    }

    func restorePurchase() async {
        guard !isDemo, !buying else { return }
        buying = true
        purchaseNote = nil
        defer { buying = false }
        do {
            try await AppStore.sync()
            await refreshPurchases()
            purchaseNote = premium ? L("购买已恢复") : L("未找到可恢复的购买。")
        } catch { purchaseNote = L("无法恢复购买，请稍后重试。") }
    }
}

struct PaywallView: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ArtImage(.cardFan).scaledToFit()
                        .frame(maxWidth: 220, maxHeight: 124)
                        .shadow(color: .black.opacity(0.14), radius: 6, y: 5)
                        .accessibilityHidden(true)
                    VStack(spacing: 7) {
                        Text("解锁高级版").font(.largeTitle.bold()).foregroundStyle(Color.forest)
                        Text("一次买断，无订阅").font(.headline).foregroundStyle(Color.coral)
                    }
                    .multilineTextAlignment(.center)
                    VStack(alignment: .leading, spacing: 18) {
                        perk("rectangle.stack.badge.plus", L("自建卡组不限数量"))
                        perk("camera.viewfinder", L("不限次拍照建卡"))
                        perk("printer.fill", L("不限次打印双面纸卡"))
                        perk("rectangle.on.rectangle.angled", L("全部锁屏与桌面小组件"))
                    }.frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(Color.ink).tile(padding: 20)
                    Text("免费版可学全部内置卡组，不限复习次数。可自建 3 组，拍照和打印各试 1 次，含小号桌面组件。导入分享卡组与导出免费。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let note = store.purchaseNote { Text(note).font(.subheadline) }
                    Button {
                        Task { await store.purchase() }
                    } label: {
                        HStack {
                            if store.buying { ProgressView().tint(.white) }
                            if let price = store.product?.displayPrice ?? (store.isDemo ? "US$4.99" : nil) {
                                Text(L("一次买断") + "  ·  " + price).font(.headline)
                            } else {
                                Text("获取价格").font(.headline)
                            }
                        }.frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .tint(Color.brand).foregroundStyle(.white)
                    .disabled(store.buying).accessibilityIdentifier("paywallReady")
                    Button("恢复购买") { Task { await store.restorePurchase() } }
                        .font(.subheadline.bold()).tint(Color.forest).frame(minHeight: 44).disabled(store.buying)
                }
                .padding(20).frame(maxWidth: 520).frame(maxWidth: .infinity)
            }
            .background { PaperBackdrop() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await store.loadProduct() }
        }
    }

    private func perk(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(Color.coral).frame(width: 30)
                .accessibilityHidden(true)
            Text(text).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
