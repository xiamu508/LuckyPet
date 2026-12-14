import Cocoa
import AVFoundation

@MainActor
private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
struct PetWindowSpaceTests {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let clipsPath = ProcessInfo.processInfo.environment["LUCKY_PET_RESOURCES"]
            ?? "/Applications/LuckyPet.app/Contents/Resources/clips"
        setenv("LUCKY_PET_RESOURCES", clipsPath, 1)

        var prefs = Preferences()
        prefs.alwaysOnTop = true
        prefs.petScale = 0.55

        let library = ClipLibrary.load()
        expect(!library.idle.clips.isEmpty, "idle clips should load from \(clipsPath)")

        let pet = PetWindow(library: library, prefs: prefs)
        pet.restorePosition()

        // 1. 验证 NSPanel 非激活浮动属性与层级（确保 isFloatingPanel 未覆盖 .statusBar）
        expect(pet.styleMask.contains(.borderless), "PetWindow must be borderless")
        expect(pet.styleMask.contains(.nonactivatingPanel), "PetWindow must be nonactivatingPanel")
        expect(!pet.hidesOnDeactivate, "PetWindow must not hide on deactivate")
        expect(!pet.canBecomeKey, "PetWindow must not steal key focus")
        expect(!pet.canBecomeMain, "PetWindow must not become main window")
        expect(pet.isFloatingPanel, "PetWindow should be floating when alwaysOnTop is true")
        expect(pet.level == .statusBar, "PetWindow level should be .statusBar (\(NSWindow.Level.statusBar.rawValue)), got \(pet.level.rawValue)")
        expect(pet.collectionBehavior == PetWindow.stickyCollectionBehavior, "initial collectionBehavior mismatch")

        // 2. 验证首次展示附着到当前活跃 Space
        pet.presentOnActiveSpace(forceReattach: true)
        pet.playIdle()
        expect(pet.isVisible, "PetWindow should be visible after presentOnActiveSpace")
        expect(pet.isOnActiveSpace, "PetWindow should be on active space after presentOnActiveSpace")
        expect(pet.collectionBehavior.contains(.canJoinAllSpaces), "must contain .canJoinAllSpaces")
        expect(pet.collectionBehavior.contains(.fullScreenAuxiliary), "must contain .fullScreenAuxiliary")
        expect(pet.level == .statusBar, "level must remain .statusBar after presentOnActiveSpace")

        // 3. 验证隐藏 -> 模拟长时间隐藏/窗口摘除 -> 重新显示到活跃 Space
        pet.showBubble(text: "测试气泡", duration: 10)
        expect(pet.isBubbleVisible, "bubble should be visible before hide")
        pet.hideFromDesktop()
        expect(!pet.isVisible, "PetWindow should be hidden after hideFromDesktop")
        expect(!pet.isBubbleVisible, "bubble should be cleared on hideFromDesktop")
        expect(pet.ignoresMouseEvents, "hidden PetWindow should ignore mouse events")

        // 模拟隐藏期间被外部污染了 collectionBehavior / level
        pet.collectionBehavior = [.managed]
        pet.level = .normal

        pet.showOnActiveSpace(preferredScreen: PetWindow.activeUserScreen(), forceReloadPlayback: true)
        expect(pet.isVisible, "PetWindow should be visible after showOnActiveSpace")
        expect(pet.isOnActiveSpace, "PetWindow should be on active space after showOnActiveSpace")
        expect(pet.collectionBehavior == PetWindow.stickyCollectionBehavior, "collectionBehavior must be restored to stickyCollectionBehavior")
        expect(pet.isFloatingPanel, "isFloatingPanel must be restored after showOnActiveSpace")
        expect(pet.level == .statusBar, "level must be restored to .statusBar after showOnActiveSpace")
        expect(pet.state == "idle", "state should be idle after showOnActiveSpace")

        // 4. 验证已显示状态下强制重附着（模拟锁屏/唤醒后恢复）
        pet.presentOnActiveSpace(forceReattach: true)
        expect(pet.isVisible, "PetWindow should remain visible after forceReattach")
        expect(pet.isOnActiveSpace, "PetWindow should remain on active space after forceReattach")
        expect(pet.collectionBehavior == PetWindow.stickyCollectionBehavior, "stickyCollectionBehavior must hold after forceReattach")
        expect(pet.level == .statusBar, "level must hold .statusBar after forceReattach")

        // 5. 验证 alwaysOnTop 切换不破坏 level / collectionBehavior
        pet.applyAlwaysOnTop(false)
        expect(!pet.isFloatingPanel, "isFloatingPanel should be false when alwaysOnTop is false")
        expect(pet.level == .normal, "level should be .normal when alwaysOnTop is false")
        expect(pet.collectionBehavior == PetWindow.stickyCollectionBehavior, "collectionBehavior should remain sticky when alwaysOnTop is false")

        pet.applyAlwaysOnTop(true)
        expect(pet.isFloatingPanel, "isFloatingPanel should be true when alwaysOnTop is true")
        expect(pet.level == .statusBar, "level should be .statusBar when alwaysOnTop is true")
        expect(pet.collectionBehavior == PetWindow.stickyCollectionBehavior, "collectionBehavior should remain sticky when alwaysOnTop is true")

        // 6. 验证点击与拖动交互（确保 NSPanel + canBecomeKey=false 不影响交互）
        var clicked = false
        pet.onClicked = { _ in clicked = true }
        let centerInWindow = NSPoint(x: pet.frame.width / 2, y: pet.frame.height / 2)
        let t = ProcessInfo.processInfo.systemUptime
        if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: centerInWindow,
                                         modifierFlags: [], timestamp: t,
                                         windowNumber: pet.windowNumber, context: nil,
                                         eventNumber: 0, clickCount: 1, pressure: 1),
           let up = NSEvent.mouseEvent(with: .leftMouseUp, location: centerInWindow,
                                       modifierFlags: [], timestamp: t + 0.05,
                                       windowNumber: pet.windowNumber, context: nil,
                                       eventNumber: 0, clickCount: 1, pressure: 0) {
            pet.mouseDown(with: down)
            expect(pet.state == "drag", "mouseDown should enter drag feedback state")
            pet.mouseUp(with: up)
            expect(clicked, "mouseUp without movement should trigger onClicked")
        }

        // 7. 验证播放恢复
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        pet.ensurePlaybackAlive()
        let diag = pet.renderDiagnostics
        expect((diag["windowVisible"] as? Bool) == true, "diagnostics windowVisible should be true")
        expect((diag["onActiveSpace"] as? Bool) == true, "diagnostics onActiveSpace should be true")
        expect((diag["hasCanJoinAllSpaces"] as? Bool) == true, "diagnostics hasCanJoinAllSpaces should be true")
        expect((diag["hasFullScreenAuxiliary"] as? Bool) == true, "diagnostics hasFullScreenAuxiliary should be true")
        expect((diag["isNonActivatingPanel"] as? Bool) == true, "diagnostics isNonActivatingPanel should be true")
        expect((diag["windowLevel"] as? Int) == NSWindow.Level.statusBar.rawValue, "diagnostics windowLevel should be statusBar")
        expect(((diag["rate"] as? Float) ?? 0) > 0, "playback rate should be > 0")

        pet.hideFromDesktop()
        print("ALL_PET_WINDOW_SPACE_TESTS_PASSED")
    }
}
