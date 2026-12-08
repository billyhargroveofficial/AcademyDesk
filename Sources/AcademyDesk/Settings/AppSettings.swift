import AcademyDeskCore
import AppKit
import Foundation
import Observation

public enum CalculatorDisplayMode: String, CaseIterable, Sendable {
    case collapsed
    case compact
    case scientific

    public var next: CalculatorDisplayMode {
        switch self {
        case .collapsed: return .compact
        case .compact: return .scientific
        case .scientific: return .collapsed
        }
    }
}

public enum CalculatorDockSide: String, CaseIterable, Sendable {
    case left
    case right

    public var toggled: CalculatorDockSide {
        self == .left ? .right : .left
    }
}

public enum AIAssistantProvider: String, Codable, CaseIterable, Sendable {
    case chatgpt
    case gemini

    public var title: String {
        switch self {
        case .chatgpt: return "ChatGPT"
        case .gemini: return "Gemini"
        }
    }

    public var homeURL: URL {
        switch self {
        case .chatgpt: return URL(string: "https://chatgpt.com")!
        case .gemini: return URL(string: "https://gemini.google.com/app")!
        }
    }
}

public enum EraserKind: String, Codable, CaseIterable, Sendable {
    case object
    case partial

    public var title: String {
        switch self {
        case .object: return "Целый штрих"
        case .partial: return "Часть штриха"
        }
    }
}

@MainActor
@Observable
public final class AppSettings {
    public static let shared = AppSettings()

    private let defaults: UserDefaults

    public var isDarkMode: Bool {
        didSet { defaults.set(isDarkMode, forKey: "ad.isDarkMode") }
    }

    public var isTranslationEnabled: Bool {
        didSet { defaults.set(isTranslationEnabled, forKey: "ad.isTranslationEnabled") }
    }

    public var deepSeekModel: String {
        didSet { defaults.set(deepSeekModel, forKey: "ad.deepSeekModel") }
    }

    public var targetLang: String {
        didSet { defaults.set(targetLang, forKey: "ad.targetLang") }
    }

    public var calculatorMode: CalculatorDisplayMode {
        didSet {
            defaults.set(calculatorMode.rawValue, forKey: "ad.calculatorMode")
            if calculatorMode != .collapsed {
                lastOpenCalculatorMode = calculatorMode
            }
        }
    }

    public var lastOpenCalculatorMode: CalculatorDisplayMode {
        didSet { defaults.set(lastOpenCalculatorMode.rawValue, forKey: "ad.lastOpenCalculatorMode") }
    }

    public var calculatorDockSide: CalculatorDockSide {
        didSet { defaults.set(calculatorDockSide.rawValue, forKey: "ad.calculatorDockSide") }
    }

    public var webPageZoom: Double {
        didSet { defaults.set(webPageZoom, forKey: "ad.webPageZoom") }
    }

    public var academyIslandWidth: Double {
        didSet { defaults.set(academyIslandWidth, forKey: "ad.academyIslandWidth") }
    }

    public var referenceIslandWidth: Double {
        didSet { defaults.set(referenceIslandWidth, forKey: "ad.referenceIslandWidth") }
    }

    public var calculatorIslandWidth: Double {
        didSet { defaults.set(calculatorIslandWidth, forKey: "ad.calculatorIslandWidth") }
    }

    public var scientificCalcHeight: Double {
        didSet { defaults.set(scientificCalcHeight, forKey: "ad.scientificCalcHeight") }
    }

    public var isAIAssistantOpen: Bool {
        didSet { defaults.set(isAIAssistantOpen, forKey: "ad.isAIAssistantOpen") }
    }

    public var aiAssistantProvider: AIAssistantProvider {
        didSet { defaults.set(aiAssistantProvider.rawValue, forKey: "ad.aiAssistantProvider") }
    }

    public var aiIslandWidth: Double {
        didSet { defaults.set(aiIslandWidth, forKey: "ad.aiIslandWidth") }
    }

