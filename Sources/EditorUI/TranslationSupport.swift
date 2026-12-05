import AppKit
import EditorEngine
import Settings
import SwiftUI
@preconcurrency import Translation

/// Where translating happens.
public enum TranslationEngine: String, CaseIterable, Sendable {
    /// Apple's translator when the language is already on this Mac (private, offline), and the online one when it is not, so
    /// there is never a download to wait for. Going online is asked about once.
    case automatic
    /// Apple's translator on this Mac only. Private, works offline, but each language is downloaded once.
    case apple
    /// A free online translator (MyMemory). Nothing to download, but the text is sent over the internet.
    case online

    public var title: String {
        switch self {
        case .automatic: "Automatic: on this Mac if the language is installed, otherwise online"
        case .apple: "On this Mac only (Apple), private, may need a download"
        case .online: "Online only (MyMemory), no download"
        }
    }
}

/// What Settings say about translating text read from pictures.
public struct TranslationSettings {
    public static let enabledKey = "translate.enabled"
    public static let engineKey = "translate.engine"
    public static let onlineAgreedKey = "translate.onlineAgreed"
    public static let targetKey = "translate.target"
    public static let sourceKey = "translate.source"
    public static let copyKey = "translate.copyResult"

    public var enabled: Bool
    public var engine: TranslationEngine
    /// The language to translate into (a code like "fr").
    public var targetCode: String
    /// The language to translate from, or nil to work it out from the text.
    public var sourceCode: String?
    /// Copy the translation to the clipboard as soon as it is ready.
    public var copiesResult: Bool
    /// Start translating the moment the text window opens (Capture Text → Translate).
    public var startsAutomatically: Bool
    /// The user has agreed to send text to the online translator when a language is not on this Mac.
    public var onlineAgreed: Bool
    /// Remembers the engine the user chose in the panel, and their agreement, in Settings.
    var persistEngine: (@MainActor (TranslationEngine) -> Void)?
    var persistOnlineAgreed: (@MainActor (Bool) -> Void)?

    public init(enabled: Bool = true, engine: TranslationEngine = .automatic, onlineAgreed: Bool = false, targetCode: String = TranslationLanguage.forSystem().code,
                sourceCode: String? = nil, copiesResult: Bool = false, startsAutomatically: Bool = false) {
        (self.enabled, self.engine, self.onlineAgreed, self.targetCode, self.sourceCode, self.copiesResult, self.startsAutomatically) =
            (enabled, engine, onlineAgreed, targetCode, sourceCode, copiesResult, startsAutomatically)
    }

    /// Reads the values, tolerating a settings registry that does not have them.
    @MainActor
    public init(store: SettingsStore?, startsAutomatically: Bool = false) {
        func known(_ id: String) -> Bool { store?.registry.definition(for: id) != nil }
        guard let store else { self.init(startsAutomatically: startsAutomatically); return }
        let target = known(Self.targetKey) ? store.string(Self.targetKey) : "system"
        let source = known(Self.sourceKey) ? store.string(Self.sourceKey) : "auto"
        self.init(enabled: known(Self.enabledKey) ? store.bool(Self.enabledKey) : true,
                  engine: known(Self.engineKey) ? (TranslationEngine(rawValue: store.string(Self.engineKey)) ?? .automatic) : .automatic,
                  onlineAgreed: known(Self.onlineAgreedKey) ? store.bool(Self.onlineAgreedKey) : false,
                  targetCode: target == "system" || target.isEmpty ? TranslationLanguage.forSystem().code : target,
                  sourceCode: source == "auto" || source.isEmpty ? nil : source,
                  copiesResult: known(Self.copyKey) ? store.bool(Self.copyKey) : false,
                  startsAutomatically: startsAutomatically)
        if known(Self.engineKey) { persistEngine = { [weak store] engine in store?.set(engine.rawValue, for: Self.engineKey) } }
        if known(Self.onlineAgreedKey) { persistOnlineAgreed = { [weak store] agreed in store?.set(agreed, for: Self.onlineAgreedKey) } }
    }

