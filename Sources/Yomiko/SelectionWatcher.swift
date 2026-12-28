import AppKit

/// Notices when the mouse may have selected text in another app.
@MainActor
final class SelectionWatcher {
    /// Called shortly after the mouse is released.
    var onSelect: () -> Void = {}
    private var monitor: Any?
    private var start = NSPoint.zero
    private var windowBefore: Window?
    private var textBefore: String?
    private var pending: [DispatchWorkItem] = []

    var isOn: Bool {
        get { monitor != nil }
        set {
            guard newValue != isOn else { return }
            if newValue {
                monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] e in
                    MainActor.assumeIsolated { self?.handle(e) }
                }
            } else {
                monitor.map(NSEvent.removeMonitor)
                monitor = nil
                cancel()
            }
        }
    }

    /// Dragging, clicking twice or more, and Shift-clicking select text. A plain click does not.
    static func maySelect(from a: NSPoint, to b: NSPoint, clicks: Int, shift: Bool) -> Bool {
        clicks >= 2 || shift || isDrag(from: a, to: b)
    }
    private static func isDrag(from a: NSPoint, to b: NSPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) > 5 }

    private func handle(_ e: NSEvent) {
        let place = NSEvent.mouseLocation
        if e.type == .leftMouseDown {
            cancel()  // a third click replaces the word from the second one
            start = place
            windowBefore = Window.at(place)
            textBefore = nil
            // Pressing the mouse in text clears the selection. If it is still there a moment later, the drag is about something else.
            if e.clickCount == 1, !e.modifierFlags.contains(.shift) {
                after(0.05) { $0.textBefore = Selection.viaAccessibility() }
            }
        } else {
            guard Self.maySelect(from: start, to: place, clicks: e.clickCount, shift: e.modifierFlags.contains(.shift)) else { return }
            let drag = e.clickCount < 2 && !e.modifierFlags.contains(.shift)
            after(0.3) { me in
                if drag {
                    if let w = me.windowBefore, w.hasChanged { return }  // moved or resized a window
                    if let old = me.textBefore, old == Selection.viaAccessibility() { return }
                }
                me.onSelect()
            }
        }
    }

    private func after(_ seconds: TimeInterval, _ action: @escaping (SelectionWatcher) -> Void) {
        let item = DispatchWorkItem { [weak self] in if let self { action(self) } }
        pending.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func cancel() {
        pending.forEach { $0.cancel() }
        pending = []
    }
}

/// An ordinary window of any app. Reading its frame needs no permission.
private struct Window {
    var id: CGWindowID, frame: CGRect

    static func at(_ p: NSPoint) -> Window? {
        guard let screen = NSScreen.screens.first else { return nil }
        let flipped = CGPoint(x: p.x, y: screen.frame.maxY - p.y)  // window frames count from the top
        return list(.optionOnScreenOnly, kCGNullWindowID).first { $0.frame.contains(flipped) }
    }

    var hasChanged: Bool { Self.list(.optionIncludingWindow, id).first.map { $0.frame != frame } ?? false }

    private static func list(_ option: CGWindowListOption, _ id: CGWindowID) -> [Window] {
        let all = CGWindowListCopyWindowInfo([option, .excludeDesktopElements], id) as? [[String: Any]] ?? []
        return all.compactMap { w in
            guard w[kCGWindowLayer as String] as? Int == 0, let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return Window(id: id, frame: frame)
        }
    }
}
