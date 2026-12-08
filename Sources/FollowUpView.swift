import SwiftUI

enum FollowUpFilter: String, CaseIterable, Identifiable {
    case pending = "待跟进"
    case reminded = "已设提醒"
    case completed = "已完成"

    var id: String { rawValue }
}

struct FollowUpView: View {
    @EnvironmentObject var tm: ThemeManager
    @ObservedObject var vm: AppViewModel
    @ObservedObject var followUpStore: FollowUpStore
    @ObservedObject var memoryStore: MemoryStore
    @StateObject private var ui = FollowUpUIState()

    private var filteredItems: [FollowUpItem] {
        switch ui.filter {
        case .pending:
            return followUpStore.items.filter { !$0.isCompleted }
        case .reminded:
            return followUpStore.items.filter { !$0.isCompleted && $0.remindEnabled && $0.dueDate != nil }
        case .completed:
            return followUpStore.items.filter { $0.isCompleted }
        }
    }

    var body: some View {
        let p = tm.p
        VStack(spacing: 0) {
            // Top Controls
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    ForEach(FollowUpFilter.allCases) { f in
                        let active = ui.filter == f
                        Button {
                            withAnimation(DS.springSnappy) { ui.filter = f }
                        } label: {
                            Text(f.rawValue)
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium, design: tm.theme == .instrument ? .monospaced : .default))
                                .foregroundStyle(active ? p.accent : p.textSecondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(active ? p.bgElevated : Color.clear, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius + 1, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: p.smallRadius + 1, style: .continuous).strokeBorder(p.border, lineWidth: 0.6))

                Spacer()

                Text("\(followUpStore.pendingCount) 项待处理")
                    .font(p.metaFont(10.5))
                    .foregroundStyle(p.textMuted)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(p.bgSidebar.opacity(0.35))

            EtchedDivider()

            // Quick Add Bar
            HStack(spacing: 8) {
                TextField("添加新的待跟进事项，回车即可创建...", text: $ui.quickInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.7))
                    .onSubmit { addQuickItem() }

                Button {
                    addQuickItem()
                } label: {
                    Label("新建", systemImage: "plus")
                }
                .buttonStyle(TactileButtonStyle(prominent: true))
                .disabled(ui.quickInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            // List
            if filteredItems.isEmpty {
                EmptyStateCard(
                    icon: ui.filter == .completed ? "checkmark.circle" : "bell.badge",
                    title: ui.filter == .completed ? "还没有已完成事项" : "暂无待跟进事项",
                    subtitle: "速读文档或会议归档的行动项会自动汇集到这里，支持设置系统通知提醒"
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredItems) { item in
                            followUpRow(item: item)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
                }
            }
        }
        .sheet(isPresented: Binding(get: { ui.remindingItem != nil }, set: { if !$0 { ui.remindingItem = nil } })) {
            if let item = ui.remindingItem {
                reminderSheet(for: item)
            }
        }
    }

    private func addQuickItem() {
        let title = ui.quickInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        withAnimation(DS.springSnappy) {
            followUpStore.add(title: title, projectName: "手动新建", sourceLabel: "手动")
            ui.quickInput = ""
        }
        vm.showToast("已加入待跟进")
    }

    private func followUpRow(item: FollowUpItem) -> some View {
        let p = tm.p
        let isOverdue: Bool = {
            guard !item.isCompleted, let d = item.dueDate else { return false }
            return d < Date()
        }()

        return DeepCard(padding: 12) {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    withAnimation(DS.springSnappy) {
                        followUpStore.toggleComplete(id: item.id)
                    }
                } label: {
                    Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(item.isCompleted ? p.emerald : p.textMuted)
                }
                .buttonStyle(.plain)
                .padding(.top, 1)

                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(item.isCompleted ? p.textMuted : p.textPrimary)
                        .strikethrough(item.isCompleted)
                        .textSelection(.enabled)

                    HStack(spacing: 7) {
                        TagPill(
                            text: item.sourceLabel,
                            color: item.sourceLabel.contains("会") ? p.violet : (item.sourceLabel.contains("速") ? p.accent : p.cyan)
                        )
                        if !item.projectName.isEmpty {
                            Text(item.projectName)
                                .font(.system(size: 11))
                                .foregroundStyle(p.textSecondary)
                                .lineLimit(1)
                        }
                        if let due = item.dueDate, item.remindEnabled {
                            HStack(spacing: 3) {
                                Image(systemName: "bell.fill")
                                    .font(.system(size: 9.5))
                                Text(Self.formatDue(due))
                                    .font(p.metaFont(10))
                            }
                            .foregroundStyle(isOverdue ? p.rose : p.amber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((isOverdue ? p.rose : p.amber).opacity(0.12), in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                        }
                    }
                }

                Spacer()

                HStack(spacing: 5) {
                    if !item.isCompleted {
                        Button {
                            ui.remindingItem = item
                            ui.pickerDate = item.dueDate ?? Date().addingTimeInterval(1800)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: (item.remindEnabled && item.dueDate != nil) ? "bell.fill" : "bell")
                                Text((item.remindEnabled && item.dueDate != nil) ? "改提醒" : "提醒")
                                    .font(.system(size: 10.5))
                            }
                        }
                        .buttonStyle(IconChipButtonStyle(active: item.remindEnabled && item.dueDate != nil, activeColor: p.amber))
                    }

                    Button {
                        withAnimation(DS.springSnappy) {
                            followUpStore.delete(id: item.id)
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(IconChipButtonStyle(active: false, activeColor: p.rose))
                }
            }
        }
    }

