import Foundation
import SwiftTLA
import SwiftTLAGateCore
@testable import UpstreamParity

private func checkedFixture(_ file: String) throws -> Gate.Result {
    let source = testSourceFile(file)
    return try Gate.check(source: String(contentsOf: source, encoding: .utf8), file: source.path)
}

func checkedAssumptions(_ scenario: any AssumptionValidationScenario, in file: String) throws -> any GraphSpecification {
    try CheckedGraphSpecification(result: checkedFixture(file), identity: .init(value: scenario.compilationIdentity), assumptions: scenario)
}

func checkedScenario<Scenario: ModelValidationScenario>(
    _ scenario: Scenario, in file: String
) throws -> any GraphSpecification {
    try CheckedGraphSpecification(result: checkedFixture(file), identity: .init(value: scenario.compilationIdentity), scenario: scenario)
}

func checkedPublicActions<Machine: StateMachine>(
    _ machine: Machine.Type, in file: String, contracts: [FormalPublicActionContract]
) throws -> any GraphSpecification {
    try CheckedGraphSpecification(result: checkedFixture(file), declaration: machine._modelDeclarationName,
        selection: [], deadlock: false, validation: ("publicActions", .init(value: machine._compilationIdentity)),
        nativeStart: { contracts.first?.start }, interactions: contracts)
}
