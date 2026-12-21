import Foundation
import Testing
import UpstreamParity
import SwiftTLAGateCore
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLACompilerSupport
@testable import SwiftTLAModelExpansion

struct DependentRecordSetTests {
    @Test("Dependent record sets preserve parameters, nested bindings, and nominal fields")
    func generatedDomains() throws {
        typealias Run = CheckRequest<DependentRecordSetModel.Machine>
        let scenarios = [
            Run("zero", label: "Zero", configuration: .init(maximum: 0), checking: []),
            Run("four", label: "Four", configuration: .init(maximum: 4), checking: []),
        ]
        #expect(scenarios.count == 2)
        for (scenario, maximum) in zip(scenarios, [0, 4]) {
            let expected = Set((0...maximum).flatMap { first in
                (0...first).compactMap { second in
                    first + second <= maximum
                        ? [first, second] : nil
                }
            })
            let machines = try scenario.initialMachines()
            #expect(Set(machines.map { [$0.state.pair.first, $0.state.pair.second] }) == expected)
            for var machine in machines {
                let before = machine.state
                try machine.send(.stay)
                #expect(machine.state == before)
            }
            let graph = try scenario.explore(maximumStates: 100)
            #expect(graph.transitions.count == expected.count)
            let bundle = try checkedScenario(scenario, in: "DependentRecordSetFixtures.swift").tlaBundle
            #expect(bundle.tla.contains("UNION"))
            #expect(bundle.tla.contains("first |->"))
            #expect(bundle.tla.contains("second |->"))
        }
    }

    @Test("A qualified record constructor must name its actual owner")
    func rejectsAnotherRecordOwner() throws {
        let source = try String(contentsOf: testSourceFile("DependentRecordSetFixtures.swift"), encoding: .utf8)
        let foreign = source.replacingOccurrences(of: "DependentRecordSetModel.Pair(", with: "OtherModel.Pair(")
        let result = Gate.check(source: foreign, file: "Foreign.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("OtherModel") })
        #expect(throws: SourceParseDiagnostic.self) {
            try CompiledModel(source: foreign, declarationNamed: "DependentRecordSetModel")
        }
    }

    @Test("Set flattening retains empty and duplicate set semantics")
    func flattenedValues() throws {
        // UNION { 0..value : value \in low..high }
        func flattened(_ low: Int, _ high: Int) -> StateExpr {
            .unionAll(.setMap(.integerRange(.int(0), .variable("value")), "value", .integerRange(.int(low), .int(high))))
        }
        #expect(try compiledValue(flattened(1, 0)) == .set([]))
        #expect(try compiledValue(flattened(0, 3)) == .set([.int(0), .int(1), .int(2), .int(3)]))
    }
}
