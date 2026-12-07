import XCTest
@testable import Island

@MainActor
final class ScriptStoreRunTests: XCTestCase {
    /// The exact scenario from the Script Logs spec: `first` should show up
    /// immediately, then two seconds later `second`, the stderr line, and
    /// the exit line should all be present together.
    func testStreamsOutputLiveAndKeepsLogAfterExit() async throws {
        let store = ScriptStore()
        let item = ScriptItem(
            name: "Log test",
            command: "echo first; sleep 2; echo second; echo error >&2; exit 1"
        )

        store.run(item)

        // Shortly after launch: "first" should already be visible.
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(store.logLines(for: item), ["first"])
        XCTAssertEqual(store.status(for: item), .running)

        // Still within the 2s sleep: nothing new yet.
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(store.logLines(for: item), ["first"])

        // After the sleep: "second", the stderr line, and the exit line.
        try await Task.sleep(for: .seconds(1.3))
        XCTAssertFalse(store.isRunning(item))
        let lines = store.logLines(for: item)
        XCTAssertTrue(lines.contains("first"))
        XCTAssertTrue(lines.contains("second"))
        XCTAssertTrue(lines.contains("error"))
        XCTAssertEqual(lines.last, "Exit 1")
        XCTAssertEqual(store.status(for: item), .failed("Exit code 1"))

        // The log must stay put after the process has exited — nothing
        // clears it just because the run finished.
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.logLines(for: item), lines)
    }

    func testLogResetsOnEachNewRun() async throws {
        let store = ScriptStore()
        let item = ScriptItem(name: "Twice", command: "echo one")

        store.run(item)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(store.logLines(for: item), ["one"])

        store.run(item)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(store.logLines(for: item), ["one"]) // same output, but it's a fresh run, not appended twice
    }

    func testToggleLogVisibility() {
        let store = ScriptStore()
        let item = ScriptItem(name: "x", command: "echo hi")

        XCTAssertFalse(store.expandedLogs.contains(item.id))
        store.toggleLogVisibility(item)
        XCTAssertTrue(store.expandedLogs.contains(item.id))
        store.toggleLogVisibility(item)
        XCTAssertFalse(store.expandedLogs.contains(item.id))
    }
}
