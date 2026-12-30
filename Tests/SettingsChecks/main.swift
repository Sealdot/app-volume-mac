import AppKit
import VolumeGuardCore

// No Core Audio, login items, application delegate or visible windows in this target.
struct AudioDeviceSnapshot {
    let deviceIdentifier = String(repeating: "Demo-UID-", count: 18)
    let deviceName = String(repeating: "演示蓝牙输出设备 ", count: 14) + "A1"
    let category = AudioDeviceCategory.builtInSpeakers
    var volume: Double? = 0.82
    var canSetVolume = true
    let isMuted: Bool? = true
    let canSetMute = true
}

enum AudioChangeReason { case volumeOrMute, outputDevice, systemWake }

final class SystemAudioController {
    var device = AudioDeviceSnapshot()
    var changed: ((AudioChangeReason) -> Void)?
    func startMonitoring(_ handler: @escaping (AudioChangeReason) -> Void) { changed = handler }
    func stopMonitoring() { changed = nil }
    func rebindMonitoring() {}
    func setMuted(_ muted: Bool) throws { fatalError("Unexpected mute") }
    func setVolume(_ value: Double) throws { device.volume = value }
    func snapshot() -> AudioDeviceSnapshot { device }
}

final class LaunchAtLoginManager {
    var isEnabled = false
    func setEnabled(_ enabled: Bool) throws { fatalError("Unexpected login change") }
}

extension NSView {
    func descendants<T: NSView>(_ type: T.Type) -> [T] {
        subviews.compactMap { $0 as? T } + subviews.flatMap { $0.descendants(type) }
    }
}

