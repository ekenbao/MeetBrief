import AVFoundation
import AppKit
import SwiftUI

struct ProjectMemoryView: View {
    @EnvironmentObject var tm: ThemeManager
    @ObservedObject var vm: AppViewModel
    @ObservedObject var memoryStore: MemoryStore
    @StateObject private var ui = MemoryViewUIState()

    private var selectedProject: ProjectMemory? {
        if let id = vm.selectedMemoryProjectID,
           let found = memoryStore.projects.first(where: { $0.id == id }) {
            return found
        }
        return memoryStore.projects.first
    }

    var body: some View {
        let p = tm.p
        HSplitView {
            // Left: Project List
            VStack(spacing: 0) {
                HStack {
                    Text(tm.theme == .instrument ? "PROJECTS [\(memoryStore.projects.count)]" : "项目 (\(memoryStore.projects.count))")
                        .font(tm.theme == .instrument ? p.metaFont(10.5) : .system(size: 12, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Button {
                        ui.newProjectName = ""
                        ui.showCreateProject = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(IconChipButtonStyle())
                    .help("新建项目")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(p.bgSidebar.opacity(0.45))

                Rectangle().fill(p.border).frame(height: 0.6)

                if memoryStore.projects.isEmpty {
                    EmptyStateCard(
                        icon: "tray",
                        title: "暂无项目",
                        subtitle: "速读或会议总结后自动归档"
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(memoryStore.projects) { project in
                                let selected = selectedProject?.id == project.id
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(project.name)
                                            .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                            .foregroundStyle(selected ? p.textPrimary : p.textPrimary.opacity(0.8))
                                            .lineLimit(1)
                                        Text("\(project.entries.count) 条 · \(Self.shortDate(project.updatedAt))")
                                            .font(p.metaFont(10))
                                            .foregroundStyle(p.textMuted)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    selected ? p.accent.opacity(0.14) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                                        .strokeBorder(selected ? p.accent.opacity(0.32) : Color.clear, lineWidth: 0.6)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    withAnimation(DS.springSnappy) {
                                        vm.selectedMemoryProjectID = project.id
                                        ui.selectedEntryID = nil
                                        ui.stopAudio()
                                    }
                                }
                            }
                        }
                        .padding(10)
                    }
                }
            }
            .background(p.bgSidebar.opacity(0.3))
            .frame(minWidth: 200, idealWidth: 225, maxWidth: 260)

            // Right: Master List (1 compact row per meeting) -> Detail View on click
            if let project = selectedProject {
                if let entryID = ui.selectedEntryID,
                   let entry = project.entries.first(where: { $0.id == entryID }) {
                    entryDetailView(project: project, entry: entry)
                } else {
                    projectListView(project: project)
                }
            } else {
                EmptyStateCard(
                    icon: "tray.full",
                    title: "跨会议项目记忆",
                    subtitle: "自动建项、拆解多议题并追踪口径变化"
                )
            }
        }
        .onDisappear {
            ui.stopAudio()
        }
        .sheet(isPresented: $ui.showCreateProject) {
            VStack(alignment: .leading, spacing: 14) {
                Text("新建项目").font(p.displayFont(16, weight: .semibold))
                TextField("项目名称", text: $ui.newProjectName).textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("取消") { ui.showCreateProject = false }.buttonStyle(IconChipButtonStyle())
                    Button("创建") {
                        let pr = memoryStore.createProject(name: ui.newProjectName)
                        vm.selectedMemoryProjectID = pr.id
                        ui.selectedEntryID = nil
                        ui.showCreateProject = false
                    }
                    .buttonStyle(TactileButtonStyle(prominent: true))
                    .disabled(ui.newProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 340)
            .background(p.bgCanvas)
            .environmentObject(tm)
            .preferredColorScheme(tm.isDarkMode ? .dark : .light)
        }
        .sheet(isPresented: Binding(get: { ui.renamingProjectID != nil }, set: { if !$0 { ui.renamingProjectID = nil } })) {
            VStack(alignment: .leading, spacing: 14) {
                Text("重命名").font(p.displayFont(16, weight: .semibold))
                TextField("项目名称", text: $ui.renameText).textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("取消") { ui.renamingProjectID = nil }.buttonStyle(IconChipButtonStyle())
                    Button("保存") {
                        if let pid = ui.renamingProjectID {
                            memoryStore.renameProject(id: pid, newName: ui.renameText)
                            vm.showToast("已重命名")
                        }
                        ui.renamingProjectID = nil
                    }
                    .buttonStyle(TactileButtonStyle(prominent: true))
                    .disabled(ui.renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 340)
            .background(p.bgCanvas)
            .environmentObject(tm)
            .preferredColorScheme(tm.isDarkMode ? .dark : .light)
        }
        .sheet(isPresented: Binding(get: { ui.movingEntry != nil }, set: { if !$0 { ui.movingEntry = nil } })) {
            VStack(alignment: .leading, spacing: 14) {
                Text("移至新建项目").font(p.displayFont(16, weight: .semibold))
                TextField("新项目名称", text: $ui.moveNewProjectName).textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("取消") { ui.movingEntry = nil }.buttonStyle(IconChipButtonStyle())
                    Button("移动") {
                        if let (fromPID, entryID) = ui.movingEntry {
                            let newP = memoryStore.createProject(name: ui.moveNewProjectName)
                            memoryStore.moveEntry(entryID: entryID, from: fromPID, to: newP.id)
                            vm.selectedMemoryProjectID = newP.id
                            ui.selectedEntryID = entryID
                            vm.showToast("已移至「\(newP.name)」")
                        }
                        ui.movingEntry = nil
                    }
                    .buttonStyle(TactileButtonStyle(prominent: true))
                    .disabled(ui.moveNewProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 340)
            .background(p.bgCanvas)
            .environmentObject(tm)
            .preferredColorScheme(tm.isDarkMode ? .dark : .light)
        }
        .sheet(isPresented: Binding(get: { ui.editingEntry != nil }, set: { if !$0 { ui.editingEntry = nil } })) {
            VStack(alignment: .leading, spacing: 11) {
                Text("编辑记忆").font(p.displayFont(16, weight: .semibold))
                TextField("议题", text: $ui.editTopic).textFieldStyle(.roundedBorder)
                Text("摘要").font(.caption).foregroundStyle(p.textSecondary)
                DeepEditorBox(text: $ui.editSummary, fontSize: 13).frame(height: 80)
                TextField("变动说明（可选）", text: $ui.editChangeNote).textFieldStyle(.roundedBorder)
                Text("待跟进（每行一条）").font(.caption).foregroundStyle(p.textSecondary)
                DeepEditorBox(text: $ui.editOpenItemsText, fontSize: 12.5).frame(height: 68)
                HStack {
                    Spacer()
                    Button("取消") { ui.editingEntry = nil }.buttonStyle(IconChipButtonStyle())
                    Button("保存") {
                        if let (pid, oldEntry) = ui.editingEntry {
                            let openItems = ui.editOpenItemsText
                                .components(separatedBy: .newlines)
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }
                            memoryStore.updateEntry(
                                projectID: pid,
                                entryID: oldEntry.id,
                                topic: ui.editTopic,
                                summary: ui.editSummary,
                                changeNote: ui.editChangeNote,
                                openItems: openItems
                            )
                            vm.showToast("已保存")
                        }
                        ui.editingEntry = nil
                    }
                    .buttonStyle(TactileButtonStyle(prominent: true))
                }
            }
            .padding(20)
            .frame(width: 440)
            .background(p.bgCanvas)
            .environmentObject(tm)
            .preferredColorScheme(tm.isDarkMode ? .dark : .light)
        }
    }

    // MARK: - Compact Meeting/Doc List View (1 compact card per entry)

    private func projectListView(project: ProjectMemory) -> some View {
        let p = tm.p
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .font(p.displayFont(16, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Text("\(project.entries.count) 条记录 · 点击查看详情与原始录音")
                        .font(p.metaFont(10.5))
                        .foregroundStyle(p.textMuted)
                }
                Spacer()
                Button("重命名") {
                    ui.renameText = project.name
                    ui.renamingProjectID = project.id
                }
                .buttonStyle(IconChipButtonStyle())

                Button {
                    withAnimation(DS.springSnappy) {
                        memoryStore.deleteProject(id: project.id)
                        vm.selectedMemoryProjectID = memoryStore.projects.first?.id
                        ui.selectedEntryID = nil
                    }
                    vm.showToast("已删除")
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(IconChipButtonStyle(active: false, activeColor: p.rose))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(p.bgSidebar.opacity(0.3))

            Rectangle().fill(p.border).frame(height: 0.6)

            // v1.2 项目术语表（自动注入会议实时翻译、回复建议与纪要生成）
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "character.book.closed")
                        .font(.system(size: 11))
                        .foregroundStyle(p.accent)
                    Text("项目术语表（\(project.glossary.count)）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Text("录音前关联此项目会自动注入")
                        .font(.system(size: 10.5))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    Button(ui.showGlossaryEditor ? "收起" : "+ 管理术语") {
                        withAnimation(DS.springSnappy) {
                            ui.showGlossaryEditor.toggle()
                        }
                    }
                    .buttonStyle(IconChipButtonStyle(active: ui.showGlossaryEditor))
                }

                if !project.glossary.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(project.glossary) { item in
                                HStack(spacing: 4) {
                                    Text(item.term)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(p.accent)
                                    if !item.meaning.isEmpty {
                                        Text("· \(item.meaning)")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(p.textSecondary)
                                    }
                                    if ui.showGlossaryEditor {
                                        Button {
                                            memoryStore.removeGlossaryTerm(projectID: project.id, termID: item.id)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8.5, weight: .bold))
                                                .foregroundStyle(p.textMuted)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(p.bgInput, in: Capsule())
                                .overlay(Capsule().strokeBorder(p.border, lineWidth: 0.6))
                            }
                        }
                    }
                }

                if ui.showGlossaryEditor {
                    HStack(spacing: 6) {
                        TextField("专有名词/缩写（如 TPA、UAT）", text: $ui.glossaryTermInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.6))
                            .frame(maxWidth: 180)

                        TextField("中文释义或背景（可选）", text: $ui.glossaryMeaningInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.6))

                        Button("添加") {
                            let t = ui.glossaryTermInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !t.isEmpty else { return }
                            memoryStore.addGlossaryTerm(projectID: project.id, term: t, meaning: ui.glossaryMeaningInput)
                            ui.glossaryTermInput = ""
                            ui.glossaryMeaningInput = ""
                            vm.showToast("已加入项目术语表")
                        }
                        .buttonStyle(TactileButtonStyle(prominent: true))
                        .disabled(ui.glossaryTermInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(p.bgSidebar.opacity(0.18))

            Rectangle().fill(p.border).frame(height: 0.6)

            if project.entries.isEmpty {
                EmptyStateCard(
                    icon: "clock",
                    title: "暂无记录",
                    subtitle: "相关文档或会议将自动归入此处"
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(project.entries) { entry in
                            Button {
                                withAnimation(DS.springSnappy) {
                                    ui.selectedEntryID = entry.id
                                }
                            } label: {
                                DeepCard(padding: 12) {
                                    HStack(alignment: .center, spacing: 10) {
                                        VStack(alignment: .leading, spacing: 5) {
                                            HStack(spacing: 7) {
                                                Text(entry.topic)
                                                    .font(.system(size: 13.5, weight: .semibold))
                                                    .foregroundStyle(p.textPrimary)
                                                    .lineLimit(1)
                                                TagPill(
                                                    text: entry.sourceType,
                                                    color: entry.sourceType.contains("会") ? p.violet : p.accent
                                                )
                                                if !entry.recordingPath.isEmpty {
                                                    HStack(spacing: 3) {
                                                        Image(systemName: "waveform")
                                                            .font(.system(size: 9.5))
                                                        Text("录音")
                                                            .font(.system(size: 10, weight: .medium))
                                                    }
                                                    .foregroundStyle(p.emerald)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(p.emerald.opacity(0.12), in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                                }
                                                Spacer()
                                                Text(entry.dateLabel)
                                                    .font(p.metaFont(10))
                                                    .foregroundStyle(p.textMuted)
                                            }

                                            Text(entry.summary)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(p.textSecondary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }

                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(p.textMuted)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    // MARK: - Entry Detail View (Audio Player + Full Summary + Open Items + Full Minutes)

    private func entryDetailView(project: ProjectMemory, entry: MemoryEntry) -> some View {
        let p = tm.p
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(DS.springSnappy) {
                        ui.stopAudio()
                        ui.selectedEntryID = nil
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("返回列表")
                    }
                }
                .buttonStyle(IconChipButtonStyle())

                Text(entry.topic)
                    .font(p.displayFont(15, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)

                TagPill(
                    text: entry.sourceType,
                    color: entry.sourceType.contains("会") ? p.violet : p.accent
                )

                Spacer()

                Text(entry.dateLabel)
                    .font(p.metaFont(10.5))
                    .foregroundStyle(p.textMuted)

                Menu {
                    ForEach(memoryStore.projects.filter { $0.id != project.id }) { target in
                        Button("移至「\(target.name)」") {
                            withAnimation(DS.springSnappy) {
                                memoryStore.moveEntry(entryID: entry.id, from: project.id, to: target.id)
                                vm.selectedMemoryProjectID = target.id
                            }
                            vm.showToast("已移至「\(target.name)」")
                        }
                    }
                    if memoryStore.projects.count > 1 { Divider() }
                    Button("移至新建项目...") {
                        ui.movingEntry = (project.id, entry.id)
                        ui.moveNewProjectName = ""
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 10.5))
                        Text("改所属项目")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(p.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.65))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("修改该条会议/文档归档所属的项目")

                Button {
                    ui.editingEntry = (project.id, entry)
                    ui.editTopic = entry.topic
                    ui.editSummary = entry.summary
                    ui.editChangeNote = entry.changeNote
                    ui.editOpenItemsText = entry.openItems.joined(separator: "\n")
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(IconChipButtonStyle())

                Button {
                    withAnimation(DS.springSnappy) {
                        ui.stopAudio()
                        ui.selectedEntryID = nil
                        memoryStore.deleteEntry(entryID: entry.id, from: project.id)
                    }
                    vm.showToast("已删除")
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(IconChipButtonStyle(active: false, activeColor: p.rose))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(p.bgSidebar.opacity(0.35))

            Rectangle().fill(p.border).frame(height: 0.6)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 1. Original Audio Recording Player (支持进度拖动、书签跳转与高精度重转写)
                    if !entry.recordingPath.isEmpty {
                        let fileURL = URL(fileURLWithPath: entry.recordingPath)
                        let fileExists = FileManager.default.fileExists(atPath: entry.recordingPath)
                        let isPlayingThis = ui.playingAudioPath == entry.recordingPath && ui.isPlayingAudio
                        DeepCard(padding: 12) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    Button {
                                        if fileExists {
                                            ui.togglePlayAudio(path: entry.recordingPath)
                                        } else {
                                            vm.showToast("音频文件已被移走")
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: isPlayingThis ? "stop.fill" : "play.fill")
                                            Text(isPlayingThis ? "停止" : "播放录音")
                                        }
                                    }
                                    .buttonStyle(TactileButtonStyle(prominent: true, tint: isPlayingThis ? p.rose : p.accent))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(fileURL.lastPathComponent)
                                            .font(p.metaFont(11))
                                            .foregroundStyle(p.textPrimary)
                                            .lineLimit(1)
                                        Text(isPlayingThis ? ui.playbackTimeLabel : (fileExists ? "原始会议音频已保留" : "文件不存在"))
                                            .font(.system(size: 11))
                                            .foregroundStyle(isPlayingThis ? p.accent : p.textMuted)
                                    }

                                    Spacer()

                                    if fileExists {
                                        Button {
                                            ui.retranscribeArchivedEntry(
                                                project: project,
                                                entry: entry,
                                                settings: vm.settings,
                                                memoryStore: memoryStore,
                                                followUpStore: AppRuntime.shared.followUpStore
                                            ) { msg in
                                                vm.showToast(msg)
                                            }
                                        } label: {
                                            HStack(spacing: 4) {
                                                if ui.isRetranscribingEntry {
                                                    ProgressView().controlSize(.mini)
                                                } else {
                                                    Image(systemName: "sparkles")
                                                }
                                                Text(ui.isRetranscribingEntry ? "重转写中" : "高精度重转写")
                                            }
                                        }
                                        .buttonStyle(IconChipButtonStyle())
                                        .disabled(ui.isRetranscribingEntry)

                                        Button("在 Finder 显示") {
                                            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                                        }
                                        .buttonStyle(IconChipButtonStyle())
                                    }
                                }

                                // 播放进度条 + 橙色书签定位点
                                if isPlayingThis && ui.playbackDuration > 0 {
                                    GeometryReader { geo in
                                        let w = max(1, geo.size.width)
                                        let progress = min(1, max(0, ui.playbackCurrentTime / ui.playbackDuration))
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(p.bgInput).frame(height: 5)
                                            Capsule().fill(p.accent).frame(width: w * progress, height: 5)
                                            ForEach(entry.bookmarks) { bm in
                                                let ratio = min(1, max(0, bm.timestamp / ui.playbackDuration))
                                                Circle()
                                                    .fill(p.amber)
                                                    .frame(width: 8, height: 8)
                                                    .offset(x: max(0, min(w - 8, w * ratio - 4)))
                                                    .help("[\(bm.formattedTime)] \(bm.label)")
                                            }
                                        }
                                        .contentShape(Rectangle())
                                        .gesture(
                                            DragGesture(minimumDistance: 0)
                                                .onChanged { value in
                                                    let ratio = min(1, max(0, value.location.x / w))
                                                    ui.seek(to: ratio * ui.playbackDuration)
                                                }
                                        )
                                    }
                                    .frame(height: 12)
                                }

                                // 重点书签快捷跳转条
                                if !entry.bookmarks.isEmpty && fileExists {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(entry.bookmarks) { bm in
                                                Button {
                                                    ui.seekAndPlay(path: entry.recordingPath, to: bm.timestamp)
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        Image(systemName: "bookmark.fill")
                                                            .font(.system(size: 9))
                                                            .foregroundStyle(p.amber)
                                                        Text("[\(bm.formattedTime)]")
                                                            .font(p.metaFont(10))
                                                            .foregroundStyle(p.textPrimary)
                                                        if !bm.snippet.isEmpty {
                                                            Text(bm.snippet)
                                                                .font(.system(size: 10.5))
                                                                .foregroundStyle(p.textSecondary)
                                                                .lineLimit(1)
                                                                .frame(maxWidth: 150, alignment: .leading)
                                                        }
                                                    }
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 3)
                                                    .background(p.bgInput, in: Capsule())
                                                    .overlay(Capsule().strokeBorder(p.amber.opacity(0.45), lineWidth: 0.6))
                                                }
                                                .buttonStyle(.plain)
                                                .help("点击跳至 \(bm.formattedTime) 播放")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 2. Change Note vs History
                    if !entry.changeNote.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 12))
                                .foregroundStyle(p.amber)
                                .padding(.top, 2)
                            Text(entry.changeNote)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(p.amber)
                                .textSelection(.enabled)
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(p.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                    }

                    // 3. Summary + One-Click Markdown Export
                    CardSection(title: "核心总结", icon: "text.alignleft", tint: p.accent, indexLabel: "01") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(entry.summary)
                                .font(.system(size: 13.5))
                                .foregroundStyle(p.textPrimary)
                                .lineSpacing(4)
                                .textSelection(.enabled)

                            HStack(spacing: 8) {
                                Button {
                                    let md = MeetingMarkdownExporter.format(entry: entry, projectName: project.name)
                                    vm.copyToClipboard(md, label: "已复制 Markdown 纪要")
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "doc.on.doc")
                                        Text("复制 Markdown")
                                    }
                                }
                                .buttonStyle(IconChipButtonStyle())

                                Button {
                                    let md = MeetingMarkdownExporter.format(entry: entry, projectName: project.name)
                                    if MeetingMarkdownExporter.saveMarkdownFile(content: md, suggestedName: "\(project.name)-\(entry.topic)") {
                                        vm.showToast("已导出 Markdown 纪要")
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "square.and.arrow.up")
                                        Text("导出 .md")
                                    }
                                }
                                .buttonStyle(IconChipButtonStyle())
                            }
                        }
                    }

                    // 4. Open Items
                    if !entry.openItems.isEmpty {
                        CardSection(title: "待跟进事项", icon: "checkmark.circle", tint: p.emerald, indexLabel: "02") {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(entry.openItems.enumerated()), id: \.offset) { _, item in
                                    HStack(alignment: .top, spacing: 8) {
                                        Rectangle().fill(p.emerald).frame(width: 4, height: 4).padding(.top, 6)
                                        Text(item)
                                            .font(.system(size: 13))
                                            .foregroundStyle(p.textPrimary.opacity(0.9))
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }

                    // 5. Full Minutes (支持按句时间戳跳转回放)
                    if !entry.fullMinutes.isEmpty {
                        let hasAudioFile = !entry.recordingPath.isEmpty && FileManager.default.fileExists(atPath: entry.recordingPath)
                        let lines = entry.fullMinutes.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                        DeepCard {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(tm.theme == .instrument ? "[03] FULL MINUTES" : "完整会议纪要")
                                        .font(.system(size: 11.5, weight: .semibold, design: tm.theme == .instrument ? .monospaced : .default))
                                        .tracking(0.8)
                                        .foregroundStyle(tm.theme == .nocturne ? p.accent : p.textSecondary)
                                    Spacer()
                                    Button("复制纪要") {
                                        vm.copyToClipboard(entry.fullMinutes, label: "已复制纪要")
                                    }
                                    .buttonStyle(IconChipButtonStyle())
                                }
                                Rectangle().fill(p.border).frame(height: 0.6)
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                        if hasAudioFile, let sec = Self.parseLeadingTimestamp(in: line) {
                                            HStack(alignment: .top, spacing: 6) {
                                                Button {
                                                    ui.seekAndPlay(path: entry.recordingPath, to: sec)
                                                } label: {
                                                    Image(systemName: "play.circle.fill")
                                                        .font(.system(size: 12))
                                                        .foregroundStyle(p.accent)
                                                        .padding(.top, 2)
                                                }
                                                .buttonStyle(.plain)
                                                .help("从此处开始回放录音")

                                                Text(line)
                                                    .font(.system(size: 13))
                                                    .foregroundStyle(p.textPrimary.opacity(0.9))
                                                    .lineSpacing(4)
                                                    .textSelection(.enabled)
                                            }
                                        } else {
                                            Text(line)
                                                .font(.system(size: 13))
                                                .foregroundStyle(p.textPrimary.opacity(0.9))
                                                .lineSpacing(4)
                                                .textSelection(.enabled)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private static func parseLeadingTimestamp(in line: String) -> TimeInterval? {
        let pattern = #"\[(\d{1,2}):(\d{2})(?::(\d{2}))?\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else {
            return nil
        }
        let ns = line as NSString
        if match.range(at: 3).location != NSNotFound {
            let h = Int(ns.substring(with: match.range(at: 1))) ?? 0
            let m = Int(ns.substring(with: match.range(at: 2))) ?? 0
            let s = Int(ns.substring(with: match.range(at: 3))) ?? 0
            return TimeInterval(h * 3600 + m * 60 + s)
        } else {
            let m = Int(ns.substring(with: match.range(at: 1))) ?? 0
            let s = Int(ns.substring(with: match.range(at: 2))) ?? 0
            return TimeInterval(m * 60 + s)
        }
    }

    private static func shortDate(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        return fmt.string(from: date)
    }
}

@MainActor
final class MemoryViewUIState: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var selectedEntryID: UUID?
    @Published var showCreateProject: Bool = false
    @Published var newProjectName: String = ""
    @Published var renamingProjectID: UUID?
    @Published var renameText: String = ""
    @Published var movingEntry: (UUID, UUID)?
    @Published var moveNewProjectName: String = ""
    @Published var editingEntry: (UUID, MemoryEntry)?
    @Published var editTopic: String = ""
    @Published var editSummary: String = ""
    @Published var editChangeNote: String = ""
    @Published var editOpenItemsText: String = ""

    // v1.2 Glossary & High-Accuracy Re-transcription
    @Published var showGlossaryEditor: Bool = false
    @Published var glossaryTermInput: String = ""
    @Published var glossaryMeaningInput: String = ""
    @Published var isRetranscribingEntry: Bool = false

    @Published var playingAudioPath: String?
    @Published var isPlayingAudio: Bool = false
    @Published var playbackTimeLabel: String = "00:00"
    @Published var playbackCurrentTime: TimeInterval = 0
    @Published var playbackDuration: TimeInterval = 0

    private var player: AVAudioPlayer?
    private var playbackTimer: Timer?

    func togglePlayAudio(path: String) {
        if playingAudioPath == path && isPlayingAudio {
            stopAudio()
            return
        }
        seekAndPlay(path: path, to: 0)
    }

    func seekAndPlay(path: String, to timestamp: TimeInterval) {
        if playingAudioPath != path || player == nil {
            stopAudio()
            let url = URL(fileURLWithPath: path)
            guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
            p.delegate = self
            p.prepareToPlay()
            self.player = p
            self.playingAudioPath = path
            self.playbackDuration = p.duration
            playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.updateTimeLabel()
                }
            }
        }
        guard let p = player else { return }
        let clamped = max(0, min(timestamp, max(0, p.duration - 0.1)))
        p.currentTime = clamped
        p.play()
        isPlayingAudio = true
        updateTimeLabel()
    }

    func seek(to timestamp: TimeInterval) {
        guard let p = player else { return }
        p.currentTime = max(0, min(timestamp, max(0, p.duration - 0.1)))
        updateTimeLabel()
    }

    func stopAudio() {
        playbackTimer?.invalidate()
        playbackTimer = nil
        player?.stop()
        player = nil
        isPlayingAudio = false
        playingAudioPath = nil
        playbackCurrentTime = 0
        playbackDuration = 0
        playbackTimeLabel = "00:00"
    }

    func retranscribeArchivedEntry(
        project: ProjectMemory,
        entry: MemoryEntry,
        settings: AISettings,
        memoryStore: MemoryStore,
        followUpStore: FollowUpStore,
        onComplete: @escaping (String) -> Void
    ) {
        let url = URL(fileURLWithPath: entry.recordingPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            onComplete("音频文件不存在")
            return
        }
        isRetranscribingEntry = true
        let projCtx = memoryStore.projectContextPrompt(projectID: project.id, followUpItems: followUpStore.items)
        Task { [weak self] in
            do {
                let text = try await AIService.transcribeAudioHighAccuracy(
                    fileURL: url,
                    existingTranscript: entry.fullMinutes,
                    projectContext: projCtx,
                    settings: settings
                )
                await MainActor.run {
                    self?.isRetranscribingEntry = false
                    memoryStore.updateEntryMinutes(projectID: project.id, entryID: entry.id, fullMinutes: text)
                    onComplete("已完成高精度重转写并更新纪要")
                }
            } catch {
                await MainActor.run {
                    self?.isRetranscribingEntry = false
                    onComplete(error.localizedDescription)
                }
            }
        }
    }

    private func updateTimeLabel() {
        guard let p = player else { return }
        playbackCurrentTime = p.currentTime
        playbackDuration = p.duration
        let cur = Int(p.currentTime)
        let tot = Int(p.duration)
        playbackTimeLabel = String(format: "%02d:%02d / %02d:%02d", cur / 60, cur % 60, tot / 60, tot % 60)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.stopAudio()
        }
    }
}
