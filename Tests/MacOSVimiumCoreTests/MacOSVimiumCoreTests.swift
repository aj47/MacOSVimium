import ApplicationServices
import XCTest
@testable import MacOSVimiumCore

final class LabelerTests: XCTestCase {
    func testLabelLengthGrowsWithTargets() {
        let labeler = Labeler()
        XCTAssertEqual(labeler.length(for: 14), 1)
        XCTAssertEqual(labeler.length(for: 15), 2)
        XCTAssertEqual(labeler.length(for: 196), 2)
        XCTAssertEqual(labeler.length(for: 197), 3)
    }

    func testDealsHomeRowFirstThenSecondCharacterFastest() {
        let labels = Labeler().labels(count: 16)
        XCTAssertEqual(Array(labels.prefix(3)), ["ss", "sa", "sd"])
        XCTAssertEqual(labels[13], "sh")
        XCTAssertEqual(labels[14], "as")
    }

    func testLabelsAreUnique() {
        let labels = Labeler().labels(count: 500)
        XCTAssertEqual(Set(labels).count, 500)
    }

    func testLayoutAvoidsOverlappingPills() {
        func target(_ id: Int, _ y: CGFloat) -> Target {
            Target(id: id, element: AXElement(AXUIElementCreateSystemWide()), frame: CGRect(x: 100, y: y, width: 60, height: 20), role: "AXButton", title: "t", searchKeys: ["t"], label: "s\(id)")
        }
        let placements = LabelLayout().layout([target(0, 100), target(1, 102)])
        XCTAssertEqual(placements.count, 2)
        XCTAssertFalse(placements[0].rect.intersects(placements[1].rect))
        XCTAssertTrue(placements[1].displaced)
    }
}

final class SearchTests: XCTestCase {
    func testPrefixBeatsSubsequence() {
        let prefix = Search.score(query: "get", in: "Get Started")
        let subsequence = Search.score(query: "get", in: "Grocery Expense Tracker")
        XCTAssertNotNil(prefix)
        XCTAssertNotNil(subsequence)
        XCTAssertGreaterThan(prefix!, subsequence!)
    }

    func testCaseAndSpacesIgnored() {
        XCTAssertNotNil(Search.score(query: "get start", in: "Get Started"))
        XCTAssertNil(Search.score(query: "zzz", in: "Get Started"))
    }
}

final class ClickSessionTests: XCTestCase {
    private func makeSession() -> ClickSession {
        let targets = ["Save", "Cancel", "Settings", "Share"].enumerated().map { index, title in
            Target(
                id: index,
                element: AXElement(AXUIElementCreateSystemWide()),
                frame: CGRect(x: 0, y: CGFloat(index) * 30, width: 80, height: 20),
                role: "AXButton",
                title: title,
                searchKeys: [title],
                label: Labeler().labels(count: 4)[index]
            )
        }
        return ClickSession(targets: targets)
    }

    func testSearchNarrowsMatches() {
        var session = makeSession()
        session.appendToQuery("sa")
        // "Share" is a legitimate subsequence match; "Save" must rank first.
        XCTAssertEqual(session.focused?.title, "Save")
        XCTAssertTrue(session.visibleTargets.map(\.title).contains("Save"))
        XCTAssertEqual(session.focused?.title, "Save")
    }

    func testLabelPrefixNarrowsLabels() {
        var session = makeSession()
        session.appendToLabel("s")
        XCTAssertEqual(session.visibleTargets.count, 1)  // only "ss" starts with s at this size
        XCTAssertTrue(session.isLabelTyping)
        session.clearLabel()
        XCTAssertEqual(session.visibleTargets.count, 4)
    }

    func testSelectionWraps() {
        var session = makeSession()
        session.moveSelection(by: -1)
        XCTAssertEqual(session.selection, 3)
        session.moveSelection(by: 2)
        XCTAssertEqual(session.selection, 1)
    }

    func testStartsInLabelModeAndSlashSearchRoundTrips() {
        var session = makeSession()
        XCTAssertFalse(session.isSearching)
        session.beginSearch()
        XCTAssertTrue(session.isSearching)
        session.appendToQuery("sa")
        XCTAssertEqual(session.focused?.title, "Save")
        session.endSearch()
        XCTAssertFalse(session.isSearching)
        XCTAssertEqual(session.query, "")
        XCTAssertEqual(session.visibleTargets.count, 4)
    }

    func testBackspaceOnEmptyQueryLeavesSearch() {
        var session = makeSession()
        session.beginSearch()
        session.appendToQuery("s")
        session.deleteBackward()
        XCTAssertTrue(session.isSearching)
        session.deleteBackward()
        XCTAssertFalse(session.isSearching)
    }

    func testWildcardMatchesEverything() {
        var session = makeSession()
        session.appendToQuery("*")
        XCTAssertEqual(session.visibleTargets.count, 4)
    }
}
