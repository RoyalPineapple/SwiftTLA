import Testing
import SwiftTLA

/// An authored `[String: Int]` variable is the generated machine's storage: generated code reads and writes the
/// author's dictionary and converts nothing.
@Suite("String-keyed state storage")
struct StringKeyedStateStorageTests {
    @Test("Generated code computes with the authored dictionary")
    func noConversion() throws {
        let members = try generatedMemberSources(of: "StringKeyedStateStorageModel", in: "StringKeyedStateStorageFixtures.swift")
        #expect(!members.isEmpty)
        for (name, source) in members {
            #expect(!source.contains("checkedProjection"), "\(name) converts the authored dictionary")
            #expect(!source.contains("_projected"), "\(name) declares a projection of state")
        }
    }

    private typealias Model = StringKeyedStateStorageModel

    private func values(_ first: Int, _ second: Int, rounds: Int) -> Model.State {
        Model.State(values: ["a": first, "b": second], rounds: rounds)
    }

    @Test("Successors, invariant verdicts and action constraint verdicts follow the specification")
    func behaviourFollowsTheSpecification() throws {
        let initial = try Model.Machine.makeMachine()
        var context = CheckingContext(registers: try initial.initialCheckingRegisters())
        #expect(initial.state == values(0, 1, rounds: 0))

        // Hand-derived: shift sets first to second + 1 while first <= second and rounds < 3; reset sets it back to 0.
        let expected = [
            values(0, 1, rounds: 0), values(2, 1, rounds: 1), values(0, 1, rounds: 1), values(2, 1, rounds: 2),
            values(0, 1, rounds: 2), values(2, 1, rounds: 3), values(0, 1, rounds: 3),
        ]
        var reached = [initial]
        var index = 0
        while index < reached.count {
            let machine = reached[index]
            index += 1
            #expect(try machine.violatedInvariants(atLevel: 0).isEmpty)
            for action in Model.Action.allCases {
                for successor in try machine.successors(for: action) {
                    #expect(try machine.satisfiesActionConstraint(to: successor, checking: &context))
                    if !reached.contains(where: { $0.state == successor.state }) { reached.append(successor) }
                }
            }
        }
        #expect(reached.map(\.state) == expected)

        let shifted = try #require(try initial.successors(for: .shift).first)
        #expect(try initial.successors(for: .reset).isEmpty)
        #expect(try shifted.successors(for: .shift).isEmpty)
        #expect(try shifted.successors(for: .reset).map(\.state) == [values(0, 1, rounds: 1)])
        #expect(try !initial.satisfiesActionConstraint(to: initial, checking: &context))
    }
}
