#if os(macOS)
import SwiftTLA
import SwiftTLABuildChecks
import TicketBooking
import XCTest

final class TicketOfficeBuildCheckTests: XCTestCase {
    func testBuildAndNativeCheckAgreeOnTicketOfficeSelection() throws {
        for reserveFirst in [false, true] {
            let scenario = TicketOffice.Machine.ValidationScenario.run("ticket-office",
                configuration: .init(reserveFirst: reserveFirst), checking: [.oneSeat], deadlock: nil)
            let request = try BuildCheckRequest(name: "oneSeat", scenario: scenario, maximumStates: 32, timeoutSeconds: 15)
            let native = try scenario.checkReport(maximumStates: 32, stateComparison: .exact)
            let result = try BuildCheck.run(request: request, scenario: scenario,
                origin: .init(runID: "ticket-office-xctest", toolVersions: ["suite": "TicketOfficeBuildCheckTests"]))
            let receipt = result.receipt
            XCTAssertEqual(receipt.properties["oneSeat"]?.expected, .satisfied)
            XCTAssertEqual(receipt.properties["oneSeat"]?.observed, native.propertyResults[.oneSeat]?.observed)
            XCTAssertEqual(receipt.scope.comparison, .exact)
            XCTAssertEqual(receipt.scope.identity, .fullSnapshot)
            let decision = result.decision(policy: .strict)
            if reserveFirst {
                XCTAssertEqual(receipt.properties["oneSeat"]?.observed, .satisfied)
                XCTAssertEqual(receipt.scope.stop, .exhausted)
                XCTAssertEqual(decision.severity, .success)
            } else {
                XCTAssertEqual(receipt.properties["oneSeat"]?.observed, .violated)
                XCTAssertEqual(receipt.scope.stop, .counterexample)
                XCTAssertEqual(decision.severity, .error)
                let witness = try XCTUnwrap(receipt.counterexample)
                XCTAssertTrue(witness.publicSendReplay)
                let actions = witness.steps.compactMap(\.action)
                XCTAssertEqual(actions.count, 4)
                XCTAssertTrue(actions.prefix(2).allSatisfy { $0.hasPrefix("begin(") })
                XCTAssertTrue(actions.suffix(2).allSatisfy { $0.hasPrefix("approve(") })
                let diagnostic = try XCTUnwrap(decision.diagnostics.first)
                let location = try XCTUnwrap(diagnostic.location)
                XCTAssertTrue(location.file.hasSuffix("TicketOffice.swift"))
                XCTAssertGreaterThan(location.line, 0)
                XCTAssertTrue(diagnostic.xcodeDescription.contains("TicketOffice.swift:\(location.line):\(location.column): error:"))
            }
        }
    }
}
#endif
