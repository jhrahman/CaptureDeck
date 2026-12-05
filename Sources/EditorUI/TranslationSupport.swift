import AppKit
import EditorEngine
import Settings
import SwiftUI
@preconcurrency import Translation

/// What Settings say about translating text read from pictures.
public struct TranslationSettings: Equatable, Sendable {
    public static let enabledKey = "translate.enabled"
    public static let targetKey = "translate.target"
    public static let sourceKey = "translate.source"
    public static let copyKey = "translate.copyResult"

    public var enabled: Bool
    /// The language to translate into (a code like "fr").
    public var targetCode: String
    /// The language to translate from, or nil to work it out from the text.
    public var sourceCode: String?
    /// Copy the translation to the clipboard as soon as it is ready.
    public var copiesResult: Bool
    /// Start translating the moment the text window opens (Capture Text → Translate).
    public var startsAutomatically: Bool

    public init(enabled: Bool = true, targetCode: String = TranslationLanguage.forSystem().code, sourceCode: String? = nil,
                copiesResult: Bool = false, startsAutomatically: Bool = false) {
        (self.enabled, self.targetCode, self.sourceCode, self.copiesResult, self.startsAutomatically) = (enabled, targetCode, sourceCode, copiesResult, startsAutomatically)
    }

    /// Reads the values, tolerating a settings registry that does not have them.
    @MainActor
    public init(store: SettingsStore?, startsAutomatically: Bool = false) {
        func known(_ id: String) -> Bool { store?.registry.definition(for: id) != nil }
        guard let store else { self.init(startsAutomatically: startsAutomatically); return }
        let target = known(Self.targetKey) ? store.string(Self.targetKey) : "system"
        let source = known(Self.sourceKey) ? store.string(Self.sourceKey) : "auto"
        self.init(enabled: known(Self.enabledKey) ? store.bool(Self.enabledKey) : true,
                  targetCode: target == "system" || target.isEmpty ? TranslationLanguage.forSystem().code : target,
                  sourceCode: source == "auto" || source.isEmpty ? nil : source,
                  copiesResult: known(Self.copyKey) ? store.bool(Self.copyKey) : false,
                  startsAutomatically: startsAutomatically)
    }

    /// Translation needs macOS 15's on-device translator.
    public static var isSupportedHere: Bool { if #available(macOS 15.0, *) { true } else { false } }
}

/// Something that turns texts into another language. The real one asks Apple's translator; tests use a fake.
@MainActor
protocol TextTranslationRunner: AnyObject {
    /// `source` nil means "work it out". One translation comes back for each text, in the same order.
    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String]
    /// Languages this Mac can translate, or nil when that is not known (the whole list is then offered).
    func supportedLanguageCodes() async -> Set<String>?
    func cancel()
}

/// Why a translation did not happen, in plain words.
enum TranslationFailure: LocalizedError {
    case alreadyInTarget(String)
    case nothingToTranslate
    case unsupportedPair
    case needsDownload
    case other(String)

    var errorDescription: String? {
        switch self {
        case .alreadyInTarget(let name): "This text is already in \(name)."
        case .nothingToTranslate: "There is no text to translate."
        case .unsupportedPair: "This Mac cannot translate between these two languages."
        case .needsDownload: "The language needs to be downloaded first. Choose Translate again and allow the download."
        case .other(let message): message
        }
    }
}

@MainActor
final class TranslationModel: ObservableObject {
    enum Phase: Equatable { case idle, working, done, failed(String) }

    @Published var target: String
    @Published var source: String?              // nil = automatic
    @Published private(set) var phase = Phase.idle
    @Published private(set) var result = ""
    @Published private(set) var detected: String?
    @Published private(set) var languages: [TranslationLanguage] = TranslationLanguage.curated

    let settings: TranslationSettings
    let runner: any TextTranslationRunner
    private var task: Task<Void, Never>?
    var onResult: ((String) -> Void)?

    init(settings: TranslationSettings, runner: any TextTranslationRunner) {
        self.settings = settings
        self.runner = runner
        target = settings.targetCode
        source = settings.sourceCode
    }

