import AppKit

/// Compact host for a live `AcademyWebViewController` pinned to the right-hand floating Liquid Glass island!
/// Preserves the exact same `WKWebView` (zero reload!), with its own 34 pt navigation & unpin header (`‹ › · Title · sidebar.left · ×`).
@MainActor
final class PinnedReferenceTabViewController: NSViewController {
    private(set) var pinnedTab: AcademyWebViewController?
    private var tabConstraints: [NSLayoutConstraint] = []

    private let headerContainer = NSView()
    private let backButton = GlassPillButton()
    private let forwardButton = GlassPillButton()
    private let titleLabel = NSTextField(labelWithString: "Справка")
    private let unpinButton = GlassPillButton()
    private let closeButton = GlassPillButton()
    private let contentContainer = NSView()

    var onUnpinRequested: (() -> Void)?
    var onCloseRequested: (() -> Void)?
    var onHeaderInteracted: (() -> Void)?

    private var isDarkMode: Bool = true

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 600))
        root.wantsLayer = true
        self.view = root

        buildHeader(in: root)
        buildContent(in: root)
        applyDarkMode(true)
    }

    private func buildHeader(in root: NSView) {
        headerContainer.wantsLayer = true
        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerContainer)

        let navCfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        backButton.isBordered = false
        backButton.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Назад")?.withSymbolConfiguration(navCfg)
        backButton.toolTip = "Назад в справке"
        backButton.target = self
        backButton.action = #selector(goBackAction)
        backButton.translatesAutoresizingMaskIntoConstraints = false

        forwardButton.isBordered = false
        forwardButton.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Вперёд")?.withSymbolConfiguration(navCfg)
        forwardButton.toolTip = "Вперёд в справке"
        forwardButton.target = self
        forwardButton.action = #selector(goForwardAction)
        forwardButton.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let unpinCfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        unpinButton.isBordered = false
        unpinButton.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Вернуть вкладку влево")?.withSymbolConfiguration(unpinCfg)
        unpinButton.toolTip = "Вернуть вкладку влево (⌃⌘P)"
        unpinButton.target = self
        unpinButton.action = #selector(unpinAction)
        unpinButton.translatesAutoresizingMaskIntoConstraints = false

        let closeCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Закрыть вкладку")?.withSymbolConfiguration(closeCfg)
        closeButton.toolTip = "Закрыть вкладку"
        closeButton.target = self
        closeButton.action = #selector(closeAction)
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        for v in [backButton, forwardButton, titleLabel, unpinButton, closeButton] {
            headerContainer.addSubview(v)
        }

        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: root.topAnchor),
            headerContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerContainer.heightAnchor.constraint(equalToConstant: 34),

            backButton.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 8),
            backButton.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 24),
            backButton.heightAnchor.constraint(equalToConstant: 24),

            forwardButton.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 2),
            forwardButton.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            forwardButton.widthAnchor.constraint(equalToConstant: 24),
            forwardButton.heightAnchor.constraint(equalToConstant: 24),

            closeButton.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24),

            unpinButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -4),
            unpinButton.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            unpinButton.widthAnchor.constraint(equalToConstant: 26),
            unpinButton.heightAnchor.constraint(equalToConstant: 24),

            titleLabel.leadingAnchor.constraint(equalTo: forwardButton.trailingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: unpinButton.leadingAnchor, constant: -6),
            titleLabel.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor)
        ])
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

    /// Reparents a live `AcademyWebViewController` into this right-hand island with ZERO reload!
    func attachTab(_ tab: AcademyWebViewController) {
        _ = view // Ensure view hierarchy is loaded
        detachTab()
        pinnedTab = tab
        addChild(tab)
        tab.view.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(tab.view)
        tabConstraints = [
            tab.view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            tab.view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            tab.view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            tab.view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
        ]
        NSLayoutConstraint.activate(tabConstraints)
        tab.view.isHidden = false
        refreshHeader()
    }

    @discardableResult
    func detachTab() -> AcademyWebViewController? {
        guard let tab = pinnedTab else { return nil }
        NSLayoutConstraint.deactivate(tabConstraints)
        tabConstraints.removeAll()
        tab.view.removeFromSuperview()
        tab.removeFromParent()
        pinnedTab = nil
        return tab
    }

    func refreshHeader() {
        guard let tab = pinnedTab else { return }
        titleLabel.stringValue = tab.tabDisplayTitle
        let canBack = tab.webView?.canGoBack ?? false
        let canFwd = tab.webView?.canGoForward ?? false
        backButton.isEnabled = canBack
        forwardButton.isEnabled = canFwd
        backButton.alphaValue = canBack ? 1.0 : 0.35
        forwardButton.alphaValue = canFwd ? 1.0 : 0.35
    }

    func applyDarkMode(_ dark: Bool) {
        isDarkMode = dark
        let bg = dark
            ? NSColor(srgbRed: 0.102, green: 0.102, blue: 0.106, alpha: 1.0)
            : NSColor(srgbRed: 0.96, green: 0.96, blue: 0.965, alpha: 1.0)
        headerContainer.layer?.backgroundColor = bg.cgColor
        let fg = dark
            ? NSColor(srgbRed: 0.93, green: 0.93, blue: 0.95, alpha: 1)
            : NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 1)
        backButton.contentTintColor = fg
        forwardButton.contentTintColor = fg
        unpinButton.contentTintColor = .controlAccentColor
        closeButton.contentTintColor = .secondaryLabelColor
    }

    @objc private func goBackAction() {
        onHeaderInteracted?()
        pinnedTab?.goBack()
        refreshHeader()
    }

    @objc private func goForwardAction() {
        onHeaderInteracted?()
        pinnedTab?.goForward()
        refreshHeader()
    }

    @objc private func unpinAction() {
        onUnpinRequested?()
    }

    @objc private func closeAction() {
        onCloseRequested?()
    }
}
