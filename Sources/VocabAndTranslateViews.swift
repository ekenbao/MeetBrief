import AppKit
import SwiftUI

// MARK: - Quick Translate (翻译)

struct QuickTranslateView: View {
    @EnvironmentObject var tm: ThemeManager
    @ObservedObject var vm: AppViewModel
    @ObservedObject var vocabStore: VocabStore
    @ObservedObject var speech: SpeechHelper

    private let directions = ["自动", "英→中", "中→英"]

    var body: some View {
        let p = tm.p
        HSplitView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(tm.theme == .instrument ? "01 // INPUT" : "中英互译")
                        .font(tm.theme == .instrument ? p.metaFont(10.5) : .system(size: 12, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    HStack(spacing: 2) {
                        ForEach(directions, id: \.self) { dir in
                            let active = vm.translateDirection == dir
                            Button {
                                withAnimation(DS.springSnappy) { vm.translateDirection = dir }
                            } label: {
                                Text(dir)
                                    .font(.system(size: 11, weight: active ? .semibold : .medium, design: tm.theme == .instrument ? .monospaced : .default))
                                    .foregroundStyle(active ? p.accent : p.textSecondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(active ? p.bgElevated : Color.clear, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius + 1, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: p.smallRadius + 1, style: .continuous).strokeBorder(p.border, lineWidth: 0.6))
                }

                DeepEditorBox(text: $vm.translateInput, placeholder: "输入单词、短语或句子...", fontSize: 14.5)

                HStack {
                    Button("粘贴") {
                        if let str = NSPasteboard.general.string(forType: .string), !str.isEmpty {
                            vm.translateInput = str
                        }
                    }
                    .buttonStyle(IconChipButtonStyle())

                    Button("清空") {
                        withAnimation(DS.springSnappy) {
                            vm.translateInput = ""
                            vm.translateResult = nil
                        }
                    }
                    .buttonStyle(IconChipButtonStyle())

                    Spacer()

                    Button {
                        vm.runQuickTranslate(vocabStore: vocabStore)
                    } label: {
                        HStack(spacing: 5) {
                            if vm.isTranslating {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.left.arrow.right")
                            }
                            Text(vm.isTranslating ? "翻译中" : "翻译 ⌘↵")
                        }
                    }
                    .buttonStyle(TactileButtonStyle(prominent: true))
                    .disabled(vm.isTranslating || vm.translateInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.return, modifiers: [.command])
                }
            }
            .padding(16)
            .frame(minWidth: 295, idealWidth: 350)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error = vm.translateError {
                        DeepCard(padding: 12) {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(p.amber)
                                Text(error).font(.caption)
                            }
                        }
                    }

                    if let res = vm.translateResult {
                        DeepCard(padding: 16) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    TagPill(text: res.direction)
                                    if vm.lastLookupCount >= 2 {
                                        TagPill(text: "×\(vm.lastLookupCount) 已入库", color: p.amber)
                                    }
                                    Spacer()
                                    if !res.englishTerm.isEmpty {
                                        SpeakButton(
                                            text: res.englishTerm,
                                            engine: vm.settings.ttsEngine,
                                            voice: vm.settings.ttsVoice,
                                            rate: vm.settings.ttsRate,
                                            speech: speech,
                                            showLabel: true
                                        )
                                    }
                                    Button { vm.copyToClipboard(res.translatedText) } label: {
                                        Image(systemName: "doc.on.doc")
                                    }
                                    .buttonStyle(IconChipButtonStyle())
                                }

                                Text(res.translatedText)
                                    .font(res.direction.contains("中译英") ? p.termFont(17, weight: .medium) : .system(size: 16.5, weight: .medium))
                                    .foregroundStyle(p.textPrimary)
                                    .lineSpacing(5)
                                    .textSelection(.enabled)

                                if !res.englishTerm.isEmpty && res.englishTerm != res.translatedText {
                                    HStack(spacing: 7) {
                                        Text(res.englishTerm)
                                            .font(p.termFont(14, weight: .semibold))
                                            .foregroundStyle(p.accent)
                                        if !res.phonetic.isEmpty {
                                            Text(res.phonetic)
                                                .font(p.metaFont(11))
                                                .foregroundStyle(p.textMuted)
                                        }
                                    }
                                } else if !res.phonetic.isEmpty {
                                    Text(res.phonetic)
                                        .font(p.metaFont(11))
                                        .foregroundStyle(p.textMuted)
                                }

                                if !res.usageNote.isEmpty {
                                    Text(res.usageNote)
                                        .font(.system(size: 12))
                                        .foregroundStyle(p.textSecondary)
                                }

                                if !res.example.isEmpty {
                                    HStack {
                                        Text(res.example)
                                            .font(p.termFont(13, weight: .regular))
                                            .foregroundStyle(p.textPrimary.opacity(0.86))
                                            .textSelection(.enabled)
                                        Spacer()
                                        SpeakButton(
                                            text: res.example,
                                            engine: vm.settings.ttsEngine,
                                            voice: vm.settings.ttsVoice,
                                            rate: vm.settings.ttsRate,
                                            speech: speech
                                        )
                                    }
                                    .padding(10)
                                    .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                }

                                let candidateTerm = res.englishTerm.isEmpty ? vm.translateInput.trimmingCharacters(in: .whitespacesAndNewlines) : res.englishTerm
                                let saved = vocabStore.contains(term: candidateTerm)
                                HStack {
                                    Spacer()
                                    Button {
                                        let meaning = res.direction.contains("中译英")
                                            ? vm.translateInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                            : res.translatedText
                                        let item = VocabItem(
                                            term: candidateTerm,
                                            phonetic: res.phonetic,
                                            plainMeaning: meaning,
                                            example: res.example,
                                            sourceTag: "查词",
                                            lookupCount: max(1, vm.lastLookupCount),
                                            isFrequent: vm.lastLookupCount >= 2
                                        )
                                        vocabStore.add(item)
                                        vm.showToast("已收录词库")
                                    } label: {
                                        Label(saved ? "已收录" : "加入词库", systemImage: saved ? "bookmark.fill" : "bookmark")
                                    }
                                    .buttonStyle(TactileButtonStyle(prominent: !saved))
                                    .disabled(saved || candidateTerm.isEmpty)
                                }
                            }
                        }
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 5)), removal: .opacity))
                    } else {
                        EmptyStateCard(
                            icon: "arrow.left.arrow.right",
                            title: "输入词句，⌘↵ 即刻互译",
                            subtitle: "重复查词自动收录至词库"
                        )
                    }
                }
                .padding(16)
            }
            .frame(minWidth: 350)
        }
    }
}

