// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import ApplicationServices

/// Inserts text into the frontmost app: put it on the clipboard, send ⌘V,
/// then restore the user's previous clipboard contents.
enum Paster {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Returns false when Accessibility is missing — the text is left on the clipboard.
    /// - Parameter pressReturn: also press Return after pasting (the Send shortcut).
    @discardableResult
    static func paste(_ text: String, pressReturn: Bool = false) -> Bool {
        let pasteboard = NSPasteboard.general
        let saved = snapshot(pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard isTrusted else { return false }

        let ourChange = pasteboard.changeCount
        sendCommandV()
        if pressReturn {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { sendKey(36, flags: []) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            // Only restore if nobody (user/another app) touched the clipboard meanwhile.
            guard pasteboard.changeCount == ourChange else { return }
            pasteboard.clearContents()
            if !saved.isEmpty { pasteboard.writeObjects(saved) }
        }
        return true
    }

    /// The title of `app`'s focused window (R60: the polish context is taken from dictations into the same window);
    /// nil without Accessibility, without a focused window or a title. Waits at most 0.25 s for a busy app.
    static func focusedWindowTitle(of app: NSRunningApplication) -> String? {
        guard isTrusted else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success,
              let text = title as? String, !text.isEmpty else { return nil }
        return text
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func snapshot(_ pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    private static func sendCommandV() {
        sendKey(9, flags: .maskCommand)
    }

    private static func sendKey(_ key: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
