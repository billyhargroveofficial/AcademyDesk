import AcademyDeskCore
import AppKit
import WebKit

/// Weak per-WKUserContentController router dispatching `ma` script messages by `message.webView`
/// so closing tabs NEVER leaks `AcademyWebViewController` and popups sharing a UCC never hijack parent tabs!
@MainActor
private final class WeakMAScriptRouter: NSObject, WKScriptMessageHandlerWithReply {
    private static var routers = NSMapTable<WKUserContentController, WeakMAScriptRouter>.weakToStrongObjects()
    private let handlers = NSMapTable<WKWebView, AcademyWebViewController>.weakToWeakObjects()

    static func router(for ucc: WKUserContentController, contentWorld: WKContentWorld) -> WeakMAScriptRouter {
        if let existing = routers.object(forKey: ucc) {
            return existing
        }
        let created = WeakMAScriptRouter()
        ucc.removeScriptMessageHandler(forName: "ma", contentWorld: contentWorld)
        ucc.addScriptMessageHandler(created, contentWorld: contentWorld, name: "ma")
        routers.setObject(created, forKey: ucc)
        return created
    }

    func register(_ controller: AcademyWebViewController, for webView: WKWebView) {
        handlers.setObject(controller, forKey: webView)
    }

    func unregister(webView: WKWebView) {
        handlers.removeObject(forKey: webView)
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        guard let wv = message.webView, let target = handlers.object(forKey: wv) else {
            return (["ok": false, "error": "Detached tab"], nil)
        }
        return await target.handleScriptMessage(message)
    }
}

@MainActor
final class AcademyWebViewController: NSViewController {
    let tabID = UUID()

    private let settings: AppSettings
    private let cache: TranslationCache
    private let deepSeekClient = DeepSeekClient()
    private let contentWorld = WKContentWorld.world(name: "MathAcademyTools")
    private let initialURL: URL?
    private let providedConfig: WKWebViewConfiguration?

    private(set) var webView: WKWebView!
    private var coverView: NSView!
    private var snipOverlay: SnipOverlayView?
    private weak var responderBeforeSnip: NSResponder?

    private(set) var tabDisplayTitle: String = "MathAcademy"
    private(set) var tabTranslationInFlight: Int = 0
    private(set) var tabTranslationError: String = ""
    private var hasLessonTitleFromPage: Bool = false

    var isSnipActive: Bool { snipOverlay != nil }

    var onOpenSettingsRequested: (() -> Void)?
    var onTitleOrNavChanged: (() -> Void)?
    var onStudyProgressUpdated: ((StudyProgressSnapshot) -> Void)?
    var onRequestNewTab: ((URL?, WKWebViewConfiguration?) -> AcademyWebViewController?)?
    var onRequestCloseTab: ((AcademyWebViewController) -> Void)?

    private let homeURL = URL(string: "https://mathacademy.com/learn")!