// MARK: - Vocab (词库)

enum VocabFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case frequent = "高频"
    case hkWorkplace = "香港职场"
    case custom = "自建"
    case mastered = "已熟悉"

    var id: String { rawValue }
}

struct VocabView: View {
    @EnvironmentObject var tm: ThemeManager
    @ObservedObject var vm: AppViewModel
    @ObservedObject var vocabStore: VocabStore
    @ObservedObject var speech: SpeechHelper

    private var filtered: [VocabItem] {
        let base: [VocabItem]
        switch vm.vocabFilter {
        case .all:
            base = vocabStore.items
        case .frequent:
            base = vocabStore.items.filter { ($0.isFrequent || $0.lookupCount >= 2) && !$0.isMastered }
        case .hkWorkplace:
            base = vocabStore.items.filter { $0.sourceTag == "香港职场" }
        case .custom:
            base = vocabStore.items.filter { $0.sourceTag != "香港职场" }
        case .mastered:
            base = vocabStore.items.filter { $0.isMastered }
        }

        let q = vm.vocabSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.term.lowercased().contains(q)
                || $0.plainMeaning.lowercased().contains(q)
                || $0.example.lowercased().contains(q)
        }
    }

    var body: some View {
        let p = tm.p
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.textMuted)
                    TextField("搜索词条...", text: $vm.vocabSearchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                    if !vm.vocabSearchText.isEmpty {
                        Button { vm.vocabSearchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(p.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.7))

                Button { vm.showAddVocabSheet = true } label: {
                    Label("生词", systemImage: "plus")
                }
                .buttonStyle(TactileButtonStyle(prominent: true))

                Button { vm.showDrillSheet = true } label: {
                    Label("闪卡训练", systemImage: "rectangle.stack")
                }
                .buttonStyle(TactileButtonStyle())
                .disabled(filtered.isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .background(p.bgSidebar.opacity(0.45))

            HStack(spacing: 6) {
                ForEach(VocabFilter.allCases) { f in
                    let selected = vm.vocabFilter == f
                    Button {
                        withAnimation(DS.springSnappy) { vm.vocabFilter = f }
                    } label: {
                        Text(f.rawValue)
                            .font(.system(size: 11, weight: selected ? .semibold : .medium, design: tm.theme == .instrument ? .monospaced : .default))
                            .padding(.horizontal, 9.5)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: tm.theme == .instrument ? 3 : 99, style: .continuous)
                                    .fill(selected ? p.accent.opacity(0.16) : Color.white.opacity(0.03))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: tm.theme == .instrument ? 3 : 99, style: .continuous)
                                    .strokeBorder(selected ? p.accent.opacity(0.4) : p.border, lineWidth: 0.6)
                            )
                            .foregroundStyle(selected ? p.accent : p.textSecondary)
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Text("\(filtered.count) / \(vocabStore.items.count)")
                    .font(p.metaFont(10.5))
                    .foregroundStyle(p.textMuted)

                Button("重置默认") {
                    vocabStore.restoreHKDefaults()
                    vm.showToast("已补全默认词")
                }
                .buttonStyle(IconChipButtonStyle())
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
            .background(p.bgSidebar.opacity(0.45))

            Rectangle().fill(p.border).frame(height: 0.6)

            if filtered.isEmpty {
                EmptyStateCard(
                    icon: "book.closed",
                    title: "暂无词条",
                    subtitle: "点右上角「+ 生词」录入，或通过查词自动收录"
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered) { item in
                            DeepCard(padding: 12) {
                                HStack(alignment: .top, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 7) {
                                            Text(item.term)
                                                .font(p.termFont(15, weight: .semibold))
                                                .foregroundStyle(p.textPrimary)
                                                .textSelection(.enabled)
                                            if !item.phonetic.isEmpty {
                                                Text(item.phonetic)
                                                    .font(p.metaFont(10.5))
                                                    .foregroundStyle(p.textMuted)
                                            }
                                            TagPill(text: item.sourceTag, color: tagColor(item.sourceTag, p: p))
                                            if item.lookupCount >= 2 {
                                                TagPill(text: "×\(item.lookupCount)", color: p.amber)
                                            }
                                        }

                                        Text(item.plainMeaning)
                                            .font(.system(size: 13))
                                            .foregroundStyle(p.textPrimary.opacity(0.86))
                                            .textSelection(.enabled)

                                        if !item.example.isEmpty {
                                            Text(item.example)
                                                .font(p.termFont(12, weight: .regular))
                                                .foregroundStyle(p.textSecondary)
                                                .textSelection(.enabled)
                                        }
                                    }

                                    Spacer()

                                    HStack(spacing: 5) {
                                        Button {
                                            withAnimation(DS.springSnappy) { vocabStore.toggleMastered(id: item.id) }
                                        } label: {
                                            Image(systemName: item.isMastered ? "checkmark.circle.fill" : "checkmark.circle")
                                        }
                                        .buttonStyle(IconChipButtonStyle(active: item.isMastered, activeColor: p.emerald))
                                        .help(item.isMastered ? "取消已熟悉" : "标为已熟悉")

                                        Button {
                                            withAnimation(DS.springSnappy) { vocabStore.toggleFrequent(id: item.id) }
                                        } label: {
                                            Image(systemName: item.isFrequent ? "star.fill" : "star")
                                        }
                                        .buttonStyle(IconChipButtonStyle(active: item.isFrequent, activeColor: p.amber))
                                        .help("标为高频")

                                        SpeakButton(
                                            text: item.term,
                                            engine: vm.settings.ttsEngine,
                                            voice: vm.settings.ttsVoice,
                                            rate: vm.settings.ttsRate,
                                            speech: speech
                                        )

                                        Button { vm.copyToClipboard(item.term) } label: {
                                            Image(systemName: "doc.on.doc")
                                        }
                                        .buttonStyle(IconChipButtonStyle())

                                        Button {
                                            withAnimation(DS.springSnappy) { vocabStore.remove(id: item.id) }
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .buttonStyle(IconChipButtonStyle(active: false, activeColor: p.rose))
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .sheet(isPresented: $vm.showAddVocabSheet) {
            AddVocabSheet(vm: vm, vocabStore: vocabStore)
                .environmentObject(tm)
                .preferredColorScheme(tm.isDarkMode ? .dark : .light)
        }
        .sheet(isPresented: $vm.showDrillSheet) {
            FlashcardDrillSheet(items: filtered, vm: vm, vocabStore: vocabStore, speech: speech)
                .environmentObject(tm)
                .preferredColorScheme(tm.isDarkMode ? .dark : .light)
        }
    }

    private func tagColor(_ tag: String, p: ThemePalette) -> Color {
        switch tag {
        case "香港职场": return p.accent
        case "常查高频": return p.amber
        case "自建生词": return p.violet
        default: return p.cyan
        }
    }
}

// MARK: - Add Custom Vocab Sheet

struct AddVocabSheet: View {
    @EnvironmentObject var tm: ThemeManager
    @ObservedObject var vm: AppViewModel
    @ObservedObject var vocabStore: VocabStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var form = AddVocabFormState()

    var body: some View {
        let p = tm.p
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("添加生词").font(p.displayFont(16, weight: .semibold))
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(IconChipButtonStyle())
            }

            Form {
                TextField("英文词 / 句", text: $form.term)
                TextField("中文释义", text: $form.meaning)
                TextField("音标（可选）", text: $form.phonetic)
                TextField("例句（可选）", text: $form.example)
                Toggle("标为高频", isOn: $form.isFrequent)
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            HStack {
                Spacer()
                Button("保存") {
                    let item = VocabItem(
                        term: form.term.trimmingCharacters(in: .whitespacesAndNewlines),
                        phonetic: form.phonetic.trimmingCharacters(in: .whitespacesAndNewlines),
                        plainMeaning: form.meaning.trimmingCharacters(in: .whitespacesAndNewlines),
                        example: form.example.trimmingCharacters(in: .whitespacesAndNewlines),
                        sourceTag: "自建生词",
                        lookupCount: 1,
                        isFrequent: form.isFrequent
                    )
                    vocabStore.add(item)
                    vm.showToast("已添加")
                    dismiss()
                }
                .buttonStyle(TactileButtonStyle(prominent: true))
                .disabled(
                    form.term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || form.meaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(p.bgCanvas)
    }
}

@MainActor
final class AddVocabFormState: ObservableObject {
    @Published var term: String = ""
    @Published var meaning: String = ""
    @Published var phonetic: String = ""
    @Published var example: String = ""
    @Published var isFrequent: Bool = true
}

// MARK: - Flashcard Drill Sheet

@MainActor
final class DrillSessionState: ObservableObject {
    @Published var queue: [VocabItem] = []
    @Published var currentIndex: Int = 0
    @Published var revealed: Bool = false
    @Published var masteredCount: Int = 0

    func start(with items: [VocabItem]) {
        self.queue = items.shuffled()
        self.currentIndex = 0
        self.revealed = false
        self.masteredCount = 0
    }

    var currentItem: VocabItem? {
        guard currentIndex < queue.count else { return nil }
        return queue[currentIndex]
    }

    func markMastered() {
        masteredCount += 1
        currentIndex += 1
        revealed = false
    }

    func reviewAgain() {
        if let item = currentItem { queue.append(item) }
        currentIndex += 1
        revealed = false
    }
}

struct FlashcardDrillSheet: View {
    @EnvironmentObject var tm: ThemeManager
    let items: [VocabItem]
    @ObservedObject var vm: AppViewModel
    @ObservedObject var vocabStore: VocabStore
    @ObservedObject var speech: SpeechHelper
    @Environment(\.dismiss) private var dismiss
    @StateObject private var drill = DrillSessionState()

    var body: some View {
        let p = tm.p
        VStack(spacing: 16) {
            HStack {
                Text("闪卡训练").font(p.displayFont(16, weight: .semibold))
                Spacer()
                Text("已熟 \(drill.masteredCount) · 剩余 \(max(0, drill.queue.count - drill.currentIndex))")
                    .font(p.metaFont(11))
                    .foregroundStyle(p.textSecondary)
                Button("结束") { dismiss() }.buttonStyle(IconChipButtonStyle())
            }

            Rectangle().fill(p.border).frame(height: 0.6)

            if let item = drill.currentItem {
                VStack(spacing: 16) {
                    Spacer()

                    TagPill(text: item.sourceTag)

                    Text(item.term)
                        .font(p.termFont(26, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)

                    if !item.phonetic.isEmpty {
                        Text(item.phonetic)
                            .font(p.metaFont(12))
                            .foregroundStyle(p.textMuted)
                    }

                    SpeakButton(
                        text: item.term,
                        engine: vm.settings.ttsEngine,
                        voice: vm.settings.ttsVoice,
                        rate: vm.settings.ttsRate,
                        speech: speech,
                        showLabel: true
                    )

                    if drill.revealed {
                        DeepCard(padding: 14) {
                            VStack(spacing: 6) {
                                Text(item.plainMeaning)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(p.textPrimary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                if !item.example.isEmpty {
                                    Text(item.example)
                                        .font(p.termFont(12, weight: .regular))
                                        .foregroundStyle(p.textSecondary)
                                        .multilineTextAlignment(.center)
                                }
                            }
                        }
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.96)),
                            removal: .opacity
                        ))
                    } else {
                        Button("查看释义") {
                            withAnimation(DS.springFluid) { drill.revealed = true }
                        }
                        .buttonStyle(TactileButtonStyle(prominent: true))
                    }

                    Spacer()

                    if drill.revealed {
                        HStack(spacing: 12) {
                            Button("稍后再练") {
                                withAnimation(DS.springFluid) { drill.reviewAgain() }
                            }
                            .buttonStyle(TactileButtonStyle())

                            Button("已熟悉") {
                                vocabStore.markMastered(id: item.id)
                                withAnimation(DS.springFluid) { drill.markMastered() }
                            }
                            .buttonStyle(TactileButtonStyle(prominent: true, tint: p.emerald))
                        }
                    }
                }
                .padding(.horizontal, 16)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(p.emerald)
                    Text("本轮完成（\(drill.masteredCount) 词）")
                        .font(p.displayFont(16, weight: .semibold))
                    HStack(spacing: 10) {
                        Button("再来一轮") {
                            withAnimation(DS.springFluid) { drill.start(with: items) }
                        }
                        .buttonStyle(TactileButtonStyle())
                        Button("完成") { dismiss() }
                            .buttonStyle(TactileButtonStyle(prominent: true))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
        .frame(width: 480, height: 390)
        .background(p.bgCanvas)
        .onAppear {
            if drill.queue.isEmpty { drill.start(with: items) }
        }
    }
}
