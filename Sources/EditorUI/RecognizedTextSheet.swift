import AppKit
import EditorEngine
import SwiftUI
import UniformTypeIdentifiers

/// The text read from a picture, ready to correct, copy or save.
struct RecognizedTextSheet: View {
    @State var text: String
    let copy: (String) -> Void
    let close: () -> Void
    /// Present on macOS 15 and later, when translating is turned on in Settings.
    var translation: TranslationModel?
    /// In the editor: erases the text in the picture and writes the translation in its place.
    var replaceInPicture: ((TranslationModel) async -> Void)?

    /// Which of the two copy buttons was pressed last (it says "Copied" for a moment).
    private enum Copied { case original, translation }
    @State private var copied: Copied?

    var body: some View {
        Group {
            if let translation {
                // Watches the model, so the buttons and the language tag follow the translation as it happens.
                ObservingModel(model: translation) { translatedLayout($0) }
            } else { plainLayout }
        }
        .padding(18)
        .frame(width: 580, height: translation == nil ? 440 : 700)
        .modifier(TranslationHost(model: translation))
        .task {
            guard let translation else { return }
            translation.refreshDetection(for: text)                 // the language is shown at once, before translating
            // Capture Text → Translate: start at once. (The result is copied as soon as it is ready if Settings say so.)
            guard translation.settings.startsAutomatically, translation.phase == .idle else { return }
            translation.translate(text)
        }
        .onChange(of: text) { translation?.refreshDetection(for: $0) }
        .onChange(of: translation?.source) { _ in translation?.refreshDetection(for: text) }
    }

    // MARK: Without translation: one text, one Copy Text button, as before

    private var plainLayout: some View {
        VStack(alignment: .leading, spacing: 12) {
            titleRow
            originalEditor
            note
            HStack {
                Button("Save as Text File…", action: save)
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
                Button("Copy Text") { copy(text); close() }.buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command).help("Copy and close (⌘↩)")
            }
        }
    }

    // MARK: With translation: two boxes, each with its own clearly named copy button

    private func translatedLayout(_ translation: TranslationModel) -> some View {
        let done = translation.phase == .done
        return VStack(alignment: .leading, spacing: 14) {
            titleRow
            TextSection(title: "Original", language: translation.originalLanguage.map { translation.name(of: $0.code) },
                        languageDetected: translation.originalLanguage?.wasDetected ?? false,
                        copyTitle: "Copy Original", copied: copied == .original, canCopy: !text.isEmpty, primary: !done,
                        copyHelp: done ? "Copy the original text" : "Copy the original text (⌘↩)",
                        copy: { copy(text); flash(.original) }) {
                originalEditor
                note
            }
            Divider()
            TranslateControls(model: translation, original: text)
            TextSection(title: "Translation", language: translation.name(of: translation.target),
                        copyTitle: "Copy Translation", copied: copied == .translation, canCopy: done, primary: done,
                        copyHelp: done ? "Copy the translation (⌘↩)" : "Translate the text first",
                        copy: { copy(translation.result); flash(.translation) }) {
                TranslationOutput(model: translation, original: text,
                                  replaceInPicture: replaceInPicture.map { action in { await action(translation) } })
            }
            Divider()
            HStack {
                Button("Save as Text File…", action: save)
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .onChange(of: translation.result) { _ in copied = copied == .translation ? nil : copied }      // a new result is not "Copied" yet
    }

    // MARK: Pieces

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Text in the Picture").font(.headline)
            Spacer()
            Text("\(TextLayout.wordCount(text))  ·  \(text.count) characters").font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private var originalEditor: some View {
        TextEditor(text: $text)
            .font(.system(size: 13))
            .padding(4)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.18)))
            .frame(minHeight: translation == nil ? 0 : 140)
            .accessibilityLabel("Recognized text")
    }

    private var note: some View {
        Text("Check names, numbers and codes: reading text from pictures can make mistakes.").font(.caption).foregroundStyle(.secondary)
    }

    /// Shows "Copied" on the button that was pressed, for a moment.
    private func flash(_ which: Copied) {
        copied = which
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if copied == which { copied = nil }
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Recognized Text.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data(text.utf8).write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }
}

/// The same text view in a window of its own, for text captured straight from the screen.
@MainActor
public final class RecognizedTextWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let onClosed: (RecognizedTextWindow) -> Void

    private let translation: TranslationModel?

    /// `replaceInPicture` (the editor only) erases the text in the picture and writes the translation there; the window closes when it did.
    public convenience init(text: String, copy: @escaping (String) -> Void, translation: TranslationSettings? = nil,
                            onClosed: @escaping (RecognizedTextWindow) -> Void) {
        self.init(text: text, copy: copy, translation: translation, replaceInPicture: nil, onClosed: onClosed)
    }

    init(text: String, copy: @escaping (String) -> Void, translation: TranslationSettings?,
         replaceInPicture: (@MainActor (TranslationModel) async -> Bool)?, onClosed: @escaping (RecognizedTextWindow) -> Void) {
        self.onClosed = onClosed
        let model = translation.flatMap { TranslationModel.make(settings: $0) }
        self.translation = model
        if let model, let settings = translation, settings.copiesResult { model.onResult = copy }
        super.init()
        let window = TextSheetWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Captured Text"
        window.isReleasedWhenClosed = false
        let close: () -> Void = { [weak window] in window?.close() }
        window.contentViewController = NSHostingController(rootView: RecognizedTextSheet(
            text: text, copy: copy, close: close, translation: model,
            replaceInPicture: replaceInPicture.map { action in { model in if await action(model) { close() } } }))
        window.delegate = self
        self.window = window
    }

    public func show() {
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Closes the window (when the editor it belongs to goes away).
    public func closeWindow() { window?.close() }

    public func windowWillClose(_ notification: Notification) {
        translation?.cancel()
        window = nil
        onClosed(self)
    }
}

/// A sheet whose text box answers the usual editing shortcuts. The editor's menu bar is made for pictures (⌘C copies the
/// image there), so a window gets the keys first and applies them to its text.
final class TextSheetWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if let text = firstResponder as? NSText, flags.contains(.command), flags.isDisjoint(with: [.control, .option]) {
            switch (event.charactersIgnoringModifiers?.lowercased(), flags.contains(.shift)) {
            case ("a", false): text.selectAll(nil); return true
            case ("c", false): text.copy(nil); return true
            case ("v", false): text.paste(nil); return true
            case ("x", false): text.cut(nil); return true
            case ("z", false): text.undoManager?.undo(); return true
            case ("z", true): text.undoManager?.redo(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