    /// Apple's translator needs macOS 15. (The online one works everywhere.)
    public static var isAppleAvailable: Bool { if #available(macOS 15.0, *) { true } else { false } }
}

/// Something that turns texts into another language. The real one asks Apple's translator; tests use a fake.
@MainActor
protocol TextTranslationRunner: AnyObject {
    /// `source` nil means "work it out". One translation comes back for each text, in the same order.
    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String]
    /// Languages this Mac can translate, or nil when that is not known (the whole list is then offered).
    func supportedLanguageCodes() async -> Set<String>?
    func cancel()
    /// Whether this pair of languages is already on this Mac, so translating needs no download. (Only Apple's translator has the question.)
    func isInstalled(from source: String?, to target: String, sample: String) async -> Bool
    /// Called with true while a language is being downloaded (macOS shows its own prompt for that), and false when that is over.
    var onDownloadChange: ((Bool) -> Void)? { get set }
}

/// Why a translation did not happen, in plain words.
enum TranslationFailure: LocalizedError {
    case alreadyInTarget(String)
    case nothingToTranslate
    case unsupportedPair
    case needsDownload
    case downloadNotFinished
    case other(String)

    var errorDescription: String? {
        switch self {
        case .alreadyInTarget(let name): "This text is already in \(name)."
        case .nothingToTranslate: "There is no text to translate."
        case .unsupportedPair: "This Mac cannot translate between these two languages."
        case .needsDownload: "The language needs to be downloaded first. Choose Translate again and allow the download."
        case .downloadNotFinished:
            "The language download did not finish. Allow it when macOS asks, or add the language yourself in System Settings → General → Language & Region → Translation Languages, then try again."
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
    /// A language is being downloaded (macOS shows its prompt).
    @Published private(set) var isDownloading = false
    /// The last failure is about a missing language, so the panel offers to open the Translation Languages settings.
    @Published private(set) var offersLanguageSettings = false
    private var cancelledByUser = false

    let settings: TranslationSettings
    private(set) var runner: any TextTranslationRunner
    /// Which translator is in use now.
    @Published private(set) var engine: TranslationEngine
    /// The online translator is what will run, but the user has not agreed to send text over the internet yet.
    private var needsConsent: Bool
    /// The panel asks "send this text to the online translator?"
    @Published var awaitingConsent = false
    private var waitingText: String?
    /// How the translator is chosen: `.automatic` picks Apple's or the online one for each translation; the others use `runner` as it is.
    let mode: TranslationEngine
    private let appleRunner: (any TextTranslationRunner)?
    private lazy var onlineRunner: any TextTranslationRunner = makeOnlineRunner()
    /// The user has agreed to use the online translator when a language is not on this Mac.
    private(set) var onlineAgreed: Bool
    /// Makes the online translator (replaced in tests, which must never touch the network).
    private let makeOnlineRunner: () -> any TextTranslationRunner
    private var task: Task<Void, Never>?
    var onResult: ((String) -> Void)?

    init(settings: TranslationSettings, runner: any TextTranslationRunner, engine: TranslationEngine = .apple, needsConsent: Bool = false,
         mode: TranslationEngine = .apple, appleRunner: (any TextTranslationRunner)? = nil,
         onlineRunner: @escaping () -> any TextTranslationRunner = { OnlineTranslationRunner() }) {
        makeOnlineRunner = onlineRunner
        self.mode = mode
        self.appleRunner = appleRunner
        onlineAgreed = settings.onlineAgreed
        self.settings = settings
        self.runner = runner
        self.engine = engine
        self.needsConsent = needsConsent
        target = settings.targetCode
        source = settings.sourceCode
        runner.onDownloadChange = { [weak self] downloading in self?.isDownloading = downloading }
        appleRunner?.onDownloadChange = { [weak self] downloading in self?.isDownloading = downloading }
    }

    /// The translator the settings ask for, or nil when translating is switched off. Where Apple's translator does not exist (before
    /// macOS 15) the online one is offered, and nothing is sent until the user agrees.
    static func make(settings: TranslationSettings, appleAvailable: Bool = TranslationSettings.isAppleAvailable,
                     appleRunner makeApple: (() -> any TextTranslationRunner)? = nil,
                     onlineRunner: @escaping () -> any TextTranslationRunner = { OnlineTranslationRunner() }) -> TranslationModel? {
        guard settings.enabled else { return nil }
        if settings.engine == .automatic {
            // Apple's translator is used when the language is already installed; otherwise the online one, after the user agreed once.
            var apple: (any TextTranslationRunner)?
            if let makeApple { apple = makeApple() }
            else if appleAvailable, #available(macOS 15.0, *) { apple = AppleTranslationBridge() }
            return TranslationModel(settings: settings, runner: apple ?? onlineRunner(), engine: apple == nil ? .online : .apple,
                                    mode: .automatic, appleRunner: apple, onlineRunner: onlineRunner)
        }
        if settings.engine == .online { return TranslationModel(settings: settings, runner: onlineRunner(), engine: .online, mode: .online, onlineRunner: onlineRunner) }
        if let makeApple { return TranslationModel(settings: settings, runner: makeApple(), engine: .apple, onlineRunner: onlineRunner) }
        if appleAvailable, #available(macOS 15.0, *) {
            return TranslationModel(settings: settings, runner: AppleTranslationBridge(), engine: .apple, onlineRunner: onlineRunner)
        }
        return TranslationModel(settings: settings, runner: onlineRunner(), engine: .online, needsConsent: true, onlineRunner: onlineRunner)
    }

    /// The runner that has the SwiftUI side (Apple's), for the view that hosts it.
    var hostRunner: any TextTranslationRunner { appleRunner ?? runner }

    /// Whether the online translator is the one in use (so the panel says where the text goes).
    var isOnline: Bool { engine == .online }

    /// The user agreed to use the online translator: switch to it, remember the choice, and translate what was waiting.
    func chooseOnline() {
        awaitingConsent = false
        if mode == .automatic {
            // Agreed once: from now on a language that is not on this Mac goes online without asking. The engine setting stays Automatic.
            onlineAgreed = true
            settings.persistOnlineAgreed?(true)
            languages = TranslationLanguage.curated
            offersLanguageSettings = false
            if let text = waitingText { waitingText = nil; translate(text) }
            return
        }
        if !isOnline || needsConsent { runner.cancel(); runner = makeOnlineRunner() }
        needsConsent = false
        runner.onDownloadChange = { [weak self] downloading in self?.isDownloading = downloading }
        engine = .online
        languages = TranslationLanguage.curated
        settings.persistEngine?(.online)
        offersLanguageSettings = false
        if let text = waitingText { waitingText = nil; translate(text) }
    }

    /// Asks for permission to use the online translator for `text` (the panel shows the question).
    func requestOnline(for text: String) {
        waitingText = text
        awaitingConsent = true
    }

    func declineOnline() { awaitingConsent = false; waitingText = nil }

    var isWorking: Bool { phase == .working }

    /// Narrows the menus to the languages this Mac supports.
    func loadLanguages() async {
        if mode == .automatic { return }                // the online translator handles every language in the menu
        guard let supported = await runner.supportedLanguageCodes() else { return }
        let usable = TranslationLanguage.curated.filter { language in
            supported.contains { TranslationLanguage.sameLanguage($0, language.code) && (language.primary != "zh" || $0 == language.code) }
        }
        if !usable.isEmpty { languages = usable }
    }

    func name(of code: String) -> String { TranslationLanguage(code).name }

    /// Works out the language of `text` right away (before anything is translated), so the window can show it. Nothing when a
    /// language was chosen by hand, or when the text is too short to tell.
    func refreshDetection(for text: String) {
        detected = source == nil ? LanguageGuess.detect(text) : nil
    }

    /// The language to show next to the original text: the one chosen, or the one detected.
    var originalLanguage: (code: String, wasDetected: Bool)? {
        if let source { return (source, false) }
        if let detected { return (detected, true) }
        return nil
    }

    /// Translates `text` (paragraph by paragraph, so blank lines and numbers stay as they were).
    func translate(_ text: String) {
        if needsConsent { requestOnline(for: text); return }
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
        cancelledByUser = false
        offersLanguageSettings = false
        task = Task { [weak self] in
            guard let self else { return }
            let from = self.source ?? from
            if self.mode == .automatic {
                // Apple's translator only when it needs no download; everything else goes online (after the user agreed once).
                let installed = await self.appleRunner?.isInstalled(from: from, to: self.target, sample: String(text.prefix(400))) ?? false
                guard !Task.isCancelled else { return }
                if installed, let apple = self.appleRunner {
                    await self.attempt(apple, as: .apple, pieces: pieces, from: from, text: text, fallsBackOnline: true)
                } else {
                    await self.goOnline(pieces: pieces, from: from, text: text)
                }
            } else {
                await self.attempt(self.runner, as: self.engine, pieces: pieces, from: from, text: text, fallsBackOnline: false)
            }
        }
    }

    /// Translates with the online translator, or asks first if the user has not agreed to that yet.
    private func goOnline(pieces: TranslationSegments, from: String?, text: String) async {
        guard onlineAgreed else { phase = .idle; requestOnline(for: text); return }
        await attempt(onlineRunner, as: .online, pieces: pieces, from: from, text: text, fallsBackOnline: false)
    }

    private func attempt(_ translator: any TextTranslationRunner, as used: TranslationEngine, pieces: TranslationSegments, from: String?,
                         text: String, fallsBackOnline: Bool) async {
        runner = translator
        engine = used
        do {
            let translated = try await translator.translate(pieces.texts, from: from, to: target)
            guard !Task.isCancelled else { return }
            result = pieces.joined(with: translated)
            phase = .done
            onResult?(result)
        } catch {
            isDownloading = false
            // Cancel pressed by the user: quietly stop.
            if Self.isCancellation(error), cancelledByUser || Task.isCancelled { phase = .idle; return }
            // Apple's translator failing is not the end: the online one can do it, if the user has agreed to that.
            if fallsBackOnline { await goOnline(pieces: pieces, from: from, text: text); return }
            // Anything else that ends in "cancelled" is the system giving up on a language download, which has to be said.
            offersLanguageSettings = Self.isCancellation(error) || Self.isLanguageProblem(error)
            phase = .failed(Self.describe(error))
        }
    }

    /// Translates several short texts (the lines of a picture) and returns them, for the Replace in Picture action.
    func translateLines(_ texts: [String]) async throws -> [String] {
        try await runner.translate(texts, from: source, to: target)
    }

    func cancel() {
        cancelledByUser = true
        task?.cancel()
        runner.cancel()
        appleRunner?.cancel()
        isDownloading = false
        if phase == .working { phase = .idle }
    }

    /// Opens System Settings at Language & Region, where Translation Languages can be added by hand.
    func openLanguageSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    /// "The operation was cancelled": Swift's own cancellation, or Cocoa's user-cancelled error (what a dismissed download gives).
    nonisolated static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let ns = error as NSError
        return ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError
    }