    private func reminderSheet(for item: FollowUpItem) -> some View {
        let p = tm.p
        return VStack(alignment: .leading, spacing: 14) {
            Text("设置通知提醒")
                .font(p.displayFont(16, weight: .semibold))

            Text(item.title)
                .font(.system(size: 12.5))
                .foregroundStyle(p.textSecondary)
                .lineLimit(2)

            HStack(spacing: 6) {
                Button("30 分钟后") {
                    applyReminder(for: item, date: Date().addingTimeInterval(30 * 60))
                }
                .buttonStyle(IconChipButtonStyle())

                Button("今天 17:30") {
                    applyReminder(for: item, date: Self.todayAt(hour: 17, minute: 30))
                }
                .buttonStyle(IconChipButtonStyle())

                Button("明天 10:00") {
                    applyReminder(for: item, date: Self.tomorrowAt(hour: 10, minute: 0))
                }
                .buttonStyle(IconChipButtonStyle())
            }

            DatePicker("自定义时间", selection: $ui.pickerDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.compact)
                .font(.system(size: 12.5))

            HStack {
                if item.remindEnabled && item.dueDate != nil {
                    Button("关闭提醒") {
                        followUpStore.updateReminder(id: item.id, dueDate: nil, remindEnabled: false)
                        ui.remindingItem = nil
                        vm.showToast("已关闭提醒")
                    }
                    .buttonStyle(IconChipButtonStyle(active: false, activeColor: p.rose))
                }
                Spacer()
                Button("取消") { ui.remindingItem = nil }
                    .buttonStyle(IconChipButtonStyle())
                Button("保存提醒") {
                    applyReminder(for: item, date: ui.pickerDate)
                }
                .buttonStyle(TactileButtonStyle(prominent: true))
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(p.bgCanvas)
        .environmentObject(tm)
        .preferredColorScheme(tm.isDarkMode ? .dark : .light)
    }

    private func applyReminder(for item: FollowUpItem, date: Date) {
        followUpStore.updateReminder(id: item.id, dueDate: date, remindEnabled: true)
        ui.remindingItem = nil
        vm.showToast("已设提醒：\(Self.formatDue(date))")
    }

    private static func formatDue(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        return fmt.string(from: date)
    }

    private static func todayAt(hour: Int, minute: Int) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: Date())
        comps.hour = hour
        comps.minute = minute
        let target = cal.date(from: comps) ?? Date().addingTimeInterval(3600)
        return target > Date() ? target : target.addingTimeInterval(86400)
    }

    private static func tomorrowAt(hour: Int, minute: Int) -> Date {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) ?? Date().addingTimeInterval(86400)
        var comps = cal.dateComponents([.year, .month, .day], from: tomorrow)
        comps.hour = hour
        comps.minute = minute
        return cal.date(from: comps) ?? tomorrow
    }
}

@MainActor
final class FollowUpUIState: ObservableObject {
    @Published var filter: FollowUpFilter = .pending
    @Published var quickInput: String = ""
    @Published var remindingItem: FollowUpItem?
    @Published var pickerDate: Date = Date().addingTimeInterval(1800)
}
