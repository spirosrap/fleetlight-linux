import AppKit
import FleetlightCore
import SwiftUI

@MainActor
final class SettingsWindowPresenter {
    static let shared = SettingsWindowPresenter()

    private var windowController: NSWindowController?

    private init() {}

    func present(model: FleetModel) {
        let steps = SettingsWindowPresentationPolicy.steps(
            hasReusableWindow: windowController?.window != nil
        )

        for step in steps {
            switch step {
            case .createWindow:
                createWindow(model: model)
            case .showWindow:
                windowController?.showWindow(nil)
            case .activateApplication:
                NSApplication.shared.activate(ignoringOtherApps: true)
            case .orderFront:
                windowController?.window?.makeKeyAndOrderFront(nil)
            case .repeatAfterCurrentEvent:
                DispatchQueue.main.async { [weak self] in
                    guard let window = self?.windowController?.window else { return }
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    window.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    private func createWindow(model: FleetModel) {
        let contentController = NSHostingController(
            rootView: FleetSettingsView(model: model)
        )
        let window = NSWindow(contentViewController: contentController)
        window.title = "Fleetlight Settings"
        window.identifier = NSUserInterfaceItemIdentifier("FleetlightSettingsWindow")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.contentMinSize = NSSize(width: 560, height: 620)
        if !window.setFrameUsingName("FleetlightSettingsWindow") {
            window.setContentSize(NSSize(width: 720, height: 760))
            window.center()
        }
        window.setFrameAutosaveName("FleetlightSettingsWindow")
        windowController = NSWindowController(window: window)
    }
}
