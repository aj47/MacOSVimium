import AppKit

/// A deliberately plain preferences window: every control here maps to one key
/// in `Settings`, and every key is written straight to UserDefaults.
final class SettingsWindow {
    private var window: NSWindow?
    private var content: SettingsContentView?
    private var keyObserver: NSObjectProtocol?

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 560),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "MacOSVimium"
            window.center()
            window.isReleasedWhenClosed = false
            let content = SettingsContentView(frame: NSRect(x: 0, y: 0, width: 480, height: 560))
            window.contentView = content
            window.setContentSize(NSSize(width: 480, height: content.fittingHeight))
            window.center()
            self.window = window
            self.content = content
            // Login items can be changed in System Settings while this window
            // is open; re-read the status whenever the window comes back.
            keyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                self?.content?.refreshLaunchAtLogin()
            }
        }
        content?.refreshLaunchAtLogin()
        window?.makeKeyAndOrderFront(nil)
    }
}

final class SettingsContentView: NSView {
    private let settings = Settings.shared
    private var recorder: ShortcutRecorder?
    private var launchAtLoginBox: NSButton?
    private let stack = NSStackView()

    /// Height that shows every row, so nothing is clipped at the bottom.
    var fittingHeight: CGFloat { stack.fittingSize.height + 40 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
        ])

        if !Permissions.isTrusted {
            let warning = NSTextField(labelWithString: "⚠︎ MacOSVimium needs Accessibility access to see and click things.")
            warning.textColor = .systemOrange
            stack.addArrangedSubview(warning)
            stack.addArrangedSubview(NSButton(title: "Open System Settings", target: self, action: #selector(grantAccess)))
            stack.addArrangedSubview(divider())
        }

        stack.addArrangedSubview(section("Activation"))
        stack.addArrangedSubview(shortcutRow("Click mode", combo: settings.clickShortcut, key: .click))
        stack.addArrangedSubview(shortcutRow("Scroll mode", combo: settings.scrollShortcut, key: .scroll))

        stack.addArrangedSubview(divider())
        stack.addArrangedSubview(section("Clicking"))
        stack.addArrangedSubview(checkbox("Labels only (no search; type labels without Shift)", settings.labelsOnly, #selector(toggleLabelsOnly)))
        stack.addArrangedSubview(checkbox("Hide labels until something is searched", settings.hideLabelsWhenNothingSearched, #selector(toggleHideLabels)))
        stack.addArrangedSubview(checkbox("Include menu bar items", settings.includeMenuBar, #selector(toggleMenuBar)))
        stack.addArrangedSubview(checkbox("Include Dock", settings.includeDock, #selector(toggleDock)))
        stack.addArrangedSubview(checkbox("Turn on accessibility in Chromium/Electron apps", settings.autoEnableWebApps, #selector(toggleWebApps)))
        stack.addArrangedSubview(textField("Label characters", value: settings.labelCharacters, action: #selector(labelCharactersChanged)))

        stack.addArrangedSubview(divider())
        stack.addArrangedSubview(section("Scrolling"))
        stack.addArrangedSubview(checkbox("Show numbers on scroll areas", settings.scrollShowNumbers, #selector(toggleScrollNumbers)))
        stack.addArrangedSubview(checkbox("Leave scroll mode when idle", settings.autoDeactivateScrolling, #selector(toggleAutoDeactivate)))
        stack.addArrangedSubview(textField("Scroll speed", value: String(format: "%.1f", settings.scrollSpeed), action: #selector(scrollSpeedChanged)))

        stack.addArrangedSubview(divider())
        stack.addArrangedSubview(section("Exceptions"))
        let hint = NSTextField(labelWithString: "Bundle IDs to ignore, one per line (e.g. com.apple.Terminal)")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 11)
        stack.addArrangedSubview(hint)

        let exceptions = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 64))
        exceptions.string = settings.disabledBundleIDs.joined(separator: "\n")
        exceptions.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        exceptions.isRichText = false
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 64))
        scrollView.documentView = exceptions
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.widthAnchor.constraint(equalToConstant: 420).isActive = true
        scrollView.heightAnchor.constraint(equalToConstant: 64).isActive = true
        stack.addArrangedSubview(scrollView)
        self.exceptionsView = exceptions

        let saveButton = NSButton(title: "Save exceptions", target: self, action: #selector(saveExceptions))
        stack.addArrangedSubview(saveButton)

        stack.addArrangedSubview(divider())
        stack.addArrangedSubview(launchAtLoginRow())
        stack.addArrangedSubview(checkbox("Show menu bar icon", settings.showMenubarIcon, #selector(toggleMenuBarIcon)))

        stack.addArrangedSubview(divider())
        let footer = NSTextField(labelWithString: "MacOSVimium \(About.version) · MIT licence · github.com/aj47/MacOSVimium")
        footer.font = .systemFont(ofSize: 10)
        footer.textColor = .tertiaryLabelColor
        stack.addArrangedSubview(footer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var exceptionsView: NSTextView?

    /// Re-read from `SMAppService`; the checkbox is never the source of truth.
    func refreshLaunchAtLogin() {
        guard let box = launchAtLoginBox else { return }
        box.title = LaunchAtLogin.needsApproval ? "Launch at login (needs approval in System Settings)" : "Launch at login"
        box.state = LaunchAtLogin.controlState
    }

    // MARK: - Builders

    private func launchAtLoginRow() -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        let box = NSButton(checkboxWithTitle: "Launch at login", target: self, action: #selector(toggleLaunchAtLogin))
        box.allowsMixedState = true
        launchAtLoginBox = box
        let open = NSButton(title: "Login Items…", target: self, action: #selector(openLoginItems))
        open.controlSize = .small
        open.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        row.addArrangedSubview(box)
        row.addArrangedSubview(open)
        refreshLaunchAtLogin()
        return row
    }

    private func section(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title.uppercased())
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func divider() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.widthAnchor.constraint(equalToConstant: 440).isActive = true
        return box
    }

    private func checkbox(_ title: String, _ value: Bool, _ action: Selector) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: self, action: action)
        button.state = value ? .on : .off
        return button
    }

    private func textField(_ title: String, value: String, action: Selector) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        let label = NSTextField(labelWithString: title)
        label.widthAnchor.constraint(equalToConstant: 180).isActive = true
        let input = NSTextField(string: value)
        input.target = self
        input.action = action
        input.widthAnchor.constraint(equalToConstant: 200).isActive = true
        row.addArrangedSubview(label)
        row.addArrangedSubview(input)
        return row
    }

    private func shortcutRow(_ title: String, combo: KeyCombo, key: ShortcutRecorder.Slot) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        let label = NSTextField(labelWithString: title)
        label.widthAnchor.constraint(equalToConstant: 180).isActive = true
        let button = NSButton(title: combo.displayString, target: nil, action: nil)
        button.widthAnchor.constraint(equalToConstant: 130).isActive = true
        let recorder = ShortcutRecorder(button: button, slot: key)
        recorder.onRecord = { [weak self] combo in
            guard let self else { return }
            switch key {
            case .click: self.settings.clickShortcut = combo
            case .scroll: self.settings.scrollShortcut = combo
            }
        }
        self.recorder = self.recorder ?? recorder
        self.recorders.append(recorder)
        row.addArrangedSubview(label)
        row.addArrangedSubview(button)
        return row
    }

    private var recorders: [ShortcutRecorder] = []

    // MARK: - Actions

    @objc private func grantAccess() {
        Permissions.prompt()
        Permissions.openAccessibilitySettings()
    }

    @objc private func toggleLabelsOnly(_ sender: NSButton) { settings.labelsOnly = sender.state == .on }
    @objc private func toggleHideLabels(_ sender: NSButton) { settings.hideLabelsWhenNothingSearched = sender.state == .on }
    @objc private func toggleMenuBar(_ sender: NSButton) { settings.includeMenuBar = sender.state == .on }
    @objc private func toggleDock(_ sender: NSButton) { settings.includeDock = sender.state == .on }
    @objc private func toggleWebApps(_ sender: NSButton) { settings.autoEnableWebApps = sender.state == .on }
    @objc private func toggleScrollNumbers(_ sender: NSButton) { settings.scrollShowNumbers = sender.state == .on }
    @objc private func toggleAutoDeactivate(_ sender: NSButton) { settings.autoDeactivateScrolling = sender.state == .on }
    @objc private func toggleMenuBarIcon(_ sender: NSButton) { settings.showMenubarIcon = sender.state == .on }

    @objc private func toggleLaunchAtLogin(_ sender: NSButton) {
        // Decide from the live status, not the checkbox's cycled state.
        LaunchAtLogin.toggle()
        refreshLaunchAtLogin()
    }

    @objc private func openLoginItems(_ sender: NSButton) { LaunchAtLogin.openSystemSettings() }

    @objc private func labelCharactersChanged(_ sender: NSTextField) {
        let filtered = sender.stringValue.filter { !$0.isWhitespace }
        guard filtered.count >= 2 else {
            sender.stringValue = settings.labelCharacters
            return
        }
        settings.labelCharacters = filtered
    }

    @objc private func scrollSpeedChanged(_ sender: NSTextField) {
        if let value = Double(sender.stringValue), value > 0 { settings.scrollSpeed = value }
    }

    @objc private func saveExceptions(_ sender: NSButton) {
        guard let text = exceptionsView?.string else { return }
        settings.disabledBundleIDs = text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// Click a button, press a key combination, and it is captured. Carbon hot keys
/// need a key code plus modifiers, which is exactly what `NSEvent` gives us.
final class ShortcutRecorder {
    enum Slot { case click, scroll }

    private let button: NSButton
    private let slot: Slot
    private var monitor: Any?
    var onRecord: ((KeyCombo) -> Void)?

    init(button: NSButton, slot: Slot) {
        self.button = button
        self.slot = slot
        button.target = self
        button.action = #selector(begin)
    }

    @objc private func begin() {
        guard monitor == nil else { return }
        let original = button.title
        button.title = "Press keys…"
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            if event.type == .flagsChanged { return nil }
            if event.keyCode == 53 {  // Esc cancels
                self.finish(original)
                return nil
            }
            let modifiers = event.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            let combo = KeyCombo(keyCode: UInt32(event.keyCode), modifiers: modifiers.rawValue)
            self.finish(combo.displayString)
            self.onRecord?(combo)
            return nil
        }
    }

    private func finish(_ title: String) {
        button.title = title
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