    nonisolated static func isLanguageProblem(_ error: Error) -> Bool {
        if let failure = error as? TranslationFailure { if case .needsDownload = failure { return true }; if case .downloadNotFinished = failure { return true } }
        if #available(macOS 15.0, *) {
            if TranslationError.unsupportedLanguagePairing ~= error || TranslationError.unsupportedSourceLanguage ~= error
                || TranslationError.unsupportedTargetLanguage ~= error { return true }
            if #available(macOS 26.0, *), TranslationError.notInstalled ~= error { return true }
        }
        return false
    }

    nonisolated static func describe(_ error: Error) -> String {
        if let failure = error as? TranslationFailure { return failure.localizedDescription }
        if isCancellation(error) { return TranslationFailure.downloadNotFinished.localizedDescription }
        if #available(macOS 15.0, *) {
            if #available(macOS 26.0, *), TranslationError.notInstalled ~= error { return TranslationFailure.needsDownload.localizedDescription }
            if TranslationError.nothingToTranslate ~= error { return TranslationFailure.nothingToTranslate.localizedDescription }
            if TranslationError.unsupportedLanguagePairing ~= error || TranslationError.unsupportedSourceLanguage ~= error
                || TranslationError.unsupportedTargetLanguage ~= error { return TranslationFailure.unsupportedPair.localizedDescription }
            if TranslationError.unableToIdentifyLanguage ~= error { return "The language of this text could not be recognised. Choose it in “From”." }
        }
        let ns = error as NSError
        return "\(error.localizedDescription) (\(ns.domain) \(ns.code))"          // the code helps when something unexpected happens
    }
}