    init(
        settings: AppSettings,
        cache: TranslationCache,
        initialURL: URL? = nil,
        sharedConfiguration: WKWebViewConfiguration? = nil
    ) {
        self.settings = settings
        self.cache = cache
        self.initialURL = initialURL
        self.providedConfig = sharedConfiguration
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 540, height: 600))
        root.wantsLayer = true
        self.view = root

        buildWebView(in: root)
        buildCoverView(in: root)
        applyDarkChrome()

        // For WebKit popup configs (target="_blank"), WebKit performs the initial load itself!
        if providedConfig == nil, let url = initialURL {
            webView.load(URLRequest(url: url))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.revealWebView()
        }
    }

    func detachAndStop() {
        cancelSnip()
        guard let wv = webView else { return }
        wv.stopLoading()
        WeakMAScriptRouter.router(for: wv.configuration.userContentController, contentWorld: contentWorld)
            .unregister(webView: wv)
    }

    private func buildWebView(in root: NSView) {
        let config = providedConfig ?? WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.isElementFullscreenEnabled = true

        let ucc = config.userContentController
        let router = WeakMAScriptRouter.router(for: ucc, contentWorld: contentWorld)
        if ucc.userScripts.isEmpty {
            installUserScripts(into: ucc)
        }
        WebSmoothScroll.install(into: ucc)

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.pageZoom = settings.webPageZoom
        wv.setValue(false, forKey: "drawsBackground")

        router.register(self, for: wv)

        root.addSubview(wv)
        self.webView = wv

        NSLayoutConstraint.activate([
            wv.topAnchor.constraint(equalTo: root.topAnchor),
            wv.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            wv.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    private func buildCoverView(in root: NSView) {
        let cover = NSView()
        cover.translatesAutoresizingMaskIntoConstraints = false
        cover.wantsLayer = true
        root.addSubview(cover)
        self.coverView = cover

        NSLayoutConstraint.activate([
            cover.topAnchor.constraint(equalTo: root.topAnchor),
            cover.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            cover.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    private func installUserScripts(into ucc: WKUserContentController) {
        let darkCSS = AcademyResources.readText("dark.css")
        let darkJS = AcademyResources.readText("dark.js")
        let bridgeJS = AcademyResources.readText("bridge.js")
        let colorsJS = AcademyResources.readText("colors.js")
        let contentJS = AcademyResources.readText("content.js")

        let escapedCSS = darkCSS
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "${", with: "\\${")

        let startScript = """
        (function() {
          const host = (location.hostname || '').toLowerCase();
          if (!(host === 'mathacademy.com' || host.endsWith('.mathacademy.com'))) return;
          window.__adInitialDark = \(settings.isDarkMode ? "true" : "false");
          if (!document.getElementById('ad-dark-css')) {
            const st = document.createElement('style');
            st.id = 'ad-dark-css';
            st.textContent = `\(escapedCSS)`;
            (document.head || document.documentElement).appendChild(st);
          }
        })();
        \(darkJS)
        """

        let endScript = """
        (function() {
          const host = (location.hostname || '').toLowerCase();
          if (!(host === 'mathacademy.com' || host.endsWith('.mathacademy.com'))) return;
          \(bridgeJS)
          \(colorsJS)
          \(contentJS)
        })();
        """

        ucc.addUserScript(WKUserScript(
            source: startScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: contentWorld
        ))

        ucc.addUserScript(WKUserScript(
            source: endScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: contentWorld
        ))
    }

    func revealWebView() {
        guard coverView != nil, coverView.alphaValue > 0 else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            coverView.alphaValue = 0
            coverView.isHidden = true
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            coverView.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                self?.coverView?.isHidden = true
            }
        }
    }

    private static func isMathAcademyURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased() else { return false }
        return host == "mathacademy.com" || host.hasSuffix(".mathacademy.com")
    }

    static func isExternalWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(), !host.isEmpty else { return false }
        return !isMathAcademyURL(url)
    }

    // MARK: - Controls

    func applyDarkMode(_ dark: Bool) {
        applyDarkChrome()
        let js = "window.__matDark && window.__matDark.set(\(dark ? "true" : "false"));"
        webView?.evaluateJavaScript(js, in: nil, in: contentWorld) { _ in }
    }

    private func applyDarkChrome() {
        let bg = settings.isDarkMode
            ? NSColor(srgbRed: 26.0 / 255.0, green: 26.0 / 255.0, blue: 26.0 / 255.0, alpha: 1.0)
            : NSColor.white
        webView?.underPageBackgroundColor = bg
        coverView?.layer?.backgroundColor = bg.cgColor
    }

    func applyTranslationEnabled(_ enabled: Bool) {
        sendToPage(["type": "setTranslate", "on": enabled])
    }

    func retryTranslation() {
        sendToPage(["type": "retryTranslate"])
    }

    func clearMemoryCacheAndRetranslate() {
        sendToPage(["type": "clearMemoryCache"])
    }

    func setZoom(_ zoom: Double) {
        webView?.pageZoom = zoom
    }

    func focusWebView() {
        view.window?.makeFirstResponder(webView)
    }

    func goBack() { if webView.canGoBack { webView.goBack() } }
    func goForward() { if webView.canGoForward { webView.goForward() } }
    func reloadPage() { webView.reload() }
    func goHome() { webView.load(URLRequest(url: homeURL)) }

    // MARK: - Retina Snip-to-Board (Preserves Logical Size & Restores Focus)

    func beginSnip(completion: @escaping @MainActor (CGImage, CGSize) -> Void) {
        cancelSnip()
        responderBeforeSnip = view.window?.firstResponder

        let overlay = SnipOverlayView(frame: webView.frame)
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.onCancel = { [weak self] in
            self?.cancelSnip()
            self?.restoreFocusAfterSnip()
        }
        overlay.onComplete = { [weak self] rectInOverlay in
            guard let self else { return }
            // Convert in WebView coordinates BEFORE removing the overlay!
            let rectInWebView = self.webView.convert(rectInOverlay, from: overlay)
            self.cancelSnip()
            let clamped = rectInWebView.intersection(self.webView.bounds)
            guard clamped.width >= 16, clamped.height >= 16 else {
                self.restoreFocusAfterSnip()
                return
            }
            let config = WKSnapshotConfiguration()
            config.rect = clamped
            config.afterScreenUpdates = true
            let logicalSize = clamped.size
            self.webView.takeSnapshot(with: config) { image, _ in
                Task { @MainActor in
                    self.restoreFocusAfterSnip()
                    guard let image,
                          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                        return
                    }
                    completion(cgImage, logicalSize)
                }
            }
        }

        view.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: webView.topAnchor),
            overlay.leadingAnchor.constraint(equalTo: webView.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: webView.trailingAnchor),
            overlay.bottomAnchor.constraint(equalTo: webView.bottomAnchor)
        ])
        self.snipOverlay = overlay
    }

    func cancelSnip() {
        snipOverlay?.removeFromSuperview()
        snipOverlay = nil
    }

    private func restoreFocusAfterSnip() {
        if let prev = responderBeforeSnip {
            view.window?.makeFirstResponder(prev)
        }
        responderBeforeSnip = nil
    }

    private func sendToPage(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let json = String(data: data, encoding: .utf8) else { return }
        let js = "window.__adReceive && window.__adReceive(\(json));"
        webView?.evaluateJavaScript(js, in: nil, in: contentWorld) { _ in }
    }

    // MARK: - Script Message Handling

    fileprivate func handleScriptMessage(_ message: WKScriptMessage) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame else {
            return (["ok": false, "error": "Ignored subframe"], nil)
        }
        let origin = message.frameInfo.securityOrigin
        let host = origin.host.lowercased()
        let proto = origin.protocol.lowercased()
        guard proto == "https", (host == "mathacademy.com" || host.hasSuffix(".mathacademy.com")) else {
            return (["ok": false, "error": "Disallowed origin"], nil)
        }
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else {
            return (["ok": false, "error": "Invalid message"], nil)
        }

        switch type {
        case "themeReady":
            revealWebView()
            return (["ok": true], nil)

        case "openOptions":
            onOpenSettingsRequested?()
            return (["ok": true], nil)

        case "settings":
            return ([
                "autoTranslate": settings.isTranslationEnabled,
                "targetLang": settings.targetLang,
                "hasKey": settings.hasDeepSeekKey
            ], nil)

        case "status":
            tabTranslationInFlight = body["inFlight"] as? Int ?? 0
            tabTranslationError = body["lastError"] as? String ?? ""
            if let title = body["lessonTitle"] as? String, !title.isEmpty {
                hasLessonTitleFromPage = true
                if title != tabDisplayTitle {
                    tabDisplayTitle = title
                }
            }
            onTitleOrNavChanged?()
            return (["ok": true], nil)

        case "studyProgress":
            if let payload = body["data"] as? [String: Any],
               let parsed = StudyProgressSnapshot.fromPayload(payload) {
                let merged = settings.studyProgress?.merging(with: parsed) ?? parsed
                settings.studyProgress = merged
                onStudyProgressUpdated?(merged)
            }
            return (["ok": true], nil)

        case "invalidate":
            if let sources = body["sources"] as? [String], sources.count <= 60 {
                let model = settings.deepSeekModel
                let lang = settings.targetLang
                let keys = sources.map { TranslationCache.makeKey(model: model, lang: lang, source: $0) }
                cache.remove(keys: keys)
                settings.cachedTranslationsCount = cache.count()
            }
            return (["ok": true], nil)

        case "translate":
            guard settings.isTranslationEnabled else {
                return (["ok": false, "error": "Перевод выключен"], nil)
            }
            guard let sources = body["sources"] as? [String], !sources.isEmpty, sources.count <= 30 else {
                return (["ok": false, "error": "Invalid sources"], nil)
            }
            let totalUTF8 = sources.reduce(0) { $0 + $1.utf8.count }
            guard totalUTF8 <= 60_000 else {
                return (["ok": false, "error": "Payload too large"], nil)
            }
            return await handleTranslate(sources: sources)

        default:
            return (["ok": false, "error": "Unknown message type"], nil)
        }
    }

    private func handleTranslate(sources: [String]) async -> (Any?, String?) {
        let model = settings.deepSeekModel
        let lang = settings.targetLang
        let keys = sources.map { TranslationCache.makeKey(model: model, lang: lang, source: $0) }
        let cached = cache.get(keys: keys)

        var output: [Any] = Array(repeating: NSNull(), count: sources.count)
        var missingPayload: [String: String] = [:]
        var missingIndices: [Int] = []

        for (i, key) in keys.enumerated() {
            if let hit = cached[key] {
                output[i] = hit
            } else {
                missingPayload[String(i)] = sources[i]
                missingIndices.append(i)
            }
        }

        if !missingIndices.isEmpty {
            guard let apiKey = KeychainStore.loadDeepSeekKey(), !apiKey.isEmpty else {
                settings.hasDeepSeekKey = false
                return (["ok": false, "error": "Нет ключа DeepSeek — нажмите на иконку ключа в панели"], nil)
            }
            do {
                let translated = try await deepSeekClient.translateBatch(
                    payload: missingPayload,
                    apiKey: apiKey,
                    model: model,
                    lang: lang
                )
                var toStore: [String: String] = [:]
                for idx in missingIndices {
                    if let t = translated[String(idx)] {
                        output[idx] = t
                        toStore[keys[idx]] = t
                    }
                }
                cache.set(toStore)
                settings.cachedTranslationsCount = cache.count()
            } catch {
                return (["ok": false, "error": error.localizedDescription], nil)
            }
        }

        return (["ok": true, "t": output], nil)
    }
}

