import XCTest
import Darwin

/// Speed budgets for performance tests. The budgets were set on a developer Mac and only mean
/// something there, and only when it isn't busy with other work (parallel builds, indexing, a
/// game in Game Mode). On an idle machine a miss fails as usual; on a busy one, or on a CI runner,
/// it skips the test with the numbers instead. (xcodebuild hands tests only `TEST_RUNNER_`
/// variables, without the prefix, so the release workflow sets `TEST_RUNNER_CI`.)
enum Budget {
    /// The last minute's load average against the cores available.
    static var machineIsBusy: Bool {
        if ProcessInfo.processInfo.environment["CI"] != nil { return true }
        var load = [Double](repeating: 0, count: 3)
        guard getloadavg(&load, 3) == 3 else { return false }
        return load[0] > Double(ProcessInfo.processInfo.activeProcessorCount) * 0.6
    }
}

/// `seconds < budget`, or a skip when it isn't and the machine is busy.
func XCTAssertWithinBudget(_ seconds: Double, _ budget: Double, _ message: String = "",
                           file: StaticString = #filePath, line: UInt = #line) throws {
    if seconds >= budget, Budget.machineIsBusy {
        throw XCTSkip(String(format: "%.3f s against a %.3f s budget on a busy machine or CI runner", seconds, budget)
                      + (message.isEmpty ? "" : " (\(message))"))
    }
    XCTAssertLessThan(seconds, budget, message, file: file, line: line)
}
