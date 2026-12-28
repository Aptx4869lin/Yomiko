import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Reads the text currently selected in the frontmost app.
enum Selection {
    static func viaAccessibility() -> String? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let element = f as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.3)
        var text: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &text) == .success,
              let s = text as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return s
    }

    /// Finder answers ⌘C with files, or with a beep when none are selected.
    static var canCopyQuietly: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.finder" }

    /// Fallback for apps that do not expose their selection: send ⌘C, then restore the clipboard.
    static func viaCopy(_ done: @escaping (String?) -> Void) {
        let pb = NSPasteboard.general
        let saved: [NSPasteboardItem] = (pb.pasteboardItems ?? []).map { old in
            let item = NSPasteboardItem()
            for t in old.types { if let d = old.data(forType: t) { item.setData(d, forType: t) } }
            return item
        }
        waitForModifiers(deadline: Date().addingTimeInterval(0.6)) {
            let before = pb.changeCount
            let src = CGEventSource(stateID: .privateState)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: down)
                e?.flags = .maskCommand
                e?.post(tap: .cgSessionEventTap)
            }
            poll(deadline: Date().addingTimeInterval(0.7), until: { pb.changeCount != before }) { copied in
                guard copied else { return done(nil) }
                // Give the source app a moment to finish writing.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                    let isFile = pb.types?.contains(.fileURL) ?? false
                    let text = isFile ? nil : pb.string(forType: .string)
                    pb.clearContents()
                    if !saved.isEmpty { pb.writeObjects(saved) }
                    done(text)
                }
            }
        }
    }

    private static func waitForModifiers(deadline: Date, _ then: @escaping () -> Void) {
        poll(deadline: deadline, until: {
            CGEventSource.flagsState(.combinedSessionState)
                .isDisjoint(with: [.maskAlternate, .maskControl, .maskShift, .maskCommand])
        }) { _ in then() }
    }

    private static func poll(deadline: Date, until ok: @escaping () -> Bool, _ then: @escaping (Bool) -> Void) {
        if ok() { return then(true) }
        if Date() > deadline { return then(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { poll(deadline: deadline, until: ok, then) }
    }
}
