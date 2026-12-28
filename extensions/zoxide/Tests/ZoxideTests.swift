import Testing

@testable import zoxide

struct ZoxideTests {
    @Test func parsesScoredAndBareLines() {
        let entries = ZoxideList.parse("42.5  /Users/grandis/work/app\n/Users/grandis/Documents\n")
        #expect(entries.count == 2)
        #expect(entries[0].score == 42.5)
        #expect(entries[0].path == "/Users/grandis/work/app")
        #expect(entries[0].name == "app")
        #expect(entries[0].parent == "/Users/grandis/work")
        #expect(entries[1].score == nil)
    }

    @Test func friendlyShortensHome() {
        let entry = ZoxideEntry(score: 1, path: "/Users/grandis/work/app")
        #expect(entry.friendly(home: "/Users/grandis") == "~/work/app")
        #expect(ZoxideEntry(score: 1, path: "/opt/x").friendly(home: "/Users/grandis") == "/opt/x")
    }

    @Test func fuzzyMatchesSubsequenceAndPrefersTightSpans() {
        let entries = [
            ZoxideEntry(score: nil, path: "/Users/grandis/Documents/alpha/wide/span"),
            ZoxideEntry(score: nil, path: "/Users/grandis/work/span"),
            ZoxideEntry(score: nil, path: "/Users/grandis/nothing"),
        ]
        let matches = ZoxideList.fuzzyFilter(entries, query: "span", home: "/Users/grandis")
        #expect(matches.count == 2)
        #expect(matches[0].path == "/Users/grandis/work/span")
    }

    @Test func pathsWithColonsSurviveActionSplitting() {
        let action = "open:/Users/x/a:b"
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        #expect(parts == ["open", "/Users/x/a:b"])
        #expect(ZoxideList.keywords(from: "  work   app ") == ["work", "app"])
    }
}