// MARK: - The online translator

/// The free online translator (MyMemory). Needs no download, no account and no key.
@MainActor
final class OnlineTranslationRunner: TextTranslationRunner {
    private let translator: MyMemoryTranslator
    var onDownloadChange: ((Bool) -> Void)?

    init(translator: MyMemoryTranslator = MyMemoryTranslator()) { self.translator = translator }

    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String] {
        try await translator.translate(texts, from: source, to: target)
    }
    func supportedLanguageCodes() async -> Set<String>? { nil }          // it handles every language in the menu
    func isInstalled(from source: String?, to target: String, sample: String) async -> Bool { false }
    func cancel() {}                                                    // the model cancels the task, which stops the requests
}

// MARK: - Apple's translator

/// Gets a translation session from SwiftUI (which also shows Apple's own "download this language" prompt) and uses it for one request.
@available(macOS 15.0, *)
@MainActor
final class AppleTranslationBridge: ObservableObject, TextTranslationRunner {
    @Published var configuration: TranslationSession.Configuration?
    var onDownloadChange: ((Bool) -> Void)?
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
            // A language that is not on this Mac yet is downloaded first, on purpose and with the status shown, so a prompt that
            // is dismissed is reported as that and not as a failed translation.
            if let from = session.sourceLanguage, let to = session.targetLanguage,
               await LanguageAvailability().status(from: from, to: to) == .supported {
                await setDownloading(true)
                do { try await session.prepareTranslation() } catch { await setDownloading(false); throw error }
                await setDownloading(false)
            }
            let batch = request.texts.enumerated().map { TranslationSession.Request(sourceText: $1, clientIdentifier: String($0)) }
            let responses = try await session.translations(from: batch)
            var ordered = request.texts
            for response in responses { if let id = response.clientIdentifier, let index = Int(id), ordered.indices.contains(index) { ordered[index] = response.targetText } }
            request.continuation.resume(returning: ordered)
        } catch {
            request.continuation.resume(throwing: error)
        }
    }

    private func setDownloading(_ downloading: Bool) { onDownloadChange?(downloading) }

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

    func isInstalled(from source: String?, to target: String, sample: String) async -> Bool {
        await Self.installed(from: source, to: target, sample: sample)
    }

    nonisolated static func installed(from source: String?, to target: String, sample: String) async -> Bool {
        let availability = LanguageAvailability()
        let to = Locale.Language(identifier: target)
        if let source { return await availability.status(from: Locale.Language(identifier: source), to: to) == .installed }
        return ((try? await availability.status(for: sample, to: to)) ?? .unsupported) == .installed
    }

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
        if #available(macOS 15.0, *), let bridge = model?.hostRunner as? AppleTranslationBridge {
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

