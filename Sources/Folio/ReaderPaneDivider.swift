import AppKit
import SwiftUI

struct ReaderPaneWidths {
    enum Divider {
        case sidebar, list
    }

    private static let minimumSidebar: CGFloat = 160
    private static let minimumList: CGFloat = 240
    private static let minimumReader: CGFloat = 360

    private let available: CGFloat
    private(set) var sidebar: CGFloat
    private(set) var list: CGFloat
    var reader: CGFloat { available - (sidebar + list) }

    init(windowWidth: CGFloat, showsSidebar: Bool, preferredSidebar: CGFloat? = nil, preferredList: CGFloat? = nil) {
        let minimumSidebar = showsSidebar ? Self.minimumSidebar : 0
        let dividerCount: CGFloat = showsSidebar ? 2 : 1
        available = max(minimumSidebar + Self.minimumList + Self.minimumReader,
                        windowWidth - dividerCount * ReaderPaneDivider.width)

        let defaultSidebar = min(234, max(194, windowWidth * 0.175))
        let defaultList = min(390, max(292, windowWidth * 0.28))
        sidebar = showsSidebar ? min(max(minimumSidebar, preferredSidebar ?? defaultSidebar),
                                     available - Self.minimumList - Self.minimumReader) : 0
        list = min(max(Self.minimumList, preferredList ?? defaultList), available - sidebar - Self.minimumReader)
    }

    func resized(_ divider: Divider, by translation: CGFloat) -> Self {
        var widths = self
        switch divider {
        case .sidebar:
            guard sidebar > 0 else { return self }
            let leftPanes = sidebar + list
            widths.sidebar = min(max(Self.minimumSidebar, sidebar + translation), leftPanes - Self.minimumList)
            guard widths.sidebar != sidebar else { return self }
            widths.list = leftPanes - widths.sidebar
        case .list:
            widths.list = min(max(Self.minimumList, list + translation), available - sidebar - Self.minimumReader)
        }
        return widths
    }
}

struct ReaderPaneDivider: View {
    nonisolated static let width: CGFloat = 9

    let label: String
    let line: Color
    let left: Color
    let right: Color
    let onDrag: (CGFloat, Bool) -> Void

    var body: some View {
        HStack(spacing: 0) {
            left
            line.frame(width: 1)
            right
        }
        .frame(width: Self.width)
        .overlay { ReaderPaneResizeHandle(onDrag: onDrag) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onDrag(16, true)
            case .decrement: onDrag(-16, true)
            @unknown default: break
            }
        }
    }
}

private struct ReaderPaneResizeHandle: NSViewRepresentable {
    let onDrag: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> Handle { Handle() }

    func updateNSView(_ view: Handle, context: Context) {
        view.onDrag = onDrag
    }

    final class Handle: NSView {
        var onDrag: ((CGFloat, Bool) -> Void)?
        private var startX: CGFloat?

        override var mouseDownCanMoveWindow: Bool { false }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func mouseDown(with event: NSEvent) {
            startX = event.locationInWindow.x
        }

        override func mouseDragged(with event: NSEvent) {
            guard let startX else { return }
            onDrag?(event.locationInWindow.x - startX, false)
        }

        override func mouseUp(with event: NSEvent) {
            guard let startX else { return }
            self.startX = nil
            onDrag?(event.locationInWindow.x - startX, true)
        }
    }
}
