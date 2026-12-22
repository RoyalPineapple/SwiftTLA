import Foundation
import SwiftTLATesting
import Testing

// Run the 150-sandwich check on a dedicated thread with room for the debug build on macOS.
private func runClosingCheck() {
    let thread = Thread {
        SwiftTLATesting._runCheckInChild(
            named: "ClosingDeli", claims: [], failing: [], view: nil,
            fairness: nil, maximumStates: 1_000_000,
            { try ClosingDeli.Machine.initialMachines() }
        )
    }
    thread.stackSize = 1024 * 1024 * 1024
    thread.start()
    while !thread.isFinished { Thread.sleep(forTimeInterval: 0.05) }
}

@Test func checkClosingTime() async throws {
    let report = try await SwiftTLATesting._checkModel(
        named: "ClosingDeli", failing: [], maximumStates: 1_000_000,
        location: SourceLocation(fileID: #fileID, filePath: #filePath, line: #line, column: #column), gateRecorded: ClosingDeli._swiftTLAGateRecorded,
        checking: {
            await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
                runClosingCheck()
            }
        },
        recovering: { nil }, tracing: { nil }
    )
    print("BEGIN closing\n" + report.description + "\nEND closing")
}
