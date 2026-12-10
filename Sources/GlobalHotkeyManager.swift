import Carbon
import Foundation

/// 全局快捷键管理器（基于 Carbon RegisterEventHotKey，无需辅助功能权限即可全局生效）
/// - ⌥⇧R：开始 / 停止录音
/// - ⌥⇧M：录音中标记重点书签
/// - ⌥⇧H：显示 / 隐藏置顶悬浮提词条
@MainActor
final class GlobalHotkeyManager {
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef?] = []

    private static let signature: OSType = 0x4D425246 // 'MBRF'

    enum ActionID: UInt32 {
        case toggleRecord = 1
        case addBookmark = 2
        case toggleHUD = 3
    }

    func registerAll() {
        unregisterAll()

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                var hkID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard status == noErr, hkID.signature == GlobalHotkeyManager.signature else {
                    return noErr
                }
                let actionID = hkID.id
                Task { @MainActor in
                    GlobalHotkeyManager.handleAction(id: actionID)
                }
                return noErr
            },
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )

        let modifiers = UInt32(optionKey | shiftKey)
        // Virtual key codes (ANSI): R = 15, M = 46, H = 4
        registerHotKey(keyCode: 15, modifiers: modifiers, id: ActionID.toggleRecord.rawValue)
        registerHotKey(keyCode: 46, modifiers: modifiers, id: ActionID.addBookmark.rawValue)
        registerHotKey(keyCode: 4, modifiers: modifiers, id: ActionID.toggleHUD.rawValue)
    }

    func unregisterAll() {
        for ref in hotKeyRefs {
            if let r = ref { UnregisterEventHotKey(r) }
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    private func registerHotKey(keyCode: UInt32, modifiers: UInt32, id: UInt32) {
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hkID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRefs.append(ref)
        }
    }

    private static func handleAction(id: UInt32) {
        let rt = AppRuntime.shared
        switch ActionID(rawValue: id) {
        case .toggleRecord:
            rt.recorder.toggleRecording(
                vocabItems: rt.vocabStore.items,
                settings: rt.vm.settings,
                meetingContext: rt.vm.meetingContext
            )
            rt.vm.showToast(rt.recorder.isRecording ? "已开始录音 (⌥⇧R)" : "已停止录音 (⌥⇧R)")
        case .addBookmark:
            if rt.recorder.isRecording || !rt.recorder.fullTranscript.isEmpty {
                rt.recorder.addBookmark()
                rt.vm.showToast("已标记重点 [\(rt.recorder.formattedDuration)]")
            }
        case .toggleHUD:
            rt.hudController.toggle()
        case .none:
            break
        }
    }
}
