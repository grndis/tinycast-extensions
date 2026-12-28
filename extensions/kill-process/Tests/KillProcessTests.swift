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
        let processes = ProcessList.parse(Self.sample)
        #expect(ProcessList.sorted(processes, by: .cpu).first?.pid == 77)
        #expect(ProcessList.sorted(processes, by: .memory).first?.pid == 501)
    }

    @Test func matchesNamePathAndPID() {
        let processes = ProcessList.parse(Self.sample)
        #expect(ProcessList.matches(processes[1], query: "chrome"))
        #expect(ProcessList.matches(processes[1], query: "501"))
        #expect(ProcessList.matches(processes[2], query: "foo bar"))
        #expect(!ProcessList.matches(processes[0], query: "chrome"))
        #expect(ProcessList.matches(processes[0], query: "  "))
    }

    @Test func readsDecimalComma() {
        let output = "  9     1   1,5  0,2  500 /bin/sleep\n"
        #expect(ProcessList.parse(output).first?.cpu == 1.5)
    }
}
