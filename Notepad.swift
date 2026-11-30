import AppKit

private final class NotepadWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // The accessory app has no Edit menu to dispatch these shortcuts.
        guard let editor = firstResponder as? NotepadTextView else { return super.performKeyEquivalent(with: event) }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (event.charactersIgnoringModifiers?.lowercased(), modifiers) {
        case ("a", .command): editor.selectAll(nil)
        case ("c", .command): editor.copy(nil)
        case ("x", .command): editor.cut(nil)
        case ("v", .command): editor.paste(nil)
        case ("z", .command): editor.undoManager?.undo()
        case ("z", [.command, .shift]): editor.undoManager?.redo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

private func notepadContentRange(in text: NSString, within range: NSRange) -> NSRange? {
    guard range.length > 0 else { return nil }
    let content = CharacterSet.whitespacesAndNewlines.inverted
    let first = text.rangeOfCharacter(from: content, range: range)
    guard first.location != NSNotFound else { return nil }
    let last = text.rangeOfCharacter(from: content, options: .backwards, range: range)
    return NSRange(location: first.location, length: NSMaxRange(last) - first.location)
}

private final class NotepadLayoutManager: NSLayoutManager {
    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>, count rectCount: Int,
                                          forCharacterRange selection: NSRange, color: NSColor) {
        let selectionColors: [NSColor] = [.selectedTextBackgroundColor, .unemphasizedSelectedTextBackgroundColor,
                                          .selectedContentBackgroundColor, .unemphasizedSelectedContentBackgroundColor]
        guard selectionColors.contains(color),
              let textContainer = textContainers.first, let editor = textContainer.textView,
              selection.location != NSNotFound, selection.length > 0 else {
            super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: selection, color: color)
            return
        }
        // Keep AppKit's editing selection and limit its highlight to visible text on each row.
        let text = editor.string as NSString
        let origin = editor.textContainerOrigin
        let selectedGlyphs = glyphRange(forCharacterRange: selection, actualCharacterRange: nil)
        enumerateLineFragments(forGlyphRange: selectedGlyphs) { _, _, _, lineGlyphs, _ in
            let line = self.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
            let portion = NSIntersectionRange(selection, line)
            guard let content = notepadContentRange(in: text, within: portion) else { return }
            let glyphs = self.glyphRange(forCharacterRange: content, actualCharacterRange: nil)
            self.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                         in: textContainer) { bounds, _ in
                bounds.offsetBy(dx: origin.x, dy: origin.y).fill()
            }
        }
    }
}

private final class NotepadTextView: NSTextView {
    var clipboard = NSPasteboard.general

    override func copy(_ sender: Any?) {
        let text = string as NSString
        let contents = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }.map { range in
            text.substring(with: range).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        }.joined(separator: "\n")
        guard !contents.trimmingCharacters(in: .newlines).isEmpty else { return }
        clipboard.clearContents()
        clipboard.setString(contents, forType: .string)
    }

    override func mouseDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.shift, .control, .option, .command])
        guard (event.clickCount == 2 || event.clickCount == 3), modifiers.isEmpty,
              let layoutManager, let textContainer else {
            super.mouseDown(with: event)
            return
        }

        let point = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let containerPoint = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        var selection = NSRange(location: characterIndexForInsertion(at: point), length: 0)
        if glyph < layoutManager.numberOfGlyphs {
            var lineGlyphs = NSRange()
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &lineGlyphs)
            if containerPoint.y >= line.minY && containerPoint.y < line.maxY {
                let lineCharacters = layoutManager.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
                selection = notepadContentRange(in: string as NSString, within: lineCharacters) ?? selection
            }
        }

        window?.makeFirstResponder(self)
        setSelectedRange(selection, affinity: .upstream, stillSelecting: false)
        if event.clickCount == 2 { copy(nil) }
    }
}

final class NotepadController: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private var fileURL: URL
    private let clipboard: NSPasteboard
    private(set) var window: NSWindow?
    private var editor: NSTextView?
    private var savedText = ""
    private var pendingSave: DispatchWorkItem?

    init(fileURL: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Codex Quota", isDirectory: true).appendingPathComponent("Notepad.txt"),
         clipboard: NSPasteboard = .general) {
        self.fileURL = fileURL
        self.clipboard = clipboard
    }

    func show() {
        if window == nil {
            do {
                savedText = try loadNote()
            } catch {
                showError(error, message: tr("无法打开记事本", "Couldn’t open Notepad"))
                return
            }

            let window = NotepadWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 270),
                                      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 240, height: 150)
            window.delegate = self
            let scrollView = NSScrollView(frame: window.contentView?.bounds ?? .zero)
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = true
            let editor = NotepadTextView(usingTextLayoutManager: false)
            editor.clipboard = clipboard
            editor.textContainer?.replaceLayoutManager(NotepadLayoutManager())
            editor.frame.size = scrollView.contentSize
            editor.isVerticallyResizable = true
            editor.autoresizingMask = [.width]
            editor.textContainer?.widthTracksTextView = true
            editor.isRichText = false
            editor.importsGraphics = false
            editor.allowsUndo = true
            editor.font = .systemFont(ofSize: 14)
            editor.textContainerInset = NSSize(width: 11, height: 16)
            editor.string = savedText
            editor.delegate = self
            scrollView.documentView = editor

            window.contentView = scrollView
            window.initialFirstResponder = editor
            window.center()
            self.window = window
            self.editor = editor
        }

        guard let window else { return }
        updateTitle()
        if window.isMiniaturized { window.deminiaturize(nil) }
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func textDidChange(_ notification: Notification) {
        window?.isDocumentEdited = editor?.string != savedText
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in try? self?.save() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { finishEditing() }

    func finishEditing() -> Bool {
        do {
            try save()
            return true
        } catch {
            showError(error, message: tr("无法保存记事本", "Couldn’t save Notepad"))
            return false
        }
    }

    func updateTitle() {
        let title = tr("记事本", "Notepad")
        window?.title = title
        editor?.setAccessibilityLabel(title)
    }

    private func loadNote() throws -> String {
        // Reopen newer notes from the previous filename as plain text, without overwriting either copy.
        let previousURL = fileURL.deletingPathExtension().appendingPathExtension("md")
        let currentDate = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if fileURL.pathExtension == "txt",
           let previousDate = (try? previousURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
           previousDate >= (currentDate ?? .distantPast) {
            let previousText = try String(contentsOf: previousURL, encoding: .utf8)
            if previousText != (try? String(contentsOf: fileURL, encoding: .utf8)) {
                fileURL = previousURL
                return previousText
            }
        }
        do {
            return try String(contentsOf: fileURL, encoding: .utf8)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ""
        }
    }

    private func save() throws {
        pendingSave?.cancel()
        pendingSave = nil
        guard let text = editor?.string, text != savedText else { return }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: fileURL, atomically: true, encoding: .utf8)
        savedText = text
        window?.isDocumentEdited = false
    }

    private func showError(_ error: Error, message: String) {
        let alert = NSAlert(error: error)
        alert.messageText = message
        alert.runModal()
    }
}