/// The language pickers and the Translate button.
struct TranslateControls: View {
    @ObservedObject var model: TranslationModel
    let original: String

    var body: some View {
        HStack(spacing: 8) {
            Text("From").font(.caption).foregroundStyle(.secondary)
            Picker("From", selection: Binding(get: { model.source ?? "" }, set: { model.source = $0.isEmpty ? nil : $0 })) {
                Text(model.detected.map { "Detected: \(model.name(of: $0))" } ?? "Detect language").tag("")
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
                Text(model.isDownloading ? "Downloading the language…" : "Translating…").font(.caption).foregroundStyle(.secondary)
                Button("Cancel") { model.cancel() }
            } else {
                Button("Translate") { model.translate(original) }.keyboardShortcut("t", modifiers: .command)
                    .disabled(original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Translate the original text above (⌘T)")
            }
        }
        .task { await model.loadLanguages() }
    }
}

/// Redraws its content whenever the model changes. (A view that only holds the model in a plain property is not told when it changes.)
struct ObservingModel<Content: View>: View {
    @ObservedObject var model: TranslationModel
    @ViewBuilder var content: (TranslationModel) -> Content
    var body: some View { content(model) }
}

/// The language of a text, as a tag. A detected language is highlighted, so it is plain that CaptureDeck worked it out.
struct LanguageChip: View {
    let name: String
    let detected: Bool