func capture(_ window: NSWindow, _ name: String) throws {
    let view = window.contentView!
    window.layoutIfNeeded()
    precondition(!window.isVisible)
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    window.effectiveAppearance.performAsCurrentDrawingAppearance {
        NSColor.windowBackgroundColor.setFill()
        view.bounds.fill()
        view.displayIgnoringOpacity(view.bounds, in: context)
    }
    NSGraphicsContext.restoreGraphicsState()
    let url = URL(fileURLWithPath: ".build/checks/\(name).png")
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

func checkSettings() throws {
    let suite = "com.volumeguard.settings.\(UUID()).test"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SettingsStore(defaults: defaults)
    let events = ProtectionEventStore(defaults: defaults, maximumCount: 20)
    let audio = SystemAudioController()
    let protection = ProtectionController(settingsStore: store, eventStore: events, audioController: audio)
    store.update { $0.notificationsEnabled = false }
    protection.start()
    func flush() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)) }
    precondition(audio.device.volume == 0.20 && protection.status.ruleSummary.hasPrefix("保护值 20%"))
    for volume in [0.67, 0.72] {
        audio.device.volume = volume
        audio.changed?(.volumeOrMute)
        flush()
        precondition(audio.device.volume == volume && protection.status.ruleSummary.contains("保留手调"))
    }
    store.update { $0.protectionMode = .strict }
    flush()
    audio.device.volume = 0.67
    audio.changed?(.volumeOrMute)
    flush()
    precondition(audio.device.volume == 0.20 && !protection.status.isManualOverrideActive)
    protection.pause(for: 900)
    precondition(protection.status.ruleSummary.hasPrefix("未执行"))
    audio.device.volume = 0.54
    store.update { $0.isProtectionEnabled = false }
    flush()
    precondition(protection.status.state == .disabled && protection.status.ruleSummary.hasPrefix("未执行"))
    audio.device.canSetVolume = false
    store.update { $0.isProtectionEnabled = true }
    protection.resume()
    precondition(protection.status.state == .unsupported && protection.status.ruleSummary.hasPrefix("未执行"))
    precondition(audio.device.volume == 0.54)
    audio.device.canSetVolume = true
    protection.pause(for: nil)
    protection.stop()
    print("✓ Simulated startup, manual changes, strict mode, pause, disabled and unsupported")

    let sameName = "播放器"
    let app = RunningAppChoice(name: sameName, bundleID: "org.example.player.b")
    let choices = [app, app, RunningAppChoice(name: sameName, bundleID: "org.example.player.a"),
                   RunningAppChoice(name: String(repeating: sameName, count: 30), bundleID: "org.example.long")]
    let controller = SettingsWindowController(settingsStore: store, eventStore: events,
        launchAtLoginManager: LaunchAtLoginManager(), protectionController: protection, runningApps: { choices })
    store.update {
        $0.defaultMaximumVolume = 0.37
        $0.deviceRules = [DeviceVolumeRule(deviceIdentifier: audio.device.deviceIdentifier,
                                            deviceName: audio.device.deviceName, maximumVolume: 0.45)]
    }
    protection.pause(for: nil)
    events.removeAll()
    events.append(ProtectionEvent(appName: sameName, deviceName: audio.device.deviceName,
        previousVolume: 0.82, adjustedVolume: 0.45, ruleName: "演示规则"))
    controller.loadWindow()
    let window = controller.window!
    let view = window.contentView!
    func pane(_ title: String) {
        let item = window.toolbar!.items.first { $0.label == title }!
        precondition(NSApp.sendAction(item.action!, to: item.target, from: item))
        window.layoutIfNeeded()
        precondition(view.bounds.size == NSSize(width: 700, height: 520))
        let header = view.descendants(NSStackView.self).first!
        let frame = header.convert(header.bounds, to: view)
        precondition(frame.minX == 24 && frame.width == 652 && 520 - frame.maxY == 14)
    }
    func label(_ prefix: String) -> NSTextField {
        view.descendants(NSTextField.self).first { $0.stringValue.hasPrefix(prefix) }!
    }
    func button(_ title: String) -> NSButton {
        view.descendants(NSButton.self).first { $0.title == title && !$0.isHiddenOrHasHiddenAncestor }!
    }
    func visible(_ id: String) -> Bool {
        window.layoutIfNeeded()
        let field = label(id)
        let document = field.enclosingScrollView!.documentView!
        var row: NSView = field
        while row.superview?.superview !== document { row = row.superview! }
        return !row.bounds.isEmpty && document.visibleRect.contains(row.convert(row.bounds, to: document))
    }

    let onboarding = OnboardingWindowController(settingsStore: store, onCompletion: {})
    onboarding.loadWindow()
    try capture(onboarding.window!, "onboarding")
    pane("场景规则")
    try capture(window, "empty")
    store.update { settings in
        settings.appRules = (1...10).map {
            AppVolumeRule(bundleIdentifier: "org.example.demo.\($0)", appName: sameName,
                          maximumVolume: 0.48, isEnabled: $0 != 2)
        }
    }
    for theme in ["light", "dark"] {
        let appearance = NSAppearance(named: theme == "light" ? .aqua : .darkAqua)!
        window.appearance = appearance
        pane("通用")
        precondition(label("当前音量").toolTip?.contains("A1") == true)
        precondition(label("未执行").stringValue == protection.status.ruleSummary)
        let box = view.descendants(NSBox.self).first { $0.bounds.height == 294 }!
        let rows = box.contentView!.descendants(NSStackView.self).first!.arrangedSubviews
        precondition(rows.filter { !($0 is NSBox) }.map { $0.frame.height } == [49, 49, 62, 49, 49])
        precondition(rows.count == 9)
        try capture(window, "general-\(theme)")
        pane("设备")
        try capture(window, "device-\(theme)")
        pane("历史")
        try capture(window, "history-\(theme)")
        pane("场景规则")
        try capture(window, "rules-\(theme)")
    }
    print("✓ Four equal panes, five rows and four separators, light/dark and long labels")
    window.appearance = NSAppearance(named: .aqua)
    let popup = view.descendants(NSPopUpButton.self).first!
    precondition(popup.numberOfItems == 3 && popup.itemTitles[0] != popup.itemTitles[1])
    precondition(label("新规则").stringValue.contains("37%"))
    popup.selectItem(at: 1)
    button("添加").performClick(nil)
    precondition(store.settings.appRules.last?.bundleIdentifier == app.bundleID)
    precondition(store.settings.appRules.last?.maximumVolume == 0.37 && visible(app.bundleID))
    try capture(window, "added")
    let original = store.settings.appRules
    precondition(popup.selectedItem?.title.contains(app.bundleID) == true)
    button("定位").performClick(nil)
    precondition(store.settings.appRules == original && visible(app.bundleID))
    let target = original[1]
    controller.addRule(bundleIdentifier: target.bundleIdentifier, appName: "改名")
    precondition(store.settings.appRules == original && visible(target.bundleIdentifier))
    precondition(label("规则已存在").stringValue.contains(target.bundleIdentifier))
    try capture(window, "duplicate")
    func removeTarget() {
        let remove = view.descendants(NSButton.self).first {
            $0.title == "移除" && $0.toolTip?.contains(target.bundleIdentifier) == true
        }!
        precondition(remove.isEnabled && remove.visibleRect.contains(remove.bounds))
        remove.performClick(nil)
        precondition(store.settings.appRules == original)
    }
    removeTarget()
    try capture(window, "confirm")
    button("取消").performClick(nil)
    precondition(store.settings.appRules == original)
    removeTarget()
    button("确认移除").performClick(nil)
    let saved = SettingsStore(defaults: defaults).settings.appRules
    precondition(saved == original.filter { $0.id != target.id })
    try capture(window, "removed")
    pane("通用")
    pane("场景规则")
    precondition(view.descendants(NSButton.self).filter { $0.title == "移除" }.count == saved.count)
    button("撤销移除").performClick(nil)
    precondition(SettingsStore(defaults: defaults).settings.appRules == original && visible(target.bundleIdentifier))
    try capture(window, "restored")
    removeTarget()
    button("确认移除").performClick(nil)
    controller.addRule(bundleIdentifier: target.bundleIdentifier, appName: sameName)
    precondition(store.settings.appRules.count == original.count)
    precondition(store.settings.appRules.last?.id != target.id)
    precondition(view.descendants(NSButton.self).allSatisfy { $0.title != "撤销移除" || $0.isHidden })
    print("✓ Same-name selection, add, duplicate, cancel, remove, reopen, exact undo and re-add")
}

_ = NSApplication.shared.setActivationPolicy(.prohibited)
try checkSettings()
