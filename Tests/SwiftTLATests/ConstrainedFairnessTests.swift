import SwiftTLA
import Testing

struct ConstrainedFairnessTests {
    @Test("State invariance checks the initial state even when no fair behavior survives")
    func checksFalseInitialState() throws {
        let machine = try ConstrainedFairIncrement.Machine.makeMachine()
        let report = try machine.checkReport(properties: [.negative], checkDeadlock: false, maximumStates: 10)
        #expect(report.propertyResults[.negative]?.observed == .violated)
        #expect(report.selectionSummary == .failed)
    }

    @Test("An empty fair population cannot meet an eventuality requirement")
    func doesNotCreditEmptyFairPopulation() throws {
        let machine = try ConstrainedFairIncrement.Machine.makeMachine()
        let report = try machine.checkReport(properties: [.eventuallyHundred], checkDeadlock: false, maximumStates: 10)
        #expect(report.propertyResults[.eventuallyHundred]?.observed != .satisfied)
        #expect(report.selectionSummary == .undetermined)
    }
}
