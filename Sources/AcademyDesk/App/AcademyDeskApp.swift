import AcademyDeskCore
import AppKit

@main
@MainActor
final class AcademyDeskApp: NSObject, NSApplicationDelegate {
    private var windowController: WorkspaceWindowController?
    private var cache: TranslationCache!
    private var pendingOpenURLs: [URL] = []

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AcademyDeskApp()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let dbURL = AppSettings.appSupportDirectory.appendingPathComponent("translations.sqlite")
        do {
            cache = try TranslationCache(databaseURL: dbURL)
        } catch {
            fatalError("Failed to initialize TranslationCache: \(error)")
        }

        let settings = AppSettings.shared
        settings.cachedTranslationsCount = cache.count()

        let wc = WorkspaceWindowController(settings: settings, cache: cache)
        self.windowController = wc
        buildMainMenu(target: wc)
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs.removeAll()
            for url in urls {
                wc.openExternalBoardURL(url)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let wc = windowController else { return .terminateNow }
        return wc.confirmAndFlushBeforeExit() ? .terminateNow : .terminateCancel
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let boardURLs = urls.filter { $0.pathExtension.lowercased() == "board" }
        guard !boardURLs.isEmpty else { return }
        if let wc = windowController {
            for url in boardURLs {
                wc.openExternalBoardURL(url)
            }
        } else {
            pendingOpenURLs.append(contentsOf: boardURLs)
        }
    }

