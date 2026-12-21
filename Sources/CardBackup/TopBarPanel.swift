import AppKit
import Combine
import SwiftUI

/// The icon in the top bar, and the small panel that drops down from it.
/// A click opens or closes the panel. A right-click, or a click with Control held, shows a menu.
@MainActor
final class TopBarPanel: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let model = BackupModel.shared
    private var changes: AnyCancellable?
    private var closedAt = Date.distantPast

    override init() {
        super.init()
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.imagePosition = .imageLeading

        let content = NSHostingController(rootView: ContentView(model: model))
        // The panel keeps one size. Letting it resize to fit each screen crashes
        // when progress updates arrive while macOS is still laying it out.
        content.sizingOptions = []
        popover.contentViewController = content
        popover.contentSize = ContentView.size
        popover.behavior = .transient // closes when you click somewhere else
        popover.delegate = self

        changes = model.objectWillChange
            .receive(on: DispatchQueue.main) // by then the new values are in place
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    func show() {
        guard let button = item.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        if !popover.isShown { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
        popover.contentViewController?.view.window?.makeKey() // so you can type straight away
    }

    func popoverDidClose(_ notification: Notification) { closedAt = Date() }

    private func refresh() {
        item.button?.image = NSImage(systemSymbolName: model.menuBarIcon, accessibilityDescription: "Card Backup")
        item.button?.title = model.percentDone ?? ""
        item.button?.toolTip = model.statusText
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else if Date().timeIntervalSince(closedAt) > 0.3 {
            // Pressing the icon already closed an open panel, so don't open it again.
            show()
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: model.statusText, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        if model.isRunning { add("Cancel Backup", #selector(cancel)) }
        if model.canEject { add("Eject Card", #selector(eject)) }
        add("Quit Card Backup", #selector(quit))
        // The menu is attached only while it's open, so a normal click still opens the panel.
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func cancel() { model.cancel() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func eject() {
        model.ejectCard()
        if model.errorMessage != nil { show() }
    }
}
