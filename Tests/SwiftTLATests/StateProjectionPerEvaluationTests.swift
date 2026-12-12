import Testing
import SwiftTLA

/// An authored `[String: Int]` variable, whose Swift string keys differ from the formal strings generated code computes with, is projected.
/// One evaluation of one snapshot projects it at most once, however often the evaluation reads it.
@Suite("State projection per evaluation")
struct StateProjectionPerEvaluationTests {
    private static let nativeValues = "[SwiftTLA._NativeString: SwiftTLA.TLAValue.IntegerLiteralType]"
    private static let keyConversion = "SwiftTLA._NativeMachineOperations.formalStringKeyedDictionary("

    /// The hand-written lazy local that holds `values` projected from `snapshot`.
    private static func projection(named name: String, of snapshot: String) -> String {
        """
        var \(name)Value: \(nativeValues)?
        func \(name)() throws -> \(nativeValues) {
            if let value = \(name)Value { return value }
            let value = (try \(keyConversion)\(snapshot).state.values))
            \(name)Value = value
            return value
        }
        """
    }

    private func generatedFunctions() throws -> [String: String] {
        try generatedMemberSources(of: "ProjectedStatePerEvaluationModel", in: "StateProjectionPerEvaluationFixtures.swift")
    }

    private func occurrences(of text: String, in source: String) -> Int {
        source.components(separatedBy: text).count - 1
    }

    @Test("Each invariant and each successor visitor projects the variable once and reads it through the projection")
    func oneProjectionPerEvaluation() throws {
        let functions = try generatedFunctions()
        let projection = Self.projection(named: "_projectedState0", of: "state")
        let reads = ["_invariant0": 3, "_invariant1": 1, "_visitUpdates0": 4, "_visitUpdates1": 3]
        for (name, count) in reads {
            let body = try #require(functions[name], "missing \(name)")
            #expect(body.contains(projection), "\(name) declares the lazy projection")
            #expect(occurrences(of: Self.keyConversion, in: body) == 1, "\(name) projects once")
            #expect(occurrences(of: "(try _projectedState0())", in: body) == count, "\(name) reads through the projection")
        }
    }

    @Test("A transition predicate keeps one projection for the state and another for the next state")
    func transitionPredicateProjectsEachSnapshot() throws {
        let body = try #require(try generatedFunctions()["_actionConstraintHolds"])
        #expect(body.contains(Self.projection(named: "_projectedState0", of: "state")))
        #expect(body.contains(Self.projection(named: "_projectedNextState0", of: "nextState")))
        #expect(occurrences(of: Self.keyConversion, in: body) == 2)
        #expect(occurrences(of: "(try _projectedState0())", in: body) == 3)
        #expect(occurrences(of: "(try _projectedNextState0())", in: body) == 2)
    }

    @Test("Compiling the model twice gives the same projections")
    func projectionsAreDeterministic() throws {
        #expect(try generatedFunctions() == generatedFunctions())
    }

    private typealias Model = ProjectedStatePerEvaluationModel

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
