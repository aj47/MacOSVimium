import AppKit
import MacOSVimiumCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let overlay = Overlay()
    private lazy var clickController = ClickController(overlay: overlay)
    private lazy var scrollController = ScrollController(overlay: overlay)
    private var statusItem: NSStatusItem?
    private var launchAtLoginItem: NSMenuItem?
    private var clickHotKey: HotKey?
    private var scrollHotKey: HotKey?
    private var settingsWindow: SettingsWindow?
    private var permissionTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var didPromptForPermission = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        if !Permissions.isTrusted {
            Permissions.prompt()
            didPromptForPermission = true
        }

        setupStatusItem()
        registerHotKeys()
        observe()
        installKeyRouter()

        if CommandLine.arguments.contains("--verbose") {
            Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
                let description = NSApp.windows.map { w in
                    "\(type(of: w)) vis=\(w.isVisible) key=\(w.isKeyWindow) level=\(w.level.rawValue) frame=\(w.frame) occ=\(w.occlusionState.rawValue) alpha=\(w.alphaValue)"
                }
                log("pid \(getpid()) windows(\(NSApp.windows.count)): \(description.joined(separator: " | "))")
            }
        }

        if CommandLine.arguments.contains("--about") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.showAbout()
            }
        }

        if CommandLine.arguments.contains("--activate-scroll") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.activateScroll()
            }
        }

        if CommandLine.arguments.contains("--activate") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.activateClick()
            }
        }

        // Accessibility can be granted while the app is running.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            if Permissions.isTrusted {
                self.refreshMenuState()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Cursor.show()
    }

    // MARK: - Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Self.statusImage()
        item.button?.image?.isTemplate = true
        statusItem = item
        rebuildMenu()
    }

    private static func statusImage() -> NSImage? {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        image.lockFocus()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold),
            .foregroundColor: NSColor.black,
        ]
        let text = NSAttributedString(string: "⌘", attributes: attributes)
        let textSize = text.size()
        text.draw(at: NSPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2))
        image.unlockFocus()
        return image
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        let trusted = Permissions.isTrusted

        let clickItem = NSMenuItem(
            title: "Click Mode\t\(Settings.shared.clickShortcut.displayString)",
            action: #selector(activateClick),
            keyEquivalent: ""
        )
        clickItem.target = self
        clickItem.isEnabled = trusted
        menu.addItem(clickItem)

        let scrollItem = NSMenuItem(
            title: "Scroll Mode\t\(Settings.shared.scrollShortcut.displayString)",
            action: #selector(activateScroll),
            keyEquivalent: ""
        )
        scrollItem.target = self
        scrollItem.isEnabled = trusted
        menu.addItem(scrollItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let launchItem = NSMenuItem(title: LaunchAtLogin.title, action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchItem.target = self
        menu.addItem(launchItem)
        launchAtLoginItem = launchItem
        refreshLaunchAtLoginItem()

        if !trusted {
            let permission = NSMenuItem(title: "Grant Accessibility Access…", action: #selector(openPermissions), keyEquivalent: "")
            permission.target = self
            menu.addItem(permission)
        }

        menu.addItem(.separator())
        let about = NSMenuItem(title: "About MacOSVimium", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        let repo = NSMenuItem(title: "Source on GitHub", action: #selector(openRepository), keyEquivalent: "")
        repo.target = self
        menu.addItem(repo)

        let issues = NSMenuItem(title: "Report an Issue…", action: #selector(openIssues), keyEquivalent: "")
        issues.target = self
        menu.addItem(issues)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit MacOSVimium", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        menu.delegate = self
        statusItem?.menu = menu
        statusItem?.isVisible = Settings.shared.showMenubarIcon
    }

    /// Login items can change in System Settings while we run, so ask
    /// `SMAppService` each time the menu opens.
    func menuWillOpen(_ menu: NSMenu) {
        refreshLaunchAtLoginItem()
    }

    private func refreshLaunchAtLoginItem() {
        launchAtLoginItem?.title = LaunchAtLogin.title
        launchAtLoginItem?.state = LaunchAtLogin.controlState
    }

    private func refreshMenuState() {
        if !Permissions.isTrusted {
            rebuildMenu()
            return
        }
        registerHotKeys()
        rebuildMenu()
        permissionTimer?.invalidate()
        permissionTimer = nil
    }

    /// One key handler for the overlay: the active mode gets the event first.
    private func installKeyRouter() {
        overlay.view.onKey = { [weak self] event in
            guard let self else { return false }
            if self.clickController.isActive { return self.clickController.handle(event) }
            if self.scrollController.isActive { return self.scrollController.handle(event) }
            return false
        }
    }

    // MARK: - Hot keys

    private func registerHotKeys() {
        clickHotKey = nil
        scrollHotKey = nil
        guard Permissions.isTrusted else { return }
        clickHotKey = HotKey(Settings.shared.clickShortcut) { [weak self] in
            self?.clickController.toggle()
        }
        scrollHotKey = HotKey(Settings.shared.scrollShortcut) { [weak self] in
            self?.scrollController.toggle()
        }
    }

    // MARK: - Observers

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: Settings.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.registerHotKeys()
            self?.rebuildMenu()
        })

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self else { return }
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            if app.processIdentifier == getpid() { return }
            AXEnabler.enableIfNeeded(app, enabled: Settings.shared.autoEnableWebApps)
            if self.clickController.isActive { self.clickController.end() }
            if self.scrollController.isActive { self.scrollController.end() }
        })

        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.overlay.isVisible, !self.clickController.isActive {
                self.overlay.hide()
            }
        })
    }

    // MARK: - Actions

    @objc private func activateClick() {
        clickController.lastApp = NSWorkspace.shared.frontmostApplication
        clickController.toggle()
    }

    @objc private func activateScroll() {
        scrollController.lastApp = NSWorkspace.shared.frontmostApplication
        scrollController.toggle()
    }

    @objc private func openSettings() {
        if settingsWindow == nil { settingsWindow = SettingsWindow() }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.show()
    }

    @objc private func toggleLaunchAtLogin() {
        LaunchAtLogin.toggle()
        refreshLaunchAtLoginItem()
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let credits = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let body: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]
        credits.append(NSAttributedString(
            string: "Press \(Settings.shared.clickShortcut.displayString) and type the label of anything you want to click.\n",
            attributes: body
        ))
        credits.append(NSAttributedString(
            string: "\nFree and open source under the MIT licence.\n",
            attributes: body
        ))
        let link: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .link: About.repositoryURL,
            .paragraphStyle: paragraph,
        ]
        credits.append(NSAttributedString(string: "github.com/aj47/MacOSVimium", attributes: link))
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "MacOSVimium",
            .applicationVersion: version,
            .credits: credits,
        ])
    }

    @objc private func openRepository() {
        NSWorkspace.shared.open(About.repositoryURL)
    }

    @objc private func openIssues() {
        NSWorkspace.shared.open(About.issuesURL)
    }

    @objc private func openPermissions() {
        Permissions.prompt()
        Permissions.openAccessibilitySettings()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
