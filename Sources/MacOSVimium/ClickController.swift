import AppKit
import Carbon.HIToolbox
import MacOSVimiumCore

let debugLogging = CommandLine.arguments.contains("--verbose")
    || ProcessInfo.processInfo.environment["MACOSVIMIUM_DEBUG"] == "1"

/// Diagnostics go to stderr and only when asked for, so the app is quiet in
/// normal use.
func log(_ message: String) {
    guard debugLogging else { return }
    FileHandle.standardError.write(("macosvimium: " + message + "\n").data(using: .utf8)!)
}

/// Drives the click ("hint") mode: sweep the tree, paint labels, take keystrokes,
/// post a click.
final class ClickController {
    private let overlay: Overlay
    private var session: ClickSession?
    private var activeApp: NSRunningApplication?
    private(set) var isActive = false
    private var tutorVisible = false
    private var sweepGeneration = 0
    private var lastClickedTargetID: Int?
    private var lastClickTime = Date.distantPast
    private let treeBuilder = TreeBuilder()
    private let sweepQueue = DispatchQueue(label: "app.macosvimium.sweep", qos: .userInteractive)

    init(overlay: Overlay) {
        self.overlay = overlay
    }

    var lastApp: NSRunningApplication?

    // MARK: - Lifecycle

    func toggle() {
        isActive ? end() : activate()
    }

