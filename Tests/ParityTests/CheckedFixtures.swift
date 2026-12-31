import Foundation
import SwiftTLA
import SwiftTLAGateCore
@testable import UpstreamParity

/// Test-only declarations have no installed port registration. Use the same
/// checked reader and take the configuration and selection from the scenario.
func checkedFixture<Machine: StateMachine>(_ scenario: CheckRequest<Machine>, in file: String,
    directory: String = "Tests/ParityTests") throws -> any GraphSpecification {
    let source = projectURL(directory + "/" + file)
    let result = try Gate.check(source: String(contentsOf: source, encoding: .utf8), file: source.path)
    return try CheckedGraphSpecification(result: result, identity: .init(value: scenario.compilationIdentity), scenario: scenario)
}

func checkedFixture<Machine: GeneratedModelMachine>(_ machine: Machine.Type, in file: String,
    directory: String = "Tests/ParityTests") throws -> any GraphSpecification
where Machine.Configuration == EmptyModelConfiguration {
    let scenario = CheckRequest<Machine>("Fixture", checking: Set(Machine.Property.allCases), deadlock: Machine.checksDeadlock ? .satisfied : nil)
    return try checkedFixture(scenario, in: file, directory: directory)
}
