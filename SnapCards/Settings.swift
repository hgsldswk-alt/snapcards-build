import SwiftUI
import UserNotifications
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: StudyStore
    @ScaledMetric(relativeTo: .title) private var scale: CGFloat = 1
    @AppStorage("showReviewActivity") private var showReviewActivity = false
    @State private var importing = false
    @State private var exporting = false
    @State private var shared: ShareFile?
    @State private var saved: [URL] = []

    var body: some View {
        Form {
            Section {
                if store.premium {
                    membership
                } else {
                    Button { store.showPaywall() } label: { membership }
                        .buttonStyle(SpringPress())
                }
                Button("恢复购买") { Task { await store.restorePurchase() } }.disabled(store.buying)
                if let note = store.purchaseNote { Text(note).font(.footnote).foregroundStyle(.secondary) }
            }
            .listRowBackground(Color.panel)
            Section("外观") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("主题色").font(.headline).foregroundStyle(Color.forest)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))], spacing: 8) {
                        ForEach(0..<6, id: \.self) { i in
                            Button { store.theme = i } label: {
                                Circle().fill(Color.deck(i)).frame(width: 38, height: 38)
                                    .overlay {
                                        if store.theme == i {
                                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .black.opacity(0.65))
                                        }
                                    }.frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L("颜色") + " \(i + 1)")
                            .accessibilityAddTraits(store.theme == i ? .isSelected : [])
                        }
                    }
                }.padding(.vertical, 6)
                VStack(alignment: .leading) {
                    HStack {
                        Text("卡片字号").font(.headline).foregroundStyle(Color.forest)
                        Spacer()
                        Text(String(Int(store.cardSize))).monospacedDigit().foregroundStyle(Color.coral)
                    }
                    Slider(value: $store.cardSize, in: 22...52, step: 2)
                        .accessibilityLabel(Text("卡片字号"))
                    Text("拍照记忆卡").font(.system(size: CGFloat(store.cardSize) * scale, weight: .bold))
                        .foregroundStyle(Color.deck(store.theme)).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.horizontal, 10).padding(.vertical, 18)
                        .paperSurface(radius: 16).padding(.vertical, 8)
                }
            }
            .listRowBackground(Color.panel)
            ReminderSection()
            Section {
                NavigationLink { WidgetGuide() } label: {
                    Label("小组件", systemImage: "rectangle.on.rectangle.angled")
                }
                Toggle("复习实时活动", isOn: $showReviewActivity)
                NavigationLink { TrashView() } label: { Label("回收站", systemImage: "trash") }
            }
            .listRowBackground(Color.panel)
            Section {
                Button(action: exportBackup) {
                    Label("导出备份", systemImage: "square.and.arrow.up")
                }.disabled(exporting || store.isDemo)
                Button { importing = true } label: {
                    Label("导入备份", systemImage: "square.and.arrow.down")
                }.disabled(store.isDemo)
                ForEach(saved, id: \.self) { file in
                    Button {
                        do { store.pendingRestore = try store.archive.snapshot(file) }
                        catch { store.message = L("备份无法读取，请选择其他日期。") }
                    } label: {
                        HStack {
                            Image(systemName: "clock.arrow.circlepath")
                            Text(file.deletingPathExtension().lastPathComponent).monospacedDigit()
                            Spacer()
                            Text("恢复").font(.subheadline.bold())
                        }
                    }
                }
            } header: { Text("备份与恢复") } footer: {
                Text("每天在本机自动备份，保留最近 7 份。后台时间由系统安排，打开应用时会补备份。卸载前请导出备份。")
            }
            .listRowBackground(Color.panel)
        }
        .scrollContentBackground(.hidden).background { PaperBackdrop() }
        .navigationTitle("设置")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.snapbackup]) { result in
            if let url = try? result.get() { Task { await store.receive(url) } }
        }
        .sheet(item: $shared) { file in FileShareSheet(file: file) }
        .onAppear { refreshBackups() }
        .onChange(of: store.pendingRestore != nil) { _, pending in
            if !pending { refreshBackups() }
        }
    }

    private var membership: some View {
        HStack(spacing: 12) {
            ArtImage(.studyTabs).scaledToFit().frame(width: 70, height: 56)
                .accessibilityHidden(true)
            Text(store.premium ? L("已解锁高级版") : L("解锁高级版"))
                .font(.headline).foregroundStyle(Color.forest)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: store.premium ? "checkmark.seal.fill" : "chevron.right")
                .foregroundStyle(Color.coral).accessibilityHidden(true)
        }
        .padding(.vertical, 6).contentShape(Rectangle())
    }

    private func refreshBackups() {
        if !store.isDemo { saved = (try? store.archive.backups()) ?? [] }
    }

    private func exportBackup() {
        let item = Transfer.Item.backup(store.book)
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let url = try await Task.detached { try Transfer.write(item) }.value
                shared = ShareFile(url: url)
            } catch { store.message = L("导出失败，请检查存储空间。") }
        }
    }
}

