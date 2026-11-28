import AppKit
import FolioCore
import SwiftUI

struct ReaderShortcutMonitor: NSViewRepresentable {
    let shortcuts: ReaderShortcuts
    let isEnabled: Bool
    let handle: (ReaderShortcut) -> Bool
    let handleHistory: (ReaderHistoryDirection) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        MonitorView()
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.shortcuts = shortcuts
        nsView.isEnabled = isEnabled
        nsView.handle = handle
        nsView.handleHistory = handleHistory
    }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) {
        nsView.stopMonitoring()
    }

    static func keyCandidate(from event: NSEvent) -> String? {
        let flags = event.modifierFlags
        guard !event.isARepeat, flags.isDisjoint(with: [.control, .option, .function, .help]) else { return nil }
        if flags.contains(.command) {
            return !flags.contains(.shift) && event.charactersIgnoringModifiers?.lowercased() == "k" ? "cmd+k" : nil
        }
        guard let characters = event.characters,
              characters.utf8.count == 1, let byte = characters.utf8.first else { return nil }
        switch byte {
        case 65...90, 97...122:
            let letter = characters.lowercased()
            return flags.contains(.shift) ? "shift+" + letter : letter
        case 48...57, 63, 91: return characters
        default: return nil
        }
    }

    static func historyDirection(from event: NSEvent) -> ReaderHistoryDirection? {
        guard event.type == .otherMouseDown else { return nil }
        switch event.buttonNumber {
        case 3: return .back
        case 4: return .forward
        default: return nil
        }
    }

    final class MonitorView: NSView {
        var shortcuts: ReaderShortcuts?
        var isEnabled = true {
            didSet { if !isEnabled { sequence.reset() } }
        }
        var handle: ((ReaderShortcut) -> Bool)?
        var handleHistory: ((ReaderHistoryDirection) -> Bool)?
        private var monitor: Any?
        private var sequence = ReaderShortcutSequence()
        private weak var lastResponder: NSResponder?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            let notifications = NotificationCenter.default
            notifications.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
            if let newWindow {
                notifications.addObserver(self, selector: #selector(resetSequence),
                                          name: NSWindow.didResignKeyNotification, object: newWindow)
            }
            sequence.reset()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else {
                stopMonitoring()
                return
            }
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseDown]) { [weak self] event in
                guard let self else { return event }
                return self.dispatch(event)
            }
        }

        func stopMonitoring() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }

        @objc private func resetSequence() {
            sequence.reset()
        }

        private func dispatch(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, window.isKeyWindow else { return event }
            if event.type == .otherMouseDown {
                guard window.attachedSheet == nil, NSApp.modalWindow == nil,
                      let direction = ReaderShortcutMonitor.historyDirection(from: event) else { return event }
                sequence.reset()
                return handleHistory?(direction) == true ? nil : event
            }
            let responder = window.firstResponder
            if responder !== lastResponder {
                sequence.reset()
                lastResponder = responder
            }
            guard isEnabled, window.attachedSheet == nil, NSApp.modalWindow == nil,
                  (responder as? NSText)?.isEditable != true,
                  (responder as? NSTextInputClient)?.hasMarkedText() != true,
                  let shortcuts else {
                sequence.reset()
                return event
            }
            guard !event.isARepeat else { return event }
            guard let key = ReaderShortcutMonitor.keyCandidate(from: event) else {
                sequence.reset()
                return event
            }
            switch sequence.resolve(key, at: event.timestamp, shortcuts: shortcuts) {
            case .action(let action): return handle?(action) == true ? nil : event
            case .waiting: return nil
            case .unhandled: return event
            }
        }
    }
}
