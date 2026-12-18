import AppKit
import SwiftUI

private final class CameraDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private let controls=Controls()
    private let music=MusicController()
    private lazy var panel=VirtualPanel(controls)
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let menu=NSMenu()
        let appMenu=NSMenu()
        menu.addItem(withTitle:"Шапка Камера",action:nil,keyEquivalent:"").submenu=appMenu
        appMenu.addItem(withTitle:"Скрыть",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(withTitle:"Завершить",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let winMenu=NSMenu(title:"Окно")
        menu.addItem(withTitle:"Окно",action:nil,keyEquivalent:"").submenu=winMenu
        winMenu.addItem(withTitle:"Свернуть",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        winMenu.addItem(withTitle:"Закрыть",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        NSApp.mainMenu=menu

        controls.changed={ [weak self] in self?.panel.change() }
        let body=VStack(spacing:0) {
            Header(model:controls)
            CameraPage(panel:panel,controls:controls)
            MusicStrip(model:music)
        }.frame(minWidth:870,minHeight:642)
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:1030,height:702),
                        styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        window.delegate=self
        window.title="Шапка Камера"
        window.contentView=NSHostingView(rootView:body)
        window.setContentSize(NSSize(width:1030,height:702))
        window.isReleasedWhenClosed=false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        updatePreviewVisibility()
    }

    // Occlusion, unlike key-window status, lets a partially visible window keep playing.
    private func updatePreviewVisibility() {
        guard let window else { return }
        panel.setPreviewVisible(!NSApp.isHidden && window.isVisible && !window.isMiniaturized &&
                                window.occlusionState.contains(.visible))
    }
    func windowDidChangeOcclusionState(_ notification:Notification) { updatePreviewVisibility() }
    func windowDidMiniaturize(_ notification:Notification) { panel.setPreviewVisible(false) }
    func windowDidDeminiaturize(_ notification:Notification) { updatePreviewVisibility() }
    func applicationDidHide(_ notification:Notification) { panel.setPreviewVisible(false) }
    func applicationDidUnhide(_ notification:Notification) { updatePreviewVisibility() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func applicationWillTerminate(_ notification:Notification){
        music.stop(wait:true)
        panel.stop()
    }
}

@main
struct CameraApp {
    static func main() {
        let app=NSApplication.shared
        let delegate=CameraDelegate()
        app.delegate=delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