    /// The real translator on macOS 15 or later, nil before that.
    static func apple(settings: TranslationSettings) -> TranslationModel? {
        guard settings.enabled, #available(macOS 15.0, *) else { return nil }
        return TranslationModel(settings: settings, runner: AppleTranslationBridge())
    }

    var isWorking: Bool { phase == .working }

    /// Narrows the menus to the languages this Mac supports.
    func loadLanguages() async {
        guard let supported = await runner.supportedLanguageCodes() else { return }
        let usable = TranslationLanguage.curated.filter { language in
            supported.contains { TranslationLanguage.sameLanguage($0, language.code) && (language.primary != "zh" || $0 == language.code) }
        }
        if !usable.isEmpty { languages = usable }
    }

    func name(of code: String) -> String { TranslationLanguage(code).name }

    /// Translates `text` (paragraph by paragraph, so blank lines and numbers stay as they were).
    func translate(_ text: String) {
        task?.cancel()
        let pieces = TranslationSegments.split(text)
        guard !pieces.texts.isEmpty else { phase = .failed(TranslationFailure.nothingToTranslate.localizedDescription); return }
        let from = source ?? LanguageGuess.detect(text)
        detected = source == nil ? from : nil
        if let from, TranslationLanguage.sameLanguage(from, target) {
            phase = .failed(TranslationFailure.alreadyInTarget(name(of: target)).localizedDescription)
            return
        }
        phase = .working
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let translated = try await self.runner.translate(pieces.texts, from: self.source ?? from, to: self.target)
                guard !Task.isCancelled else { return }
                self.result = pieces.joined(with: translated)
                self.phase = .done
                self.onResult?(self.result)
            } catch is CancellationError {
                self.phase = .idle
            } catch {
                self.phase = .failed(Self.describe(error))
            }
        }
    }

    /// Translates several short texts (the lines of a picture) and returns them, for the Replace in Picture action.
    func translateLines(_ texts: [String]) async throws -> [String] {
        try await runner.translate(texts, from: source, to: target)
    }

    func cancel() {
        task?.cancel()
        runner.cancel()
        if phase == .working { phase = .idle }
    }

    nonisolated static func describe(_ error: Error) -> String {
        if let failure = error as? TranslationFailure { return failure.localizedDescription }
        if #available(macOS 15.0, *) {
            if TranslationError.nothingToTranslate ~= error { return TranslationFailure.nothingToTranslate.localizedDescription }
            if TranslationError.unsupportedLanguagePairing ~= error || TranslationError.unsupportedSourceLanguage ~= error
                || TranslationError.unsupportedTargetLanguage ~= error { return TranslationFailure.unsupportedPair.localizedDescription }
            if TranslationError.unableToIdentifyLanguage ~= error { return "The language of this text could not be recognised. Choose it in “From”." }
        }
        return error.localizedDescription
    }
}

// MARK: - Apple's translator

