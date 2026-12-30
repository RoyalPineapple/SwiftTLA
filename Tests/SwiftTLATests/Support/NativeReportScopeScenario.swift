import SwiftTLA

struct NativeReportScopeScenario: ModelValidationScenario {
    typealias Machine = SearchAgreementLimitBeforeViolation
    typealias Property = Machine.Property

    enum Failure: Error { case fairnessUnavailable }

    let name = "customScenario"
    let displayName = "Custom scenario"
    let compilationIdentity = ""
    let behavior = ModelBehavior.specification
    let checking = ModelChecks<Property>(properties: [.BelowTwo], checkDeadlock: false)
    let expectations: [Property: ValidationExpectation] = [.BelowTwo: .satisfied]
    let deadlockExpectation: ValidationExpectation? = nil
    // The scenario advertises VIEW metadata but delegates to the default full-snapshot traversal.
    let usesView = true
    let selectedViewOperator: String? = "UnappliedView"
    var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }

    func initialMachines() throws -> [Machine] { [try Machine(configuredWith: .init())] }

    func fairnessConditions(on machine: Machine) throws -> [MachineFairnessCondition<Machine.Identity, Machine.Action>] {
        throw Failure.fairnessUnavailable
    }
}