private struct ReminderSection: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.scenePhase) private var phase
    @AppStorage("review.hour") private var hour = 19
    @AppStorage("review.minute") private var minute = 30
    @State private var enabled = false
    @State private var working = false
    @State private var error = false
    private let identifier = "daily.review"

    private var time: Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
        }, set: {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
            hour = parts.hour ?? 19
            minute = parts.minute ?? 30
            if enabled { change(true) }
        })
    }

    var body: some View {
        Section {
            Toggle("每日复习提醒", isOn: Binding(get: { enabled }, set: change))
            DatePicker("提醒时间", selection: time, displayedComponents: .hourAndMinute)
            if error {
                Text("未能设置提醒，请检查系统通知权限。").font(.footnote).foregroundStyle(Color.coral)
            }
        }
        .listRowBackground(Color.panel)
        .disabled(working || store.isDemo)
        .task(id: phase) {
            guard !store.isDemo, phase == .active, !working else { return }
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            let requests = await center.pendingNotificationRequests()
            guard !Task.isCancelled, !working else { return }
            let scheduled = requests.contains { $0.identifier == identifier }
            if settings.authorizationStatus == .denied && scheduled {
                center.removePendingNotificationRequests(withIdentifiers: [identifier])
            }
            enabled = scheduled && settings.authorizationStatus != .denied
            error = settings.authorizationStatus == .denied
        }
    }

    private func change(_ on: Bool) {
        guard !store.isDemo else { return }
        let center = UNUserNotificationCenter.current()
        error = false
        if !on {
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            enabled = false
            return
        }
        working = true
        Task {
            defer { working = false }
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    center.removePendingNotificationRequests(withIdentifiers: [identifier])
                    enabled = false
                    error = true
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = L("拍照记忆卡")
                content.body = L("今天也来翻几张卡吧。")
                content.sound = .default
                let parts = DateComponents(hour: hour, minute: minute)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: true)
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
                enabled = true
            } catch {
                center.removePendingNotificationRequests(withIdentifiers: [identifier])
                enabled = false
                self.error = true
            }
        }
    }
}

struct WidgetGuide: View {
    @EnvironmentObject private var store: StudyStore
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var back = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("锁屏与桌面都能翻卡").font(.title2.bold()).foregroundStyle(Color.forest)
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { back.toggle() }
                } label: {
                    HStack(spacing: 14) {
                        if !size.isAccessibilitySize {
                            ArtImage(.cardFan).scaledToFit().frame(width: 76, height: 72)
                                .accessibilityHidden(true)
                        }
                        Text(back ? L("树叶间洒下的阳光") : "木漏れ日")
                            .font(.title3.bold()).foregroundStyle(Color.ink)
                            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.headline).foregroundStyle(.white)
                            .frame(width: 44, height: 44).background(Color.rose, in: Circle())
                            .accessibilityHidden(true)
                    }.frame(minHeight: 70).tile()
                }
                .buttonStyle(SpringPress())
                .accessibilityHint(Text("轻点翻面"))
                feature("square.fill", "桌面小号", "待复习数和连续天数，免费使用。")
                feature("rectangle.fill", "桌面中号", "轻点翻面，选忘了或记得，进度同步到应用。")
                feature("circle.fill", "锁屏圆形", "看一眼今天还剩多少张。")
                feature("rectangle", "锁屏长条", "显示一张待复习卡，轻点翻面。")
                Text("长按主屏幕，添加小组件并搜索应用名。锁屏请长按后选自定义，再点时间下方的小组件区域。")
                    .font(.callout).foregroundStyle(.secondary).tile()
                if !store.premium {
                    Button { store.showPaywall() } label: {
                        Text("解锁高级版").font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .controlSize(.large).tint(Color.brand).foregroundStyle(.white)
                }
            }.padding(20).frame(maxWidth: 600).frame(maxWidth: .infinity)
        }
        .background { PaperBackdrop() }.navigationTitle("小组件")
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).foregroundStyle(Color.coral).frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(L(title)).font(.headline)
                Text(L(detail)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
