import AppKit
import WebKit

/// Native right-hand AI assistant host (ChatGPT & Gemini) with persistent `WKWebsiteDataStore.default()` logins,
/// genuine macOS Safari User-Agent (so Google & OpenAI OAuth flows work natively), OAuth popup windows,
/// file upload panel (`NSOpenPanel`), and zero-reload provider switching!
@MainActor
final class AIAssistantViewController: NSViewController {
    /// Modern macOS Safari UA so Google Sign-In / Gemini / ChatGPT never trigger embedded-browser blocks.
    static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15"

    private let settings: AppSettings
    private(set) var currentProvider: AIAssistantProvider
    private var webViews: [AIAssistantProvider: WKWebView] = [:]
    private var oauthPopupWindows: [NSWindow] = []
    private var isDarkMode: Bool = true
    private var hasLoadedInitialProvider: Bool = false

    private let headerContainer = NSView()
    private let backButton = GlassPillButton()
    private let forwardButton = GlassPillButton()
    private let reloadButton = GlassPillButton()
    private let chatgptButton = GlassPillButton()
    private let geminiButton = GlassPillButton()
    private let providerPillContainer = NSView()
    private let closeButton = GlassPillButton()
    private let contentContainer = NSView()

    var activeWebView: WKWebView? {
        webViews[currentProvider]
    }

