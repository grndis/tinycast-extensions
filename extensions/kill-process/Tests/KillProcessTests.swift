import Testing

@testable import kill_process

struct ProcessListTests {
    private static let sample = """
        PID  PPID  %CPU %MEM    RSS COMM
          1     0   0.0  0.1  12345 /sbin/launchd
        501     1   3.5  2.4 204800 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
        77     1  12.0  0.5  40000 /usr/libexec/foo bar
        """

    @Test func parsesPathWithSpaces() {
        let processes = ProcessList.parse(Self.sample)
        #expect(processes.count == 3)
        #expect(processes[1].name == "Google Chrome")
        #expect(processes[1].pid == 501)
        #expect(processes[2].path == "/usr/libexec/foo bar")
        #expect(processes[1].cpu == 3.5)
    }

    @Test func sortsByCPUAndMemory() {
        let rows = ProcessList.rows(ProcessList.parse(Self.sample), grouped: false)
        #expect(ProcessList.sorted(rows, by: .cpu, prioritizeApps: false).first?.pid == 77)
        #expect(ProcessList.sorted(rows, by: .memory, prioritizeApps: false).first?.pid == 501)
    }

    private static let grouped = """
        501     1  10.0  2.4 200000 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
        502   501   5.0  1.0  80000 /Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper
        503   501   1.0  0.5  40000 /Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper.app/Contents/XPC/helper
        601     1   0.1  0.1   5000 /usr/bin/ssh
        """

    @Test func foldsAnAppsProcessesIntoOneRowLikeRaycast() {
        let rows = ProcessList.rows(ProcessList.parse(Self.grouped), grouped: true)
        let chrome = rows.first { $0.name == "Google Chrome" }
        #expect(chrome?.members.count == 3)
        #expect(chrome?.groupSize == 2)
        #expect(chrome?.cpu == 16.0)
        #expect(chrome?.isApp == true)
        #expect(chrome?.killPids.sorted() == [501, 502, 503])
        #expect(rows.contains { $0.pid == 601 && $0.groupSize == 0 })
        #expect(ProcessList.rows(ProcessList.parse(Self.grouped), grouped: false).count == 4)
    }

    @Test func searchesInsideAGroupAndByPathsOrPIDsOnlyWhenAsked() {
        let rows = ProcessList.rows(ProcessList.parse(Self.grouped), grouped: true)
        #expect(ProcessList.visible(rows, options: .init(text: "chrome")).count == 1)
        let helper = ProcessList.visible(rows, options: .init(text: "helper"))
        #expect(helper.allSatisfy { $0.groupSize == 0 })
        #expect(ProcessList.visible(rows, options: .init(text: "ssh")).map(\.pid) == [601])
        // A group row's path is the main process; children found by path show up on their own, as in Raycast.
        let byPath = ProcessList.Query(text: "frameworks", searchInPaths: true)
        #expect(ProcessList.visible(rows, options: .init(text: "frameworks")).isEmpty)
        let helpers = ProcessList.visible(rows, options: byPath)
        #expect(helpers.map(\.pid).sorted() == [502, 503])
        #expect(helpers.allSatisfy { $0.groupSize == 0 })
        #expect(ProcessList.visible(rows, options: .init(text: "601", searchInPid: true)).map(\.pid) == [601])
    }

    @Test func matchesNamePathAndPID() {
        let processes = ProcessList.parse(Self.sample)
        #expect(ProcessList.matches(processes[1], query: "chrome"))
        #expect(ProcessList.matches(processes[1], query: "501", options: .init(searchInPid: true)))
        #expect(ProcessList.matches(processes[2], query: "foo bar"))
        #expect(!ProcessList.matches(processes[0], query: "chrome"))
        #expect(ProcessList.matches(processes[0], query: "  "))
    }

    @Test func readsDecimalComma() {
        let output = "  9     1   1,5  0,2  500 /bin/sleep\n"
        #expect(ProcessList.parse(output).first?.cpu == 1.5)
    }
}
