import ModelRunSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct FunctionSpaceMembershipTests {
    @Test("parameter-bound function domains retain every total assignment")
    func configuredDomains() throws {
        let scenarios = try ConfiguredFunctionDomainModel.scenarios()
        let expected: [Set<[Int: Int]>] = [[[:]], [[0: 0, 1: 0], [0: 0, 1: 1], [0: 1, 1: 0], [0: 1, 1: 1]]]
        #expect(scenarios.count == expected.count)
        for (scenario, assignments) in zip(scenarios, expected) {
            let machines = try scenario.initialMachines()
            #expect(Set(machines.map { $0.values }) == assignments)
            for machine in machines {
                #expect(try machine.successors().first?.machine.values == machine.values)
            }
            let bundle = try checkedScenario(scenario, in: "FunctionSpaceMembershipFixtures.swift").tlaBundle
            #expect(bundle.tla.contains("size"))
            #expect(bundle.tla.contains("->"))
        }
    }

    @Test("function mappings retain configured domains and lexical keys")
    func configuredMappings() throws {
        let scenarios = try ConfiguredFunctionMappingModel.scenarios()
        let expected: [[Int: Int]] = [[:], [0: 2, 1: 3]]
        #expect(scenarios.count == expected.count)
        for (scenario, values) in zip(scenarios, expected) {
            let machines = try scenario.initialMachines()
            #expect(machines.count == 1)
            let machine = try #require(machines.first)
            #expect(machine.values == values)
            #expect(machine.constants == values.mapValues { _ in -1 })
            let successor = try #require(try machine.successors().first)
            #expect(successor.machine.values == values)
            #expect(successor.machine.constants == machine.constants)
            #expect(try checkedScenario(scenario, in: "FunctionSpaceMembershipFixtures.swift").tlaBundle.tla.contains("|->"))
        }
    }

    @Test("dictionary projections validate keys, values, and formal identity")
    func validatesDictionaryBoundary() throws {
        let value: [Int: Int] = [0: 1, 1: 0]
        #expect([Int: Int](formalValue: value.tlaValue) == value)
        #expect([Int: Int](formalValue: .function([.string("bad"): .int(1)])) == nil)
        #expect([Int: Int](formalValue: .function([.int(0): .bool(true)])) == nil)
        #expect([Int: Int](formalValue: .int(0)) == nil)
        let colliding: [CollidingFunctionKey: Int] = [.first: 0, .second: 1]
        #expect(colliding.sourceIssue != nil)
    }

    @Test("Generated membership accepts a member of a function space")
    func generatedMembershipAccepts() throws {
        var machine = try FunctionSpaceMembershipModel(configuredWith: .init())
        try machine.send(.accepted)
        #expect(machine.result)
    }
}

// A division by zero in the author's method stops the program, as it does in the app.
#if os(macOS) || os(Linux)
extension FunctionSpaceMembershipTests {
    @Test("a function-space candidate that divides by zero stops the process")
    func generatedMembershipPreservesFailure() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try FunctionSpaceMembershipModel(configuredWith: .init())
            try atTrap { try machine.send(.candidateFailure) }
        })
    }
}
#endif
