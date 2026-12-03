import AppKit
import Carbon.HIToolbox

/// UserDefaults-backed settings.
///
/// Plain kebab-case keys, all registered in `register()` so a fresh install
/// behaves without any setup, and all scriptable with `defaults write`.
final class Settings {
    static let shared = Settings()
    static let didChange = Notification.Name("MacOSVimiumSettingsDidChange")

    private let defaults = UserDefaults.standard

    private func register() {
        defaults.register(defaults: [
            "label-characters": "sadfjklewcmpgh",
            "is-search-disabled": false,
            "hide-labels-when-nothing-is-searched": false,
            "include-menu-bar": false,
            "include-dock": false,
            "auto-enable-web-apps": true,
            "show-menubar-icon": true,
            "scroll-px-per-ms": 1.0,
            "dash-speed-multiplier": 5.5,
            "scroll-show-numbers": true,
            "map-arrow-keys-to-scroll": false,
            "auto-deactivate-scrolling": true,
            "auto-deactivate-scrolling-delay-s": 8.0,
            "label-font-size": 12.0,
            "play-sound": false,
            "hide-cursor": true,
            "chain-clicks": 1,
        ])
    }

    private init() { register() }

    private func changed() {
        NotificationCenter.default.post(name: Settings.didChange, object: nil)
    }

    var labelCharacters: String {
        get { defaults.string(forKey: "label-characters") ?? "sadfjklewcmpgh" }
        set { defaults.set(newValue, forKey: "label-characters"); changed() }
    }

    /// Turns off `/` search; the key name predates search being opt-in.
    var searchDisabled: Bool {
        get { defaults.bool(forKey: "is-search-disabled") }
        set { defaults.set(newValue, forKey: "is-search-disabled"); changed() }
    }

    var hideLabelsWhenNothingSearched: Bool {
        get { defaults.bool(forKey: "hide-labels-when-nothing-is-searched") }
        set { defaults.set(newValue, forKey: "hide-labels-when-nothing-is-searched"); changed() }
    }

    var includeMenuBar: Bool {
        get { defaults.bool(forKey: "include-menu-bar") }
        set { defaults.set(newValue, forKey: "include-menu-bar"); changed() }
    }

    var includeDock: Bool {
        get { defaults.bool(forKey: "include-dock") }
        set { defaults.set(newValue, forKey: "include-dock"); changed() }
    }

    var autoEnableWebApps: Bool {
        get { defaults.bool(forKey: "auto-enable-web-apps") }
        set { defaults.set(newValue, forKey: "auto-enable-web-apps"); changed() }
    }

    var showMenubarIcon: Bool {
        get { defaults.bool(forKey: "show-menubar-icon") }
        set { defaults.set(newValue, forKey: "show-menubar-icon"); changed() }
    }

    var scrollSpeed: Double {
        get { defaults.double(forKey: "scroll-px-per-ms") }
        set { defaults.set(newValue, forKey: "scroll-px-per-ms"); changed() }
    }

    var dashMultiplier: Double {
        get { defaults.double(forKey: "dash-speed-multiplier") }
        set { defaults.set(newValue, forKey: "dash-speed-multiplier"); changed() }
    }

    var scrollShowNumbers: Bool {
        get { defaults.bool(forKey: "scroll-show-numbers") }
        set { defaults.set(newValue, forKey: "scroll-show-numbers"); changed() }
    }

    var mapArrowKeysToScroll: Bool {
        get { defaults.bool(forKey: "map-arrow-keys-to-scroll") }
        set { defaults.set(newValue, forKey: "map-arrow-keys-to-scroll"); changed() }
    }

    var autoDeactivateScrolling: Bool {
        get { defaults.bool(forKey: "auto-deactivate-scrolling") }
        set { defaults.set(newValue, forKey: "auto-deactivate-scrolling"); changed() }
    }

    var autoDeactivateDelay: Double {
        get { defaults.double(forKey: "auto-deactivate-scrolling-delay-s") }
        set { defaults.set(newValue, forKey: "auto-deactivate-scrolling-delay-s"); changed() }
    }

    var labelFontSize: Double {
        get { defaults.double(forKey: "label-font-size") }
        set { defaults.set(newValue, forKey: "label-font-size"); changed() }
    }

    var playSound: Bool {
        get { defaults.bool(forKey: "play-sound") }
        set { defaults.set(newValue, forKey: "play-sound"); changed() }
    }

    var hideCursor: Bool {
        get { defaults.bool(forKey: "hide-cursor") }
        set { defaults.set(newValue, forKey: "hide-cursor"); changed() }
    }

    /// 1 = single click every time, 2+ = chain repeated clicks into a double click.
    var chainClicks: Int {
        get { max(1, defaults.integer(forKey: "chain-clicks")) }
        set { defaults.set(newValue, forKey: "chain-clicks"); changed() }
    }

    var disabledBundleIDs: [String] {
        get { defaults.stringArray(forKey: "disabled-bundle-ids") ?? [] }
        set { defaults.set(newValue, forKey: "disabled-bundle-ids"); changed() }
    }

    var clickShortcut: KeyCombo {
        get { combo(forKey: "click-shortcut") ?? .defaultClick }
        set { setCombo(newValue, forKey: "click-shortcut") }
    }

    var scrollShortcut: KeyCombo {
        get { combo(forKey: "scroll-shortcut") ?? .defaultScroll }
        set { setCombo(newValue, forKey: "scroll-shortcut") }
    }

    private func combo(forKey key: String) -> KeyCombo? {
        guard let dict = defaults.dictionary(forKey: key),
              let keyCode = dict["keyCode"] as? Int,
              let modifiers = dict["modifiers"] as? Int else { return nil }
        return KeyCombo(keyCode: UInt32(keyCode), modifiers: UInt(modifiers))
    }

    private func setCombo(_ combo: KeyCombo, forKey key: String) {
        defaults.set(["keyCode": Int(combo.keyCode), "modifiers": Int(combo.modifiers)], forKey: key)
        changed()
    }
}
