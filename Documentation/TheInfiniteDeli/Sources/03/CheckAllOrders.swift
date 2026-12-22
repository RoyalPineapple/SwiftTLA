import Foundation
import SwiftTLATesting
import Testing

// Run the inventory check on a dedicated thread with room for the debug build on macOS.
private func runInventoryCheck() {
    let thread = Thread {
        SwiftTLATesting._runCheckInChild(
            named: "Deli", claims: [], failing: [], view: nil,
            fairness: nil, maximumStates: 1_600_000,
            { try Deli.Machine.initialMachines() }
        )
    }
    thread.stackSize = 1024 * 1024 * 1024
    thread.start()
    while !thread.isFinished { Thread.sleep(forTimeInterval: 0.05) }
}

@Test func checkAllOrders() async throws {
    let report = try await SwiftTLATesting._checkModel(
        named: "Deli", failing: [], maximumStates: 1_600_000,
        location: SourceLocation(fileID: #fileID, filePath: #filePath, line: #line, column: #column), gateRecorded: Deli._swiftTLAGateRecorded,
        checking: {
            await #expect(processExitsWith: .failure, observing: [\.standardOutputContent, \.standardErrorContent]) {
                runInventoryCheck()
            }
        },
        recovering: { nil }, tracing: { nil }
    )
    #expect(report.claims["twentyServed"] == .reached)
    print("BEGIN combined\n" + report.description + "\nEND combined")
}
