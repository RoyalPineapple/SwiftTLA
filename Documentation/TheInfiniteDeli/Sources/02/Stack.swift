import Foundation
import SwiftTLATesting
import Testing

// Run the five-ticket check on a dedicated thread with room for the debug build on macOS.
private func runBuzzerCheck() {
    let thread = Thread {
        SwiftTLATesting._runCheckInChild(
            named: "Deli", claims: [], failing: [], view: nil,
            fairness: nil, maximumStates: 1_000_000,
            { try Deli.Machine.initialMachines() }
        )
    }
    thread.stackSize = 1024 * 1024 * 1024
    thread.start()
    while !thread.isFinished { Thread.sleep(forTimeInterval: 0.05) }
}

@Test func checkAllBuzzers() async throws {
    let report = try await SwiftTLATesting._checkModel(
        named: "Deli", failing: [], maximumStates: 1_000_000,
        location: SourceLocation(fileID: #fileID, filePath: #filePath, line: #line, column: #column), gateRecorded: Deli._swiftTLAGateRecorded,
        checking: {
            await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
                runBuzzerCheck()
            }
        },
        recovering: { nil }, tracing: { nil }
    )
    #expect(report.claims["bothWaiting"] == .reached)
    print("BEGIN deli\n" + report.description + "\nEND deli")
}