    private func buildMainMenu(target wc: WorkspaceWindowController) {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "AcademyDesk")
        let settingsItem = NSMenuItem(title: "Настройки DeepSeek…", action: #selector(WorkspaceWindowController.openSettingsSheet), keyEquivalent: ",")
        settingsItem.target = wc
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Скрыть AcademyDesk", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Завершить AcademyDesk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File & Tabs menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "Файл")

        let newTabItem = NSMenuItem(title: "Новая вкладка MathAcademy", action: #selector(WorkspaceWindowController.newTabAction), keyEquivalent: "t")
        newTabItem.target = wc
        fileMenu.addItem(newTabItem)

        let closeTabItem = NSMenuItem(title: "Закрыть вкладку", action: #selector(WorkspaceWindowController.closeTabAction), keyEquivalent: "w")
        closeTabItem.target = wc
        fileMenu.addItem(closeTabItem)

        let reloadTabItem = NSMenuItem(title: "Обновить страницу", action: #selector(WorkspaceWindowController.reloadActiveTabAction), keyEquivalent: "r")
        reloadTabItem.target = wc
        fileMenu.addItem(reloadTabItem)

        fileMenu.addItem(.separator())

        let newBoardItem = NSMenuItem(title: "Новый файл урока", action: #selector(WorkspaceWindowController.newBoardAction), keyEquivalent: "n")
        newBoardItem.target = wc
        fileMenu.addItem(newBoardItem)

        let openLibraryItem = NSMenuItem(title: "Библиотека уроков…", action: #selector(WorkspaceWindowController.openBoardLibraryAction), keyEquivalent: "o")
        openLibraryItem.target = wc
        fileMenu.addItem(openLibraryItem)

        let formulasItem = NSMenuItem(title: "Закреплённые «Формулы»", action: #selector(WorkspaceWindowController.toggleFormulasAction), keyEquivalent: "f")
        formulasItem.keyEquivalentModifierMask = [.command, .shift]
        formulasItem.target = wc
        fileMenu.addItem(formulasItem)

        let revealFolderItem = NSMenuItem(title: "Открыть папку досок в Finder", action: #selector(WorkspaceWindowController.openBoardsFolderInFinderAction), keyEquivalent: "")
        revealFolderItem.target = wc
        fileMenu.addItem(revealFolderItem)

        let snipItem = NSMenuItem(title: "Фрагмент урока → Доска", action: #selector(WorkspaceWindowController.snipToBoardAction), keyEquivalent: "x")
        snipItem.keyEquivalentModifierMask = [.control, .command]
        snipItem.target = wc
        fileMenu.addItem(snipItem)

        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit menu (responder chain: WebView, Calculator, InfiniteCanvasView)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Правка")
        editMenu.addItem(NSMenuItem(title: "Отменить", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Повторить", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Удалить", action: #selector(NSText.delete(_:)), keyEquivalent: ""))
        editMenu.addItem(NSMenuItem(title: "Выбрать всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // View menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "Вид")

        let darkItem = NSMenuItem(title: "Тёмная тема (всё окно)", action: #selector(WorkspaceWindowController.toggleDarkModeAction), keyEquivalent: "d")
        darkItem.keyEquivalentModifierMask = [.command, .shift]
        darkItem.target = wc
        viewMenu.addItem(darkItem)

        let transItem = NSMenuItem(title: "Перевод MathAcademy", action: #selector(WorkspaceWindowController.toggleTranslationAction), keyEquivalent: "t")
        transItem.keyEquivalentModifierMask = [.command, .shift]
        transItem.target = wc
        viewMenu.addItem(transItem)

        let calcItem = NSMenuItem(title: "Переключить калькулятор (3 режима)", action: #selector(WorkspaceWindowController.cycleCalculatorAction), keyEquivalent: "k")
        calcItem.keyEquivalentModifierMask = [.control, .command]
        calcItem.target = wc
        viewMenu.addItem(calcItem)

        let aiItem = NSMenuItem(title: "AI-помощник (ChatGPT / Gemini)", action: #selector(WorkspaceWindowController.toggleAIAssistantAction), keyEquivalent: "a")
        aiItem.keyEquivalentModifierMask = [.control, .command]
        aiItem.target = wc
        viewMenu.addItem(aiItem)

        let calcSideItem = NSMenuItem(title: "Перенести калькулятор влево / вправо", action: #selector(WorkspaceWindowController.toggleCalculatorDockSideAction), keyEquivalent: "k")
        calcSideItem.keyEquivalentModifierMask = [.control, .option, .command]
        calcSideItem.target = wc
        viewMenu.addItem(calcSideItem)

        let pinTabItem = NSMenuItem(title: "Закрепить вкладку справа / вернуть влево", action: #selector(WorkspaceWindowController.togglePinActiveTabRightAction), keyEquivalent: "p")
        pinTabItem.keyEquivalentModifierMask = [.control, .command]
        pinTabItem.target = wc
        viewMenu.addItem(pinTabItem)

        viewMenu.addItem(.separator())

        let zoomIn = NSMenuItem(title: "Увеличить масштаб MathAcademy", action: #selector(WorkspaceWindowController.zoomWebInAction), keyEquivalent: "+")
        zoomIn.target = wc
        viewMenu.addItem(zoomIn)

        let zoomOut = NSMenuItem(title: "Уменьшить масштаб MathAcademy", action: #selector(WorkspaceWindowController.zoomWebOutAction), keyEquivalent: "-")
        zoomOut.target = wc
        viewMenu.addItem(zoomOut)

        let zoomReset = NSMenuItem(title: "Сбросить масштаб MathAcademy (100%)", action: #selector(WorkspaceWindowController.zoomWebResetAction), keyEquivalent: "0")
        zoomReset.target = wc
        viewMenu.addItem(zoomReset)

        viewMenu.addItem(.separator())

        let focusLesson = NSMenuItem(title: "Фокус на урок", action: #selector(WorkspaceWindowController.focusLessonAction), keyEquivalent: "1")
        focusLesson.keyEquivalentModifierMask = [.control, .command]
        focusLesson.target = wc
        viewMenu.addItem(focusLesson)

        let focusCalc = NSMenuItem(title: "Фокус на калькулятор", action: #selector(WorkspaceWindowController.focusCalculatorAction), keyEquivalent: "2")
        focusCalc.keyEquivalentModifierMask = [.control, .command]
        focusCalc.target = wc
        viewMenu.addItem(focusCalc)

        let focusBoard = NSMenuItem(title: "Фокус на доску", action: #selector(WorkspaceWindowController.focusBoardAction), keyEquivalent: "3")
        focusBoard.keyEquivalentModifierMask = [.control, .command]
        focusBoard.target = wc
        viewMenu.addItem(focusBoard)

        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // Window menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Окно")
        windowMenu.addItem(NSMenuItem(title: "Свернуть", action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m"))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