    func activate() {
        log("activate trusted=\(Permissions.isTrusted) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "nil")")
        guard Permissions.isTrusted else {
            Permissions.prompt()
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        guard let app = (front?.processIdentifier == getpid() ? lastApp : front),
              app.processIdentifier != getpid() else { return }

        if let bundleID = app.bundleIdentifier, Settings.shared.disabledBundleIDs.contains(bundleID) {
            NSSound.beep()
            return
        }

        activeApp = app
        let cold = AXEnabler.enableIfNeeded(app, enabled: Settings.shared.autoEnableWebApps)
        // A freshly nudged Chromium/Electron app needs a beat to build its tree.
        let delay: TimeInterval = cold ? 0.55 : (AXEnabler.hasNudged(app) ? 0.15 : 0)

        sweepGeneration += 1
        let generation = sweepGeneration
        var options = SweepOptions()
        options.includeMenuBar = Settings.shared.includeMenuBar
        options.includeDock = Settings.shared.includeDock
        options.screenFrames = Geometry.screenFramesAX

        let pid = app.processIdentifier
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.sweep(pid: pid, options: options, generation: generation)
            }
        } else {
            sweep(pid: pid, options: options, generation: generation)
        }
    }

    private func sweep(pid: pid_t, options: SweepOptions, generation: Int) {
        sweepQueue.async { [weak self] in
            guard let self else { return }
            let targets = self.treeBuilder.targets(forApp: pid, options: options)
            DispatchQueue.main.async {
                guard generation == self.sweepGeneration else { return }
                self.begin(with: targets)
            }
        }
    }

    private func begin(with targets: [Target]) {
        log("begin with \(targets.count) targets")
        guard !targets.isEmpty else {
            NSSound.beep()
            end()
            return
        }
        let labeler = Labeler(alphabet: Settings.shared.labelCharacters)
        session = ClickSession(targets: labeler.label(targets))
        isActive = true
        tutorVisible = false
        overlay.style.fontSize = CGFloat(Settings.shared.labelFontSize)
        if Settings.shared.hideCursor { Cursor.hide() }
        overlay.show()
        log("overlay shown visible=\(overlay.window.isVisible) key=\(overlay.window.isKeyWindow) frame=\(overlay.window.frame)")
        render()
        log("placements=\(shownPlacementCount)")
    }

    private var shownPlacementCount = 0

    func end() {
        guard isActive else { return }
        isActive = false
        sweepGeneration += 1
        overlay.hide()
        Cursor.show()
        session = nil
        activeApp = nil
    }

    // MARK: - Keys

    func handle(_ event: NSEvent) -> Bool {
        log("key code=\(event.keyCode) chars=\(event.characters ?? "-") plain=\(event.charactersIgnoringModifiers ?? "-") flags=\(event.modifierFlags.rawValue)")
        guard var session else { return false }
        let settings = Settings.shared
        let typed = event.characters ?? ""
        let plain = (event.charactersIgnoringModifiers ?? "").lowercased()
        let shift = event.modifierFlags.contains(.shift)

        switch Int(event.keyCode) {
        case kVK_Escape:
            if session.isSearching {
                session.endSearch()
                self.session = session
                render()
            } else {
                end()
            }
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            click(chained: true, modifiers: event.modifierFlags)
            return true
        case kVK_Tab:
            session.moveSelection(by: shift ? -1 : 1)
            self.session = session
            render()
            return true
        case kVK_DownArrow:
            session.moveSelection(by: 1)
            self.session = session
            render()
            return true
        case kVK_UpArrow:
            session.moveSelection(by: -1)
            self.session = session
            render()
            return true
        case kVK_Delete:
            session.deleteBackward()
            self.session = session
            render()
            return true
        case kVK_Space where !session.isSearching:
            click(chained: true, modifiers: event.modifierFlags)
            return true
        default:
            break
        }

        if shift {
            if typed == "?" {
                tutorVisible.toggle()
                render()
                return true
            }
            if typed == "*" {
                session.appendToQuery("*")
                self.session = session
                render()
                return true
            }
        }

        guard plain.count == 1, let character = plain.first else { return false }

        // `/` starts search, like Vim. Labels are the default so a typed label
        // never lands in the search field.
        if !session.isSearching, typed == "/", !settings.searchDisabled {
            session.beginSearch()
            self.session = session
            render()
            return true
        }

        let alphabet = Set(settings.labelCharacters)
        let isLabelKey = alphabet.contains(character) && (shift || !session.isSearching)

        if isLabelKey {
            session.appendToLabel(character)
            self.session = session
            render()
            if session.isExactLabelMatch {
                click(chained: true, modifiers: event.modifierFlags.subtracting(.shift))
            }
            return true
        }

        // In label mode, keys outside the alphabet do nothing.
        guard session.isSearching else { return true }

        if typed.count == 1 || plain.count == 1 {
            session.appendToQuery(typed.isEmpty ? plain : typed)
            self.session = session
            render()
            return true
        }
        return false
    }

    // MARK: - Rendering

    private func render() {
        guard let session else { return }
        var state = OverlayState()
        state.mode = .click
        state.query = session.query
        if session.isSearching {
            state.placeholder = "Search for something to click…"
            state.hint = session.isLabelTyping ? "label \(session.labelPrefix)" : "⇧ for labels · esc back to labels"
        } else {
            state.placeholder = Settings.shared.searchDisabled ? "Type a label…" : "Type a label, or / to search…"
            state.hint = session.isLabelTyping ? "label \(session.labelPrefix)" : "esc to exit"
        }

        let labelerStyle = overlay.style
        let layout = LabelLayout(
            labelHeight: labelerStyle.pillHeight,
            labelWidth: labelerStyle.characterWidth,
            verticalAlignment: .insideBottom
        )

        let candidates = session.targets.filter { target in
            if session.query.isEmpty || ClickSession.wildcardQueries.contains(Search.normalize(session.query)) {
                return !(session.isSearching && Settings.shared.hideLabelsWhenNothingSearched)
            }
            return Search.score(query: Search.normalize(session.query), target: target) != nil
        }
        state.placements = layout.layout(candidates)
        shownPlacementCount = state.placements.count

        if session.isLabelTyping {
            state.dimmedLabels = Set(candidates.filter { !$0.label.hasPrefix(session.labelPrefix) }.map(\.label))
        }

        if candidates.isEmpty, !session.query.isEmpty {
            state.hint = "no match"
            state.focusedRect = nil
        } else {
            state.focusedRect = session.focused?.frame
        }
        state.anchorScreen = anchorScreen(for: session.focused?.frame)
        if tutorVisible, let focused = session.focused {
            state.tutorText = tutorDescription(for: focused)
        } else {
            state.tutorText = nil
        }
        overlay.render(state)
        log("drawn: " + state.placements.prefix(8).map { "\($0.label)@\(Int($0.rect.minX)),\(Int($0.rect.minY))" }.joined(separator: " "))
        log("focused=\(state.focusedRect.map { "\(Int($0.minX)),\(Int($0.minY))" } ?? "none") style=\(overlay.style.fontSize)")
    }

    private func tutorDescription(for target: Target) -> String {
        var lines: [String] = []
        lines.append("role     \(target.role)")
        if let subrole = target.element.subrole { lines.append("subrole  \(subrole)") }
        if !target.title.isEmpty { lines.append("title    \(target.title)") }
        if let value = target.element.value, !value.isEmpty, value != target.title {
            lines.append("value    \(String(value.prefix(60)))")
        }
        if let identifier = target.element.identifier, !identifier.isEmpty {
            lines.append("ident    \(identifier)")
        }
        lines.append("frame    \(Int(target.frame.minX)),\(Int(target.frame.minY)) \(Int(target.frame.width))×\(Int(target.frame.height))")
        let actions = target.element.actions()
        lines.append("actions  \(actions.isEmpty ? "none" : actions.joined(separator: ", "))")
        return lines.joined(separator: "\n")
    }

    private func anchorScreen(for rect: CGRect?) -> CGRect {
        guard let rect, let screen = Geometry.screen(containingAXPoint: CGPoint(x: rect.midX, y: rect.midY)) else {
            return (Geometry.primaryScreen ?? NSScreen.screens.first)?.frame ?? Geometry.unionFrame
        }
        return screen.frame
    }

    // MARK: - Clicking

    private func click(chained: Bool, modifiers: NSEvent.ModifierFlags) {
        guard let target = session?.clickTarget else { return }
        let button: Clicker.Button = modifiers.contains(.shift) ? .right : .left
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }

        var clickCount = 1
        if chained, Settings.shared.chainClicks > 1,
           lastClickedTargetID == target.id,
           Date().timeIntervalSince(lastClickTime) < 0.7 {
            clickCount = 2
        }

        let point = target.clickPoint
        log("click \(target.role) \"\(target.title)\" at \(point) button=\(button) count=\(clickCount)")
        lastClickedTargetID = target.id
        lastClickTime = Date()

        overlay.hide()
        Cursor.show()
        isActive = false
        sweepGeneration += 1
        session = nil

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            Clicker.click(at: point, button: button, flags: flags, clickCount: clickCount)
            if Settings.shared.playSound {
                NSSound(named: "Pop")?.play()
            }
        }
    }
}
