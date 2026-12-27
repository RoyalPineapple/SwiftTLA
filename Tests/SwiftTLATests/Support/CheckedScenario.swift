import Foundation
import SwiftTLA
import SwiftTLAGateCore
@testable import UpstreamParity

func checkedFixture(_ file: String, importing files: [String] = []) throws -> Gate.Result {
    let inputs = try ([file] + files).map { path in
        let source = testSourceFile(path)
        return (source.path, try String(contentsOf: source, encoding: .utf8))
    }
    return Gate.check(sources: inputs)
}

func checkedAssumptions(_ scenario: any AssumptionValidationScenario, in file: String) throws -> any GraphSpecification {
    try CheckedGraphSpecification(result: checkedFixture(file), identity: .init(value: scenario.compilationIdentity), assumptions: scenario)
}

func checkedScenario<Scenario: ModelValidationScenario>(
    _ scenario: Scenario, in file: String, importing files: [String] = [], captureFailures: Bool = true
) throws -> any GraphSpecification {
    try CheckedGraphSpecification(result: checkedFixture(file, importing: files),
        identity: .init(value: scenario.compilationIdentity), scenario: scenario,
                                  captureFailures: captureFailures)
}

func checkedPublicActions<Machine: StateMachine>(
    _ machine: Machine.Type, in file: String, contracts: [FormalPublicActionContract]
) throws -> any GraphSpecification {
    try CheckedGraphSpecification(result: checkedFixture(file), declaration: machine._modelDeclarationName,
        selection: [], deadlock: false, validation: ("publicActions", .init(value: machine._compilationIdentity)),
        nativeStart: { contracts.first?.start }, interactions: contracts)
}
