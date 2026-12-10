import Foundation
import Testing
import SwiftParser
import SwiftSyntax
import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

/// An authored `FormalDictionary` variable is projected to the dictionary generated code computes with.
/// One evaluation of one snapshot projects it at most once, however often the evaluation reads it.
@Suite("State projection per evaluation")
struct StateProjectionPerEvaluationTests {
    private static let nativeValues = "SwiftTLA._NativeDictionary<_SetIdentity0, _SetIdentity1>"

    /// The hand-written lazy local that holds `values` projected from `snapshot`.
    private static func projection(named name: String, of snapshot: String) -> String {
        """
        var \(name)Value: \(nativeValues)?
        func \(name)() throws -> \(nativeValues) {
            if let value = \(name)Value { return value }
            let value = (try SwiftTLA._NativeMachineOperations.checkedProjection(\(snapshot).state.values) as \(nativeValues))
            \(name)Value = value
            return value
        }
        """
    }

    private func generatedFunctions() throws -> [String: String] {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("StateProjectionPerEvaluationFixtures.swift")
        let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "ProjectedStatePerEvaluationModel" })
        var emitter = NativeSwiftEmitter(model: try TLASpecVerifier.parseAndVerify(declaration))
        var functions: [String: String] = [:]
        for member in try emitter.machineMembers() {
            guard let function = member.as(FunctionDeclSyntax.self) else { continue }
            functions[function.name.text, default: ""] += function.description
        }
        return functions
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
            #expect(occurrences(of: "checkedProjection(", in: body) == 1, "\(name) projects once")
            #expect(occurrences(of: "(try _projectedState0())", in: body) == count, "\(name) reads through the projection")
        }
    }

    @Test("A transition predicate keeps one projection for the state and another for the next state")
    func transitionPredicateProjectsEachSnapshot() throws {
        let body = try #require(try generatedFunctions()["_actionConstraintHolds"])
        #expect(body.contains(Self.projection(named: "_projectedState0", of: "state")))
        #expect(body.contains(Self.projection(named: "_projectedNextState0", of: "nextState")))
        #expect(occurrences(of: "checkedProjection(", in: body) == 2)
        #expect(occurrences(of: "(try _projectedState0())", in: body) == 3)
        #expect(occurrences(of: "(try _projectedNextState0())", in: body) == 2)
    }

    @Test("Compiling the model twice gives the same projections")
    func projectionsAreDeterministic() throws {
        #expect(try generatedFunctions() == generatedFunctions())
    }

    private typealias Model = ProjectedStatePerEvaluationModel

    private func values(_ first: Int, _ second: Int, rounds: Int) -> Model.State {
        Model.State(values: [.first: first, .second: second], rounds: rounds)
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
