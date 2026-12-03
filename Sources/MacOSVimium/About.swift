import Foundation

/// Product identity in one place, so the About panel, the settings footer and
/// the menu agree.
enum About {
    static let repositoryURL = URL(string: "https://github.com/aj47/MacOSVimium")!
    static let issuesURL = URL(string: "https://github.com/aj47/MacOSVimium/issues/new")!

    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    static var versionLine: String {
        "Version \(version) (\(build))"
    }
}