    public var aiIslandSplitHeight: Double {
        didSet { defaults.set(aiIslandSplitHeight, forKey: "ad.aiIslandSplitHeight") }
    }

    public var gridStyle: CanvasGridStyle {
        didSet { defaults.set(gridStyle.rawValue, forKey: "ad.gridStyle") }
    }

    public var penWidth: Double {
        didSet { defaults.set(penWidth, forKey: "ad.penWidth") }
    }

    public var inkColor: InkColorID {
        didSet { defaults.set(inkColor.rawValue, forKey: "ad.inkColor") }
    }

    public var eraserKind: EraserKind {
        didSet { defaults.set(eraserKind.rawValue, forKey: "ad.eraserKind") }
    }

    public var boardsFolderPath: String {
        didSet { defaults.set(boardsFolderPath, forKey: "ad.boardsFolderPath") }
    }

    public var activeLessonID: UUID? {
        get { defaults.string(forKey: "ad.activeLessonID").flatMap(UUID.init) }
        set {
            if let newValue {
                defaults.set(newValue.uuidString, forKey: "ad.activeLessonID")
            } else {
                defaults.removeObject(forKey: "ad.activeLessonID")
            }
        }
    }

    public var boardsFolderURL: URL {
        let trimmed = boardsFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return URL(fileURLWithPath: trimmed, isDirectory: true)
        }
        return BoardLibraryStore.defaultRootURL()
    }

    /// True when constructed via `makeForTesting()` — skips Keychain and legacy user-folder migration!
    public let isTestInstance: Bool

    public var hasDeepSeekKey: Bool = false
    public var translationInFlight: Int = 0
    public var translationError: String = ""
    public var currentLessonTitle: String = "MathAcademy"
    public var cachedTranslationsCount: Int = 0
    public var studyProgress: StudyProgressSnapshot? {
        didSet {
            if let snap = studyProgress, let data = try? JSONEncoder().encode(snap) {
                defaults.set(data, forKey: "ad.studyProgress")
            } else {
                defaults.removeObject(forKey: "ad.studyProgress")
            }
        }
    }

    public static func makeForTesting(boardsFolderURL: URL? = nil) -> AppSettings {
        let suiteName = "local.billy.academydesk.tests.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName) ?? UserDefaults()
        let tempBase = ProcessInfo.processInfo.environment["ACADEMYDESK_TEST_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
        let folder = boardsFolderURL ?? tempBase.appendingPathComponent(
            "ad-test-boards-\(UUID().uuidString)",
            isDirectory: true
        )
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return AppSettings(defaults: isolatedDefaults, loadKeychain: false, overrideBoardsFolder: folder, isTestInstance: true)
    }

    private init(
        defaults: UserDefaults = .standard,
        loadKeychain: Bool = true,
        overrideBoardsFolder: URL? = nil,
        isTestInstance: Bool = false
    ) {
        self.defaults = defaults
        self.isTestInstance = isTestInstance

        if defaults.object(forKey: "ad.isDarkMode") == nil {
            self.isDarkMode = true
        } else {
            self.isDarkMode = defaults.bool(forKey: "ad.isDarkMode")
        }

        if defaults.object(forKey: "ad.isTranslationEnabled") == nil {
            self.isTranslationEnabled = true
        } else {
            self.isTranslationEnabled = defaults.bool(forKey: "ad.isTranslationEnabled")
        }

        self.deepSeekModel = defaults.string(forKey: "ad.deepSeekModel") ?? "deepseek-chat"
        self.targetLang = defaults.string(forKey: "ad.targetLang") ?? "русский"

        if let rawLast = defaults.string(forKey: "ad.lastOpenCalculatorMode"),
           let lastMode = CalculatorDisplayMode(rawValue: rawLast),
           lastMode != .collapsed {
            self.lastOpenCalculatorMode = lastMode
        } else {
            self.lastOpenCalculatorMode = .scientific
        }

        if let raw = defaults.string(forKey: "ad.calculatorMode"),
           let mode = CalculatorDisplayMode(rawValue: raw) {
            self.calculatorMode = mode
            if mode != .collapsed { self.lastOpenCalculatorMode = mode }
        } else {
            self.calculatorMode = .scientific
            self.lastOpenCalculatorMode = .scientific
        }

        if let rawSide = defaults.string(forKey: "ad.calculatorDockSide"),
           let side = CalculatorDockSide(rawValue: rawSide) {
            self.calculatorDockSide = side
        } else {
            self.calculatorDockSide = .left
        }

        let zoom = defaults.double(forKey: "ad.webPageZoom")
        self.webPageZoom = zoom > 0.4 ? zoom : 1.0

        let acadW = defaults.double(forKey: "ad.academyIslandWidth")
        self.academyIslandWidth = acadW >= 256 ? acadW : 500

        let refW = defaults.double(forKey: "ad.referenceIslandWidth")
        self.referenceIslandWidth = refW >= 256 ? refW : 420

        let calcW = defaults.double(forKey: "ad.calculatorIslandWidth")
        self.calculatorIslandWidth = calcW >= 280 ? calcW : 460

        let calcH = defaults.double(forKey: "ad.scientificCalcHeight")
        self.scientificCalcHeight = calcH >= 240 ? calcH : 316

        self.isAIAssistantOpen = defaults.bool(forKey: "ad.isAIAssistantOpen")
        if let rawAI = defaults.string(forKey: "ad.aiAssistantProvider"),
           let provider = AIAssistantProvider(rawValue: rawAI) {
            self.aiAssistantProvider = provider
        } else {
            self.aiAssistantProvider = .chatgpt
        }
        let aiW = defaults.double(forKey: "ad.aiIslandWidth")
        self.aiIslandWidth = aiW >= 280 ? aiW : 420
        let aiH = defaults.double(forKey: "ad.aiIslandSplitHeight")
        self.aiIslandSplitHeight = aiH >= 220 ? aiH : 400

        if let rawGrid = defaults.string(forKey: "ad.gridStyle"),
           let g = CanvasGridStyle(rawValue: rawGrid) {
            self.gridStyle = g
        } else {
            self.gridStyle = .dots
        }

        let pw = defaults.double(forKey: "ad.penWidth")
        self.penWidth = pw >= 1.0 ? pw : 2.5

        if let rawCol = defaults.string(forKey: "ad.inkColor"),
           let c = InkColorID(rawValue: rawCol) {
            self.inkColor = c
        } else {
            self.inkColor = .primary
        }

        if let rawEr = defaults.string(forKey: "ad.eraserKind"),
           let er = EraserKind(rawValue: rawEr) {
            self.eraserKind = er
        } else {
            self.eraserKind = .object
        }

        if let overrideBoardsFolder {
            self.boardsFolderPath = overrideBoardsFolder.path
        } else {
            let savedFolder = defaults.string(forKey: "ad.boardsFolderPath") ?? ""
            self.boardsFolderPath = savedFolder.isEmpty ? BoardLibraryStore.defaultRootURL().path : savedFolder
        }

        if let progressData = defaults.data(forKey: "ad.studyProgress"),
           var saved = try? JSONDecoder().decode(StudyProgressSnapshot.self, from: progressData) {
            if !Calendar.current.isDateInToday(saved.updatedAt) {
                saved.todayXP = nil
                saved.todayTasksCount = nil
            }
            self.studyProgress = saved
        } else {
            self.studyProgress = nil
        }

        self.hasDeepSeekKey = loadKeychain ? (KeychainStore.loadDeepSeekKey() != nil) : false
    }

    public func refreshKeyStatus() {
        self.hasDeepSeekKey = (KeychainStore.loadDeepSeekKey() != nil)
    }

    public static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("AcademyDesk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
