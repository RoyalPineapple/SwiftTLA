#if os(macOS)
import Foundation
import SwiftTLA
import SwiftTLABuildChecks
import TicketBooking
import XCTest

final class TicketOfficeBuildCheckTests: XCTestCase {
    /// The receipt as a build tool reads it, from the JSON that the command prints.
    private struct Evidence: Decodable {
        struct Observation: Decodable {
            let expected: ValidationExpectation
            let observed: ValidationExpectation?
        }

        struct Scope: Decodable {
            let comparison: NativeStateComparison
            let identity: NativeSearchIdentity
            let stop: String
        }

        struct Step: Decodable { let action: String? }

        struct Witness: Decodable {
            let steps: [Step]
            let publicSendReplay: Bool
        }

        let properties: [String: Observation]
        let scope: Scope
        let counterexample: Witness?
    }

    func testBuildAndNativeCheckAgreeOnTicketOfficeSelection() throws {
        for reserveFirst in [false, true] {
            let scenario = TicketOffice.Machine.ValidationScenario.run("ticket-office",
                configuration: .init(reserveFirst: reserveFirst), checking: [.oneSeat], deadlock: nil)
            let request = try BuildCheckRequest(name: "oneSeat", scenario: scenario, maximumStates: 32, timeoutSeconds: 15)
            let native = try scenario.checkReport(maximumStates: 32, stateComparison: .exact)
            let result = try BuildCheck.run(request: request, scenario: scenario,
                origin: .init(runID: "ticket-office-xctest", toolVersions: ["suite": "TicketOfficeBuildCheckTests"]))
            let receipt = try JSONDecoder().decode(Evidence.self, from: JSONEncoder().encode(result.receipt))
            XCTAssertEqual(receipt.properties["oneSeat"]?.expected, .satisfied)
            XCTAssertEqual(receipt.properties["oneSeat"]?.observed, native.propertyResults[.oneSeat]?.observed)
            XCTAssertEqual(receipt.scope.comparison, .exact)
            XCTAssertEqual(receipt.scope.identity, .fullSnapshot)
            let decision = result.decision(policy: .strict)
            if reserveFirst {
                XCTAssertEqual(receipt.properties["oneSeat"]?.observed, .satisfied)
                XCTAssertEqual(receipt.scope.stop, "exhausted")
                XCTAssertEqual(decision.severity, .success)
            } else {
                XCTAssertEqual(receipt.properties["oneSeat"]?.observed, .violated)
                XCTAssertEqual(receipt.scope.stop, "counterexample")
                XCTAssertEqual(decision.severity, .error)
                let witness = try XCTUnwrap(receipt.counterexample)
                XCTAssertTrue(witness.publicSendReplay)
                let actions = witness.steps.compactMap(\.action)
                XCTAssertEqual(actions.count, 4)
                XCTAssertTrue(actions.prefix(2).allSatisfy { $0.hasPrefix("begin(") })
                XCTAssertTrue(actions.suffix(2).allSatisfy { $0.hasPrefix("approve(") })
                let diagnostic = try XCTUnwrap(decision.diagnostics.first)
                let located = #"TicketOffice\.swift:[1-9][0-9]*:[1-9][0-9]*: error: "#
                XCTAssertNotNil(diagnostic.xcodeDescription.range(of: located, options: .regularExpression))
            }
        }
    }
}
#endif