    var onCloseRequested: (() -> Void)?
    var onProviderChanged: ((AIAssistantProvider) -> Void)?
    var onInteracted: (() -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
        self.currentProvider = settings.aiAssistantProvider
        self.isDarkMode = settings.isDarkMode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        for win in oauthPopupWindows {
            win.close()
        }
        oauthPopupWindows.removeAll()
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 480))
        root.wantsLayer = true
        self.view = root

        buildHeader(in: root)
        buildContent(in: root)
        applyDarkMode(settings.isDarkMode)
        updateProviderButtonsUI()
        updateNavButtonsUI()
    }

    /// Lazily loads the active provider's `WKWebView` only when the AI island is actually shown (zero idle RAM!).
    func ensureActiveProviderLoaded() {
        _ = view
        hasLoadedInitialProvider = true
        let wv = webView(for: currentProvider)
        showWebView(wv, animated: false)
        updateNavButtonsUI()
    }

    func selectProvider(_ provider: AIAssistantProvider, animated: Bool = true) {
        _ = view
        let changed = (provider != currentProvider)
        currentProvider = provider
        settings.aiAssistantProvider = provider
        hasLoadedInitialProvider = true

        let target = webView(for: provider)
        showWebView(target, animated: animated && changed)
        updateProviderButtonsUI()
        updateNavButtonsUI()
        if changed {
            onProviderChanged?(provider)
        }
    }

    func goBack() {
        activeWebView?.goBack()
        updateNavButtonsUI()
    }

    func goForward() {
        activeWebView?.goForward()
        updateNavButtonsUI()
    }

    func reload() {
        guard let wv = activeWebView else {
            ensureActiveProviderLoaded()
            return
        }
        if wv.url == nil {
            wv.load(URLRequest(url: currentProvider.homeURL))
        } else {
            wv.reload()
        }
    }

    func focusActiveWebView() {
        ensureActiveProviderLoaded()
        if let wv = activeWebView {
            view.window?.makeFirstResponder(wv)
        }
    }

    func applyDarkMode(_ dark: Bool) {
        isDarkMode = dark
        let bg = dark
            ? NSColor(srgbRed: 0.102, green: 0.102, blue: 0.108, alpha: 1.0)
            : NSColor(srgbRed: 0.96, green: 0.96, blue: 0.968, alpha: 1.0)
        headerContainer.layer?.backgroundColor = bg.cgColor
        contentContainer.layer?.backgroundColor = bg.cgColor

        let pillTrack = dark
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.06)
        providerPillContainer.layer?.backgroundColor = pillTrack.cgColor

        let fg = dark
            ? NSColor(srgbRed: 0.92, green: 0.92, blue: 0.95, alpha: 1)
            : NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 1)
        backButton.contentTintColor = fg
        forwardButton.contentTintColor = fg
        reloadButton.contentTintColor = fg
        closeButton.contentTintColor = .secondaryLabelColor

        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        for (_, wv) in webViews {
            wv.appearance = appearance
        }
        updateProviderButtonsUI()
    }

    // MARK: - Header & Content Hierarchy

    private func buildHeader(in root: NSView) {
        headerContainer.wantsLayer = true
        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerContainer)

        let navCfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        backButton.isBordered = false
        backButton.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Назад")?.withSymbolConfiguration(navCfg)
        backButton.toolTip = "Назад"
        backButton.target = self
        backButton.action = #selector(goBackAction)
        backButton.translatesAutoresizingMaskIntoConstraints = false

        forwardButton.isBordered = false
        forwardButton.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Вперёд")?.withSymbolConfiguration(navCfg)
        forwardButton.toolTip = "Вперёд"
        forwardButton.target = self
        forwardButton.action = #selector(goForwardAction)
        forwardButton.translatesAutoresizingMaskIntoConstraints = false

        reloadButton.isBordered = false
        reloadButton.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Обновить")?.withSymbolConfiguration(navCfg)
        reloadButton.toolTip = "Обновить чат"
        reloadButton.target = self
        reloadButton.action = #selector(reloadAction)
        reloadButton.translatesAutoresizingMaskIntoConstraints = false

        providerPillContainer.wantsLayer = true
        providerPillContainer.layer?.cornerRadius = 11
        providerPillContainer.layer?.cornerCurve = .continuous
        providerPillContainer.translatesAutoresizingMaskIntoConstraints = false

        configureProviderButton(chatgptButton, title: "ChatGPT", action: #selector(selectChatGPTAction))
        configureProviderButton(geminiButton, title: "Gemini", action: #selector(selectGeminiAction))

        let pillStack = NSStackView(views: [chatgptButton, geminiButton])
        pillStack.orientation = .horizontal
        pillStack.alignment = .centerY
        pillStack.spacing = 2
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        providerPillContainer.addSubview(pillStack)
        NSLayoutConstraint.activate([
            pillStack.topAnchor.constraint(equalTo: providerPillContainer.topAnchor, constant: 2),
            pillStack.bottomAnchor.constraint(equalTo: providerPillContainer.bottomAnchor, constant: -2),
            pillStack.leadingAnchor.constraint(equalTo: providerPillContainer.leadingAnchor, constant: 2),
            pillStack.trailingAnchor.constraint(equalTo: providerPillContainer.trailingAnchor, constant: -2)
        ])

        let closeCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Скрыть AI")?.withSymbolConfiguration(closeCfg)
        closeButton.toolTip = "Скрыть AI-панель (⌃⌘A)"
        closeButton.target = self
        closeButton.action = #selector(closeAction)
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        for v in [backButton, forwardButton, reloadButton, providerPillContainer, closeButton] {
            headerContainer.addSubview(v)
        }

        // Top inset leaves clean breathing room for the vertical split resize grip above the provider pill
        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: root.topAnchor),
            headerContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerContainer.heightAnchor.constraint(equalToConstant: 42),

            backButton.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 8),
            backButton.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor, constant: 4),
            backButton.widthAnchor.constraint(equalToConstant: 22),
            backButton.heightAnchor.constraint(equalToConstant: 22),

            forwardButton.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 1),
            forwardButton.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor, constant: 4),
            forwardButton.widthAnchor.constraint(equalToConstant: 22),
            forwardButton.heightAnchor.constraint(equalToConstant: 22),

            reloadButton.leadingAnchor.constraint(equalTo: forwardButton.trailingAnchor, constant: 2),
            reloadButton.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor, constant: 4),
            reloadButton.widthAnchor.constraint(equalToConstant: 22),
            reloadButton.heightAnchor.constraint(equalToConstant: 22),

            providerPillContainer.centerXAnchor.constraint(equalTo: headerContainer.centerXAnchor),
            providerPillContainer.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor, constant: 4),
            providerPillContainer.leadingAnchor.constraint(greaterThanOrEqualTo: reloadButton.trailingAnchor, constant: 6),
            providerPillContainer.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -6),

            closeButton.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor, constant: 4),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    private func configureProviderButton(_ btn: GlassPillButton, title: String, action: Selector) {
        btn.horizontalPadding = 9
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 9
        btn.layer?.cornerCurve = .continuous
        btn.title = title
        btn.font = .systemFont(ofSize: 11.5, weight: .semibold)
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.heightAnchor.constraint(equalToConstant: 20).isActive = true
    }

    private func buildContent(in root: NSView) {
        contentContainer.wantsLayer = true
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(contentContainer)

        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    // MARK: - Live Persistent WebViews (Zero Reload Across Provider Switches)

    private func webView(for provider: AIAssistantProvider) -> WKWebView {
        if let existing = webViews[provider] {
            return existing
        }
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        cfg.preferences.isElementFullscreenEnabled = true
        WebSmoothScroll.install(into: cfg.userContentController)

        let wv = WKWebView(frame: contentContainer.bounds, configuration: cfg)
        wv.customUserAgent = Self.safariUserAgent
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.appearance = NSAppearance(named: isDarkMode ? .darkAqua : .aqua)
        wv.setValue(false, forKey: "drawsBackground")
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.isHidden = true
        wv.alphaValue = 0

        contentContainer.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            wv.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            wv.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
        ])

        webViews[provider] = wv
        if !settings.isTestInstance {
            wv.load(URLRequest(url: provider.homeURL))
        }
        return wv
    }

    private func showWebView(_ target: WKWebView, animated: Bool) {
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (_, wv) in webViews {
            if wv === target {
                wv.isHidden = false
                if shouldAnimate {
                    wv.alphaValue = 0
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.16
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        wv.animator().alphaValue = 1
                    }
                } else {
                    wv.alphaValue = 1
                }
            } else {
                wv.alphaValue = 0
                wv.isHidden = true
            }
        }
    }

    private func updateProviderButtonsUI() {
        let activeBg = isDarkMode
            ? NSColor.white.withAlphaComponent(0.18).cgColor
            : NSColor.white.withAlphaComponent(0.95).cgColor
        let activeFg = isDarkMode
            ? NSColor.white
            : NSColor(srgbRed: 0.10, green: 0.10, blue: 0.12, alpha: 1)
        let inactiveFg = isDarkMode
            ? NSColor.white.withAlphaComponent(0.60)
            : NSColor.black.withAlphaComponent(0.54)

        func style(_ btn: NSButton, title: String, selected: Bool) {
            btn.layer?.backgroundColor = selected ? activeBg : NSColor.clear.cgColor
            btn.attributedTitle = NSAttributedString(
                string: title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: selected ? .semibold : .medium),
                    .foregroundColor: selected ? activeFg : inactiveFg
                ]
            )
        }
        style(chatgptButton, title: "ChatGPT", selected: currentProvider == .chatgpt)
        style(geminiButton, title: "Gemini", selected: currentProvider == .gemini)
    }

    private func updateNavButtonsUI() {
        let canBack = activeWebView?.canGoBack ?? false
        let canFwd = activeWebView?.canGoForward ?? false
        backButton.isEnabled = canBack
        forwardButton.isEnabled = canFwd
        backButton.alphaValue = canBack ? 1.0 : 0.35
        forwardButton.alphaValue = canFwd ? 1.0 : 0.35
    }

    // MARK: - Actions

    @objc private func goBackAction() {
        onInteracted?()
        goBack()
    }

    @objc private func goForwardAction() {
        onInteracted?()
        goForward()
    }

    @objc private func reloadAction() {
        onInteracted?()
        reload()
    }

    @objc private func selectChatGPTAction() {
        onInteracted?()
        selectProvider(.chatgpt, animated: true)
    }

    @objc private func selectGeminiAction() {
        onInteracted?()
        selectProvider(.gemini, animated: true)
    }

    @objc private func closeAction() {
        onCloseRequested?()
    }
}