    var body: some View {
        HStack(spacing: 4) {
            if detected { Image(systemName: "sparkles").font(.system(size: 10, weight: .semibold)) }
            Text(name).font(.system(size: 12, weight: .semibold))
            if detected { Text("detected").font(.system(size: 10, weight: .medium)).opacity(0.8) }
        }
        .foregroundStyle(detected ? Color.accentColor : Color.primary)
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(Capsule().fill(detected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.10)))
        .overlay(Capsule().strokeBorder(detected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detected ? "Language: \(name), detected automatically" : "Language: \(name)")
    }
}

/// What the Translation box shows: the result, or what is happening, or what went wrong.
struct TranslationOutput: View {
    @ObservedObject var model: TranslationModel
    let original: String
    var replaceInPicture: (() async -> Void)?
    @State private var replacing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.phase {
            case .done:
                ReadOnlyText(text: model.result)
                    .frame(minHeight: 120)
                    .accessibilityLabel("Translated text")
                HStack {
                    if let replaceInPicture {
                        Button {
                            replacing = true
                            Task { await replaceInPicture(); replacing = false }
                        } label: { Label(replacing ? "Replacing…" : "Replace Text in Picture", systemImage: "character.cursor.ibeam") }
                            .disabled(replacing)
                            .help("Erase the text in the picture and write its translation in the same place. One Undo brings it back.")
                    }
                    Spacer()
                    Label(model.isOnline ? "Translated online by MyMemory" : "Translated on this Mac",
                          systemImage: model.isOnline ? "globe" : "desktopcomputer")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .failed(let message):
                placeholder {
                    Label(message, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.offersLanguageSettings {
                        HStack {
                            if !model.isOnline {
                                Button("Translate Online Instead…") { model.requestOnline(for: original) }
                                    .help("Translates without downloading anything, by sending this text to a free online translator")
                            }
                            Button("Open Translation Language Settings") { model.openLanguageSettings() }
                        }.controlSize(.small)
                    }
                }
            case .working:
                placeholder {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(model.isDownloading ? "Downloading the language…" : "Translating…").foregroundStyle(.secondary)
                    }
                }
            case .idle:
                placeholder {
                    Text("The translation will appear here.").foregroundStyle(.secondary)
                }
            }
        }
        .confirmationDialog("Send this text to an online translator?", isPresented: $model.awaitingConsent, titleVisibility: .visible) {
            Button("Use Online Translation") { model.chooseOnline() }
            Button("Cancel", role: .cancel) { model.declineOnline() }
        } message: {
            Text("The original text above is sent over the internet to MyMemory (translated.net) to be translated, and nothing else is sent. Nothing needs downloading. Your choice is remembered; change it in Settings → Editor → Translation.")
        }
    }

    private func placeholder<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .font(.callout)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

/// A box in the text window: its name, the language, and the one button that copies exactly what is inside it.
struct TextSection<Content: View>: View {
    let title: String
    let language: String?
    /// The language was worked out by the app, not chosen (it is highlighted).
    var languageDetected = false
    let copyTitle: String
    let copied: Bool
    let canCopy: Bool
    /// The main action of the window right now (drawn filled, and answers ⌘↩).
    let primary: Bool
    let copyHelp: String
    let copy: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                if let language { LanguageChip(name: language, detected: languageDetected) }
                Spacer()
                CopyButton(title: copyTitle, copied: copied, enabled: canCopy, primary: primary, help: copyHelp, action: copy)
            }
            content
        }
    }
}

/// "Copy Original" / "Copy Translation": always says what it copies, and says "Copied" once it has.
struct CopyButton: View {
    let title: String
    let copied: Bool
    let enabled: Bool
    let primary: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        let label = Label(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
            .frame(minWidth: 138)                         // the button does not change width when it says "Copied"
        Group {
            if primary && !copied {
                Button(action: action) { label }.buttonStyle(.borderedProminent)
            } else {
                Button(action: action) { label }.buttonStyle(.bordered).tint(copied ? .green : nil)
            }
        }
        .controlSize(.regular)
        .disabled(!enabled)
        .keyboardShortcut(primary ? KeyboardShortcut(.return, modifiers: .command) : nil)
        .help(help)
        .accessibilityLabel(copied ? "\(title), done" : title)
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