// MARK: - WKNavigationDelegate & WKUIDelegate (Opens Links in New Tabs!)

extension AcademyWebViewController: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url {
            let isCmd = navigationAction.modifierFlags.contains(.command)
            let isMiddle = navigationAction.buttonNumber == 2
            let isNewTarget = (navigationAction.targetFrame == nil)
            if isCmd || isMiddle || isNewTarget {
                if Self.isMathAcademyURL(url) {
                    _ = onRequestNewTab?(url, nil)
                } else if Self.isExternalWebURL(url) {
                    NSWorkspace.shared.open(url)
                } else {
                    decisionHandler(.allow)
                    return
                }
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        hasLessonTitleFromPage = false
        applyDarkMode(settings.isDarkMode)
        onTitleOrNavChanged?()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        applyDarkMode(settings.isDarkMode)
        revealWebView()
        if !hasLessonTitleFromPage, let title = webView.title, !title.isEmpty {
            let cleaned = title.replacingOccurrences(of: " - Math Academy", with: "").trimmingCharacters(in: .whitespaces)
            if !cleaned.isEmpty { tabDisplayTitle = cleaned }
        }
        onTitleOrNavChanged?()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        revealWebView()
        onTitleOrNavChanged?()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        revealWebView()
        onTitleOrNavChanged?()
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Only hand genuine external http(s) URLs to macOS; window.open('', '_blank') / about:blank / MathAcademy URLs
        // MUST open in a new in-app tab (passing about:blank to NSWorkspace.shared.open triggers Finder error -50!).
        if let url = navigationAction.request.url, Self.isExternalWebURL(url) {
            NSWorkspace.shared.open(url)
            return nil
        }
        // Pass initialURL: nil so WebKit itself performs the popup navigation once without double-loading!
        let newTab = onRequestNewTab?(nil, configuration)
        return newTab?.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        onRequestCloseTab?(self)
    }
}