/// Gets a translation session from SwiftUI (which also shows Apple's own "download this language" prompt) and uses it for one request.
@available(macOS 15.0, *)
@MainActor
final class AppleTranslationBridge: ObservableObject, TextTranslationRunner {
    @Published var configuration: TranslationSession.Configuration?
    private var pending: (texts: [String], continuation: CheckedContinuation<[String], Error>)?

    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String] {
        cancel()
        return try await withCheckedThrowingContinuation { continuation in
            pending = (texts, continuation)
            let from = source.map { Locale.Language(identifier: $0) }, to = Locale.Language(identifier: target)
            if var current = configuration, current.source == from, current.target == to {
                current.invalidate()                          // same languages again: ask for a fresh session
                configuration = current
            } else {
                configuration = TranslationSession.Configuration(source: from, target: to)
            }
        }
    }

    /// Called by the view when SwiftUI hands over a session.
    nonisolated func run(_ session: TranslationSession) async {
        guard let request = await takePending() else { return }
        do {
            let batch = request.texts.enumerated().map { TranslationSession.Request(sourceText: $1, clientIdentifier: String($0)) }
            let responses = try await session.translations(from: batch)
            var ordered = request.texts
            for response in responses { if let id = response.clientIdentifier, let index = Int(id), ordered.indices.contains(index) { ordered[index] = response.targetText } }
            request.continuation.resume(returning: ordered)
        } catch {
            request.continuation.resume(throwing: error)
        }
    }

    private func takePending() -> (texts: [String], continuation: CheckedContinuation<[String], Error>)? {
        defer { pending = nil }
        return pending
    }

    func cancel() {
        guard let request = pending else { return }
        pending = nil
        request.continuation.resume(throwing: CancellationError())
    }

    func supportedLanguageCodes() async -> Set<String>? { await Self.fetchSupportedCodes() }

    /// Whether the language pair is already installed (so it can be used without any prompt).
    nonisolated static func status(from source: String, to target: String) async -> Bool {
        await LanguageAvailability().status(from: Locale.Language(identifier: source), to: Locale.Language(identifier: target)) == .installed
    }

    private nonisolated static func fetchSupportedCodes() async -> Set<String> {
        let languages = await LanguageAvailability().supportedLanguages
        return Set(languages.map { language -> String in
            let code = language.languageCode?.identifier ?? language.minimalIdentifier
            if code == "zh" { return "zh-" + (language.script?.identifier ?? "Hans") }
            return code
        })
    }
}

/// Puts the SwiftUI side of the bridge in a view (a no-op before macOS 15).
struct TranslationHost: ViewModifier {
    let model: TranslationModel?

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *), let bridge = model?.runner as? AppleTranslationBridge {
            content.modifier(BridgeHost(bridge: bridge))
        } else {
            content
        }
    }
}

@available(macOS 15.0, *)
private struct BridgeHost: ViewModifier {
    @ObservedObject var bridge: AppleTranslationBridge
    func body(content: Content) -> some View {
        content.translationTask(bridge.configuration) { session in await bridge.run(session) }
    }
}

// MARK: - The panel

/// The Translate controls and the translated text, shown under the recognised text.
struct TranslatePanel: View {
    @ObservedObject var model: TranslationModel
    let original: String
    var replaceInPicture: (() async -> Void)?
    let copy: (String) -> Void
    @State private var replacing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("From").font(.caption).foregroundStyle(.secondary)
                Picker("From", selection: Binding(get: { model.source ?? "" }, set: { model.source = $0.isEmpty ? nil : $0 })) {
                    Text("Detect language").tag("")
                    Divider()
                    ForEach(model.languages) { Text($0.name).tag($0.code) }
                }.labelsHidden().frame(width: 150)
                Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
                Text("To").font(.caption).foregroundStyle(.secondary)
                Picker("To", selection: $model.target) {
                    ForEach(model.languages) { Text($0.name).tag($0.code) }
                }.labelsHidden().frame(width: 150)
                Spacer()
                if model.isWorking {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { model.cancel() }
                } else {
                    Button("Translate") { model.translate(original) }.keyboardShortcut("t", modifiers: .command)
                        .disabled(original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("Translate the text above on this Mac (⌘T)")
                }
            }
            if let detected = model.detected, model.phase != .idle {
                Text("Detected: \(model.name(of: detected))").font(.caption).foregroundStyle(.secondary)
            }
            switch model.phase {
            case .idle, .working:
                EmptyView()
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            case .done:
                ReadOnlyText(text: model.result)
                    .frame(minHeight: 90)
                    .accessibilityLabel("Translated text")
                HStack {
                    Button("Copy Translation") { copy(model.result) }
                    if let replaceInPicture {
                        Button {
                            replacing = true
                            Task { await replaceInPicture(); replacing = false }
                        } label: { Text(replacing ? "Replacing…" : "Replace Text in Picture") }
                            .disabled(replacing)
                            .help("Erase the text in the picture and write its translation in the same place. One Undo brings it back.")
                    }
                    Spacer()
                    Text("Translated on this Mac").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .task { await model.loadLanguages() }
    }
}

/// Selectable text that cannot be edited.
private struct ReadOnlyText: View {
    let text: String
    var body: some View {
        ScrollView {
            Text(text).textSelection(.enabled).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.18)))
    }
}
