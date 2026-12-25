import AppKit
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    private var window: NSWindow!
    private var webView: WKWebView!
    private let unreachableCard = UnreachableCard()
    private weak var alwaysOnTopButton: NSButton?
    private weak var opacitySlider: NSSlider?
    private var settingsWindowController: SettingsWindowController?
    private var shortcutMenuItems: [ShortcutAction: [NSMenuItem]] = [:]
    private let hotKey = GlobalHotKey()

    /// Where the main page stands. The card and the next try follow this alone.
    private enum PageState { case loading, unreachable(reason: String), shown }
    private static let loadTimeout: TimeInterval = 5 // timeout + delay + the load itself must fit in 10 seconds.
    private static let retryDelay: TimeInterval = 1
    private var pageURL = HomepageStore.homepage()
    private var pageTimer: Timer? // Deadline of the load in progress, or the wait before the next try.
    private var isRetry = false // The load in progress is ours, not one the user asked for.
    private var isStopped = false // The deadline ended the last load. A commit already on its way must not count.
    private var pageState = PageState.loading {
        didSet {
            pageTimer?.invalidate()
            guard case .unreachable(let reason) = pageState else {
                isRetry = false
                unreachableCard.isHidden = true
                return
            }
            unreachableCard.reason = reason
            unreachableCard.isHidden = false
            startPageTimer(Self.retryDelay) { $0.load($0.pageURL, isRetry: true) }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        makeWindow()
        applyMenuShortcuts()
        load(HomepageStore.homepage())
        window.makeKeyAndOrderFront(nil)
        hotKey.onPress = { [weak self] in self?.toggleFloat() }
        _ = hotKey.register(ShortcutStore.globalShortcut()) // Settings shows a notice when this fails.
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { window.makeKeyAndOrderFront(nil) }
        return true
    }

    private func makeWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "RMV Float"
        window.titleVisibility = .hidden
        window.contentMinSize = NSSize(width: 280, height: 0) // Keep space between the traffic lights and the trailing controls.
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("RMV Float Main Window")
        if !window.setFrameUsingName("RMV Float Main Window") { window.center() }
        window.level = FloatSettings.alwaysOnTop() ? .floating : .normal
        window.alphaValue = FloatSettings.opacity()
        window.delegate = self

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsMagnification = true
        webView.pageZoom = Zoom.restoredPageZoom()
        webView.magnification = Zoom.restoredMagnification()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.wantsLayer = true
        let dark = NSColor(srgbRed: 9 / 255, green: 10 / 255, blue: 14 / 255, alpha: 1) // --bg in ui/look-new.css
        container.layer!.backgroundColor = dark.cgColor
        setWebViewDrawsBackground(false)
        // A page can finish loading before its first paint. This color, white by default, shows in between. No public switch either.
        let setOwnColor = Selector(("_setBackgroundColor:"))
        if webView.responds(to: setOwnColor) { webView.perform(setOwnColor, with: dark) }
        container.addSubview(webView)
        container.addSubview(unreachableCard)
        unreachableCard.isHidden = true
        unreachableCard.translatesAutoresizingMaskIntoConstraints = false
        unreachableCard.button.target = self
        unreachableCard.button.action = #selector(reload(_:))
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            unreachableCard.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            unreachableCard.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        window.contentView = container
        installTitlebarControls()
    }

    private func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settings = appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: ",")
        settings.target = self
        settings.keyEquivalentModifierMask = .command
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide RMV Float", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit RMV Float", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let navigateItem = NSMenuItem()
        navigateItem.title = "Navigate"
        let navigateMenu = NSMenu(title: "Navigate")
        addShortcutMenuItem(to: navigateMenu, action: .reload, selector: #selector(reload(_:)))
        addShortcutMenuItem(to: navigateMenu, action: .home, selector: #selector(goHome(_:)))
        navigateItem.submenu = navigateMenu
        mainMenu.addItem(navigateItem)

        let viewItem = NSMenuItem()
        viewItem.title = "View"
        let viewMenu = NSMenu(title: "View")
        addShortcutMenuItem(to: viewMenu, action: .zoomIn, selector: #selector(zoomIn(_:)))
        addShortcutMenuItem(to: viewMenu, action: .zoomOut, selector: #selector(zoomOut(_:)))
        addShortcutMenuItem(to: viewMenu, action: .resetZoom, selector: #selector(resetZoom(_:)))
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)
        let windowItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        addShortcutMenuItem(to: windowMenu, action: .alwaysOnTop, selector: #selector(toggleAlwaysOnTop(_:)))
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        return mainMenu
    }

    private func installTitlebarControls() {
        let reloadButton = titlebarButton("Reload", symbol: "arrow.clockwise", action: #selector(reload(_:)))
        let homeButton = titlebarButton("Home", symbol: "house", action: #selector(goHome(_:)))
        let pinButton = titlebarButton("Always on Top", symbol: "pin", action: #selector(toggleAlwaysOnTop(_:)))
        pinButton.setButtonType(.toggle)
        alwaysOnTopButton = pinButton
        updateAlwaysOnTopButton()

        let slider = NSSlider(
            value: Double(window.alphaValue), minValue: 0.2, maxValue: 1,
            target: self, action: #selector(setOpacity(_:))
        )
        slider.controlSize = .small
        slider.setAccessibilityLabel("Window opacity")
        slider.toolTip = "Window opacity"
        opacitySlider = slider

        let settingsButton = titlebarButton("Settings", symbol: "gearshape", action: #selector(showSettings(_:)))
        let controls = NSStackView(views: [reloadButton, homeButton, pinButton, slider, settingsButton])
        controls.spacing = 4
        controls.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 10)
        slider.widthAnchor.constraint(equalToConstant: 64).isActive = true

        // A trailing accessory uses the standard title bar without adding a toolbar row.
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        controls.setFrameSize(controls.fittingSize)
        accessory.view = controls
        window.addTitlebarAccessoryViewController(accessory)
    }

    private func titlebarButton(_ label: String, symbol: String, action: Selector) -> NSButton {
        let button = NSButton(
            image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(),
            target: self, action: action
        )
        button.bezelStyle = .accessoryBarAction
        button.controlSize = .small
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        return button
    }

    @objc private func reload(_ sender: Any?) {
        if case .shown = pageState { webView.reload() } else { load(pageURL) } // reload() does nothing before a first page.
    }
    @objc private func goHome(_ sender: Any?) { load(HomepageStore.homepage()) }
    @objc private func setOpacity(_ sender: NSSlider) {
        let opacity = FloatSettings.clampedOpacity(sender.doubleValue)
        window.alphaValue = opacity
        FloatSettings.save(alwaysOnTop: window.level == .floating, opacity: opacity)
    }
    @objc private func toggleAlwaysOnTop(_ sender: Any?) {
        window.level = window.level == .floating ? .normal : .floating
        FloatSettings.save(alwaysOnTop: window.level == .floating, opacity: window.alphaValue)
        updateAlwaysOnTopButton()
    }
    @objc private func zoomIn(_ sender: Any?) { setPageZoom(webView.pageZoom * webView.magnification * Zoom.step) }
    @objc private func zoomOut(_ sender: Any?) { setPageZoom(webView.pageZoom * webView.magnification / Zoom.step) }
    @objc private func resetZoom(_ sender: Any?) {
        webView.magnification = 1
        setPageZoom(1)
    }
    @objc private func showSettings(_ sender: Any?) {
        if let settingsWindowController, settingsWindowController.window?.isVisible == true {
            settingsWindowController.showWindow(nil)
            settingsWindowController.window?.makeKeyAndOrderFront(nil)
            return
        }
        settingsWindowController = nil
        let globalShortcut = ShortcutStore.globalShortcut()
        let controller = SettingsWindowController(
            homepage: HomepageStore.homepage(),
            alwaysOnTop: window.level == .floating,
            opacity: window.alphaValue,
            shortcuts: ShortcutStore.shortcuts(),
            globalShortcut: globalShortcut,
            notice: hotKey.isRegistered ? nil : globalShortcut.map(unavailableMessage)
        ) { [weak self] draft in
            self?.applySettings(draft)
        }
        controller.onClose = { [weak self] in self?.settingsWindowController = nil }
        settingsWindowController = controller
        controller.window?.level = window.level
        controller.window?.center()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private func toggleFloat() {
        if settingsWindowController?.captureIfRecording(hotKey.current) == true { return }
        if NSApp.isActive && window.isVisible {
            NSApp.hide(nil)
            return
        }
        NSApp.unhide(nil)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        } else if !window.isVisible {
            window.makeKeyAndOrderFront(nil)
            settingsWindowController?.window?.makeKeyAndOrderFront(nil) // An open settings window stays in front.
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func load(_ url: URL, isRetry: Bool = false) {
        self.isRetry = isRetry
        pageURL = url
        startLoadDeadline()
        webView.load(URLRequest(url: url, timeoutInterval: Self.loadTimeout)) // Also ends a page that stalls halfway.
    }

    /// The request's own timeout starts over whenever the network path changes, so it cannot bound a load by itself.
    private func startLoadDeadline() {
        startPageTimer(Self.loadTimeout) {
            // Idle without a page: a link within the page behind the card can end a try silently.
            if case .shown = $0.pageState, !$0.webView.isLoading { return }
            $0.isStopped = true
            $0.pageState = .unreachable(reason: UnreachableCard.reason(for: URLError(.timedOut)))
            $0.webView.stopLoading()
        }
    }

    private func startPageTimer(_ seconds: TimeInterval, _ fire: @escaping (AppDelegate) -> Void) {
        pageTimer?.invalidate()
        pageTimer = .scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self.map(fire) }
    }

    private func loadFailed(_ error: Error) {
        let code = (error as NSError).code
        if code == NSURLErrorCancelled { return } // Stopped by the deadline or replaced by a newer load.
        if case .shown = pageState, (error as NSError).domain == "WebKitErrorDomain", code == 102 { return } // A download; the page stays.
        pageState = .unreachable(reason: UnreachableCard.reason(for: error))
    }

    /// Off until the first page has loaded, so the dark window shows instead of WebKit's white. WKWebView has no public switch for this.
    private func setWebViewDrawsBackground(_ draws: Bool) {
        guard webView.responds(to: Selector(("_setDrawsBackground:"))) else { return }
        webView.setValue(draws, forKey: "drawsBackground")
    }

    private func setPageZoom(_ pageZoom: CGFloat) {
        webView.magnification = 1
        webView.pageZoom = Zoom.clamped(pageZoom)
        Zoom.save(pageZoom: webView.pageZoom, magnification: webView.magnification)
    }

    private func showAlert(_ message: String, completion: @escaping () -> Void = {}) {
        let alert = NSAlert()
        alert.messageText = window.title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window) { _ in completion() }
    }

    private func updateAlwaysOnTopButton() {
        let isAlwaysOnTop = window.level == .floating
        alwaysOnTopButton?.state = isAlwaysOnTop ? .on : .off
        alwaysOnTopButton?.image = NSImage(systemSymbolName: isAlwaysOnTop ? "pin.fill" : "pin", accessibilityDescription: nil)
        alwaysOnTopButton?.setAccessibilityLabel("Always on Top: \(isAlwaysOnTop ? "On" : "Off")")
        alwaysOnTopButton?.toolTip = "Always on Top: \(isAlwaysOnTop ? "On" : "Off")"
        shortcutMenuItems[.alwaysOnTop]?.forEach { $0.state = isAlwaysOnTop ? .on : .off }
    }

    private func unavailableMessage(_ global: GlobalShortcut) -> String {
        "\(global.appShortcut.displayName) is used by macOS or another app."
    }

    private func applySettings(_ draft: SettingsDraft) -> String? {
        // An unchanged key that could not be registered at launch must not block the other settings.
        if !hotKey.register(draft.globalShortcut), draft.globalShortcut != ShortcutStore.globalShortcut() {
            return draft.globalShortcut.map(unavailableMessage) ?? "Could not clear the Show / Hide shortcut."
        }
        let previousHomepage = HomepageStore.homepage()
        HomepageStore.save(draft.homepage)
        FloatSettings.save(alwaysOnTop: draft.alwaysOnTop, opacity: draft.opacity)
        ShortcutStore.save(draft.shortcuts)
        ShortcutStore.saveGlobalShortcut(draft.globalShortcut)
        window.level = draft.alwaysOnTop ? .floating : .normal
        window.alphaValue = draft.opacity
        opacitySlider?.doubleValue = Double(draft.opacity)
        updateAlwaysOnTopButton()
        applyMenuShortcuts()
        if previousHomepage != draft.homepage { load(draft.homepage) }
        return nil
    }

    private func addShortcutMenuItem(to menu: NSMenu, action: ShortcutAction, selector: Selector) {
        let item = menu.addItem(withTitle: action.title, action: selector, keyEquivalent: "")
        item.target = self
        shortcutMenuItems[action, default: []].append(item)
    }

    private func applyMenuShortcuts() {
        let shortcuts = ShortcutStore.shortcuts()
        for action in ShortcutAction.allCases {
            guard let existingItems = shortcutMenuItems[action], let item = existingItems.first else { continue }
            existingItems.dropFirst().forEach { $0.menu?.removeItem($0) }
            let shortcut = shortcuts[action]
            item.keyEquivalent = shortcut?.key ?? ""
            item.keyEquivalentModifierMask = modifierMask(for: shortcut)
            shortcutMenuItems[action] = [item]
            if shortcut?.key == "+" {
                let alias = NSMenuItem(title: action.title, action: item.action, keyEquivalent: "=")
                alias.target = self
                alias.keyEquivalentModifierMask = modifierMask(for: shortcut)
                alias.isHidden = true
                alias.allowsKeyEquivalentWhenHidden = true
                alias.allowsAutomaticKeyEquivalentLocalization = false
                item.menu?.addItem(alias)
                shortcutMenuItems[action]?.append(alias)
            }
        }
    }

    private func modifierMask(for shortcut: AppShortcut?) -> NSEvent.ModifierFlags {
        guard let shortcut else { return [] }
        var mask: NSEvent.ModifierFlags = []
        if shortcut.modifiers & AppShortcut.command != 0 { mask.insert(.command) }
        if shortcut.modifiers & AppShortcut.option != 0 { mask.insert(.option) }
        if shortcut.modifiers & AppShortcut.control != 0 { mask.insert(.control) }
        if shortcut.modifiers & AppShortcut.shift != 0 { mask.insert(.shift) }
        return mask
    }

    func windowWillClose(_ notification: Notification) { NSApp.hide(nil) }

    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        window.screen?.visibleFrame ?? newFrame
    }

    func applicationWillTerminate(_ notification: Notification) {
        Zoom.save(pageZoom: webView.pageZoom, magnification: webView.magnification)
    }

    // Reloads, including the ones the page makes itself, reach here without going through load(_:).
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isStopped = false
        pageURL = webView.url ?? pageURL
        startLoadDeadline()
    }

    /// Text or pictures not sent yet, in the fields on screen and in what rmv keeps for its other conversations (ui/redpen.js, ui/chat.js).
    private static let hasDraft = """
        [...document.querySelectorAll("textarea")].some((t) => t.value.trim())
        || typeof drafts === "object" && [...drafts.keys()].some(hasDraft)
        || typeof chatDrafts === "object" && [...chatDrafts.values()].some((t) => t.trim())
        || typeof panelImgs === "object" && [...panelImgs.values()].some((l) => l.length)
        || typeof holdPanelReload === "function" && holdPanelReload()
        """

    // The last moment before a retry replaces the page behind the card. With a draft in that page, keep it: it reconnects by itself.
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let usual: WKNavigationResponsePolicy = navigationResponse.canShowMIMEType ? .allow : .cancel // Same as without this method.
        let old = webView.backForwardList.currentItem?.url, new = navigationResponse.response.url
        guard isRetry, navigationResponse.isForMainFrame, old?.host == new?.host, old?.port == new?.port else { return decisionHandler(usual) }
        webView.evaluateJavaScript(Self.hasDraft) { [weak self] hasDraft, _ in
            guard let self, self.isRetry, hasDraft as? Bool == true else { return decisionHandler(usual) }
            self.pageState = .shown
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if !isStopped { pageState = .shown }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { setWebViewDrawsBackground(true) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadFailed(error) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadFailed(error) }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let isEmbeddedFrame = navigationAction.targetFrame?.isMainFrame == false // Not something the user opened.
        guard let url = navigationAction.request.url else {
            if !isEmbeddedFrame { showAlert("Only http:// and https:// addresses are supported.") }
            decisionHandler(.cancel)
            return
        }
        if NavigationRouting.shouldOpenExternally(
            isLinkActivated: navigationAction.navigationType == .linkActivated,
            opensNewFrame: navigationAction.targetFrame == nil,
            requestURL: url,
            currentURL: webView.url
        ) {
            guard NavigationRouting.isAllowedExternalURL(url) else {
                showAlert("This link cannot be opened.")
                decisionHandler(.cancel)
                return
            }
            if !NSWorkspace.shared.open(url) {
                showAlert("Could not open link in the default app.")
            }
            decisionHandler(.cancel)
            return
        }
        guard HomepageStore.validatedURL(url.absoluteString) != nil else {
            if !isEmbeddedFrame { showAlert("Only http:// and https:// addresses are supported.") }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        showAlert(message, completion: completionHandler)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.beginSheetModal(for: window) { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }
}
