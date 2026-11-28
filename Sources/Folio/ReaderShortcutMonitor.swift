import AppKit
import SwiftUI

struct ReaderShortcutMonitor: NSViewRepresentable {
    let handle: (String) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.handle = handle
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.handle = handle
    }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) {
        nsView.stopMonitoring()
    }

    static func keyCandidate(from event: NSEvent) -> String? {
        let reservedModifiers: NSEvent.ModifierFlags = [.shift, .control, .option, .command, .function, .help]
        guard !event.isARepeat, event.modifierFlags.isDisjoint(with: reservedModifiers),
              let characters = event.characters,
              characters.utf8.count == 1, let byte = characters.utf8.first,
              (0x21...0x7E).contains(byte) else { return nil }
        return characters
    }

    final class MonitorView: NSView {
        var handle: ((String) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else {
                stopMonitoring()
                return
            }
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.dispatch(event)
            }
        }

        func stopMonitoring() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }

        private func dispatch(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, window.isKeyWindow,
                  window.attachedSheet == nil, NSApp.modalWindow == nil,
                  let key = ReaderShortcutMonitor.keyCandidate(from: event) else { return event }
            let responder = window.firstResponder
            if (responder as? NSText)?.isEditable == true ||
                (responder as? NSTextInputClient)?.hasMarkedText() == true {
                return event
            }
            return handle?(key) == true ? nil : event
        }
    }
}