// MARK: - WKNavigationDelegate & WKUIDelegate (OAuth Popups + File Upload Support!)

extension AIAssistantViewController: WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if webView === activeWebView { updateNavButtonsUI() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === activeWebView { updateNavButtonsUI() }
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Support native OAuth sign-in popups (Google, Apple, Microsoft, OpenAI) keeping the exact shared configuration!
        WebSmoothScroll.install(into: configuration.userContentController)
        let popupWV = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 680), configuration: configuration)
        popupWV.customUserAgent = Self.safariUserAgent
        popupWV.navigationDelegate = self
        popupWV.uiDelegate = self

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 680),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Вход в аккаунт — \(currentProvider.title)"
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = popupWV
        if let parentFrame = view.window?.frame {
            let x = parentFrame.midX - 260
            let y = parentFrame.midY - 340
            win.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            win.center()
        }
        oauthPopupWindows.append(win)
        win.makeKeyAndOrderFront(nil)
        return popupWV
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let idx = oauthPopupWindows.firstIndex(where: { $0.contentView === webView }) {
            let win = oauthPopupWindows.remove(at: idx)
            win.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        oauthPopupWindows.removeAll(where: { $0 === closing })
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        if let win = view.window {
            panel.beginSheetModal(for: win) { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
        } else {
            completionHandler(panel.runModal() == .OK ? panel.urls : nil)
        }
    }
}
