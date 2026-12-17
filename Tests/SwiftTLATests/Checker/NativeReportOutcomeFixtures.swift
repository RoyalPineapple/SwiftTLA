import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct NativeReportOutcomeModel {
    @TLADomain(Set<Bool>([false, true])) package let allowsRun: Bool
    @TLADomain(IntRange(0, through: 1)) package let safeThrough: Int
    @TLADomain(IntRange(0, through: 1)) package let stepDivisor: Int

    var value: Int = 0

    @Assumption var validRun: Bool { allowsRun }

    @Action("advance") mutating func advance() throws {
        try require(value == 0)
        value = 1 / stepDivisor
    }

    @Invariant("WithinLimit") var withinLimit: Bool { value <= safeThrough }
    @Invariant("Nonnegative") var nonnegative: Bool { value >= 0 }
    @Invariant("StillAtStart") var isAtStart: Bool { value == 0 }
}

struct NativeReportOutcomeScenario: ModelValidationScenario {
    typealias Machine = NativeReportOutcomeModel.Machine
    typealias Property = Machine.Property

    enum InfrastructureFailure: Error { case postconditionServiceUnavailable }

    var allowsRun = true
    var safeThrough = 1
    var stepDivisor = 1
    var requiredLevel = 2
    var expectedInvariant: ValidationExpectation = .satisfied
    var expectedPostcondition: ValidationExpectation = .satisfied
    var interruptsPostcondition = false
    var omitsPostconditionVerdict = false

    let name = "outcomeDistinction"
    let displayName = "Outcome distinction"
    let compilationIdentity = ""
    let behavior = ModelBehavior.initialAndNext
    let checking = ModelChecks<Property>(properties: [.WithinLimit, .Nonnegative], checkDeadlock: false)
    let deadlockExpectation: ValidationExpectation? = nil
    let postconditionName: String? = "RequiredDiscoveryLevel"
    var postconditionExpectation: ValidationExpectation? { expectedPostcondition }
    var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }
    var expectations: [Property: ValidationExpectation] {
        [.WithinLimit: expectedInvariant, .Nonnegative: .satisfied]
    }

    func initialMachines() throws -> [Machine] {
        [try Machine.makeMachine(configuration: .init(allowsRun: allowsRun, safeThrough: safeThrough, stepDivisor: stepDivisor))]
    }

    func postconditionSatisfied(after summary: MachineValidationSummary<Property>) throws -> Bool? {
        if interruptsPostcondition { throw InfrastructureFailure.postconditionServiceUnavailable }
        return omitsPostconditionVerdict ? nil : summary.maximumLevel == requiredLevel
    }
}
