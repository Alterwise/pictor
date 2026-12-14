import AppKit
import Carbon.HIToolbox
import PictorCore

/// 用 Carbon 的 RegisterEventHotKey 注册全局快捷键。这个接口不需要额外权限，按下时不会把按键传给前台 App。
@MainActor
final class HotkeyCenter {
    private var refs: [EventHotKeyRef] = []
    private var ownersByID: [UInt32: HotkeyAction] = [:]
    private var handlerInstalled = false
    private var bindings: [HotkeyAction: KeyCombo] = [:]
    /// 暂停快捷键的原因。有任何一个原因就暂停。
    enum SuspendReason: Hashable {
        /// 在设置里录新快捷键。
        case recording
        /// 截图、录屏进行中（遮罩里有自己的按键）。
        case capturing
        /// 还没有录屏权限，注册了也用不了，先不占别的 App 的键。
        case noPermission
        /// 用户在菜单里暂停了快捷键。
        case paused
    }
    private var suspendReasons: Set<SuspendReason> = []
    var isSuspended: Bool { !suspendReasons.isEmpty }

    var onAction: ((HotkeyAction) -> Void)?

    /// 注册的组合键里，有哪些被系统拒绝了（一般是被别的 App 用 Carbon 独占了）。
    private(set) var failed: [HotkeyAction] = []
    /// 现在注册着的功能（调试入口核对用）。
    var registered: [HotkeyAction] { Array(ownersByID.values) }

    func register(_ bindings: [HotkeyAction: KeyCombo]) {
        self.bindings = bindings
        guard !isSuspended else { return }
        apply()
    }

    /// 因为某个原因暂停或恢复全部快捷键。
    func setSuspended(_ suspended: Bool, for reason: SuspendReason) {
        let wasSuspended = isSuspended
        if suspended { suspendReasons.insert(reason) } else { suspendReasons.remove(reason) }
        guard wasSuspended != isSuspended else { return }
        if isSuspended { unregisterAll() } else { apply() }
    }

    private func apply() {
        installHandlerIfNeeded()
        unregisterAll()
        failed = []
        for (index, (owner, combo)) in bindings.enumerated() {
            let id = UInt32(index + 1)
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x5043_5452), id: id) // 'PCTR'
            let status = RegisterEventHotKey(UInt32(combo.keyCode), carbonModifiers(combo.modifiers),
                                             hotKeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                ownersByID[id] = owner
            } else {
                failed.append(owner)
            }
        }
    }

    private func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        ownersByID = [:]
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let center = Unmanaged<HotkeyCenter>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                if let owner = center.ownersByID[hotKeyID.id] {
                    center.onAction?(owner)
                }
            }
            return noErr
        }, 1, &spec, context, nil)
    }

    private func carbonModifiers(_ modifiers: KeyModifiers) -> UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }
}
