import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct ScheduledActionIdentityTests {
    @Test("A repeated write keeps both binders, and the copy reads the second one")
    func repeatedWrites() throws {
        let lowered = try Pipeline.lower(model(firstTarget: "x"))
        let program = try Pipeline.typedIR(lowered, types: SourceTypeResolver())
        let expected = """
            action advance
              parameter p1 in setLiteral(1, 2)
                write 1 b1 -> x, arm 0 = 1
                  write 2 b2 -> x, arm 0 = 1
                    write 3 b3 -> y, arm 0 = b2
                      write 4 b4 -> x, arm 0 = add(b3, p1)
                        write 5 b5 -> z, arm 0 = 0
                          commit x = b4
                          commit y = b3
                          commit z = b5
            """
        let untyped = try #require(lowered.semantics.behavior.actions.first)
        #expect(actionDump(untyped, layout: lowered.layout) == expected)
        let sealed = try #require(program.behavior.actions.first)
        #expect(actionDump(sealed, layout: program.layout) == expected)

        // Redirect only the copy to the first binder. Both hold 1, so final values cannot show the difference.
        var binders: [BinderID] = []
        var copies: [IRExpr] = []
        _ = sealed.body.traverse(scope: .init(.action(sealed.id)), mode: .read, observe: { node, _ in
            if case .actionBinder(let binder) = node { binders.append(binder) }
        }) { expression, _, role in
            if case .value = role, case .boundValue = expression.operation { copies.append(expression) }
            return expression
        }
        let first = try #require(binders.first)
        let copy = try #require(copies.first)
        #expect(copies.count == 1)
        let stale = sealed.body.map {
            $0.hasSameOccurrence(as: copy) ? .init(operation: .boundValue(first), resultType: .int, children: []) : $0
        }
        #expect(actionDump(name: "advance", bindings: sealed.bindings, body: stale, layout: program.layout)
            == expected.replacingOccurrences(of: "-> y, arm 0 = b2", with: "-> y, arm 0 = b1"))
    }

    @Test("Moving the overwritten first write to another field is visible although every commit stays equal")
    func firstTarget() throws {
        let program = try compile(model(firstTarget: "z"))
        let action = try #require(program.behavior.actions.first)
        #expect(actionDump(action, layout: program.layout) == """
            action advance
              parameter p1 in setLiteral(1, 2)
                write 1 b1 -> z, arm 0 = 1
                  write 2 b2 -> x, arm 0 = 1
                    write 3 b3 -> y, arm 0 = b2
                      write 4 b4 -> x, arm 0 = add(b3, p1)
                        write 5 b5 -> z, arm 0 = 0
                          commit x = b4
                          commit y = b3
                          commit z = b5
            """)
    }

    @Test("Renaming the parameter and renumbering every binder leave the action's text unchanged")
    func renamedBinders() throws {
        let original = try compile(model(firstTarget: "x"))
        var renamedModel = model(firstTarget: "x", parameter: "amount")
        renamedModel.sourceAtomicSteps.insert(scheduledStep("earlier", [assigning("x", .int(3)), assigning("y", .int(4))]), at: 0)
        let renamed = try compile(renamedModel)
        let before = try #require(original.behavior.actions.first { $0.declaration.name == "advance" })
        let after = try #require(renamed.behavior.actions.first { $0.declaration.name == "advance" })
        try #require(before.bindings.map(\.sourceName) == ["delta"] && after.bindings.map(\.sourceName) == ["amount"])
        try #require(before.bindings.map(\.binder) != after.bindings.map(\.binder))
        #expect(actionDump(before, layout: original.layout) == actionDump(after, layout: renamed.layout))
    }

    @Test("A write before a choice belongs to no alternative, and each alternative reads the shared binder")
    func sharedPrefix() throws {
        let program = try compile(scheduledModel(fields: ["x", "y", "divisor"], steps: [scheduledStep("pick", [
            assigning("x", .integerDivide(.int(10), .variable("divisor"))),
            .either([assigning("y", .variable("x"))], [assigning("y", .int(5))])
        ])]))
        let action = try #require(program.behavior.actions.first)
        #expect(actionDump(action, layout: program.layout) == """
            action pick
              write 1 b1 -> x, shared prefix = integerDivide(10, state.divisor)
                either
                  write 2 b2 -> y, arm 0 = b1
                    commit x = b1
                    commit y = b2
                    keep divisor
                or
                  write 2 b3 -> y, arm 1 = 5
                    commit x = b1
                    commit y = b3
                    keep divisor
            """)
    }

    @Test("A nested choice has its own arms and leaves the outer sibling's arm unchanged")
    func nestedSibling() throws {
        let program = try compile(scheduledModel(fields: ["x", "y"], steps: [scheduledStep("pick", [
            .either([assigning("x", .int(1)), .either([assigning("y", .variable("x"))], [assigning("y", .int(2))])], [assigning("y", .int(3))])
        ])]))
        let action = try #require(program.behavior.actions.first)
        #expect(actionDump(action, layout: program.layout) == """
            action pick
              either
                write 1 b1 -> x, arm 0 = 1
                  either
                    write 2 b2 -> y, arm 2 = b1
                      commit x = b1
                      commit y = b2
                  or
                    write 2 b3 -> y, arm 3 = 2
                      commit x = b1
                      commit y = b3
              or
                write 1 b4 -> y, arm 1 = 3
                  commit y = b4
                  keep x
            """)
    }

    @Test("A read of the sibling alternative's binder is reported as out of scope in the action's text")
    func siblingRead() throws {
        let program = try compile(alternativeReads)
        let (original, foreign) = try siblingScopeRead(in: program.behavior)
        let action = try #require(program.behavior.actions.first)
        let redirected = action.body.map { $0.hasSameOccurrence(as: original) ? foreign : $0 }
        #expect(actionDump(name: "pick", bindings: [], body: redirected, layout: program.layout) == """
            action pick
              either
                write 1 b1 -> x, arm 0 = 1
                  write 2 b2 -> y, arm 0 = b1
                    commit x = b1
                    commit y = b2
              or
                write 1 b3 -> x, arm 1 = 2
                  write 2 b4 -> y, arm 1 = out-of-scope b1
                    commit x = b3
                    commit y = b4
            """)
    }

    private func compile(_ model: TLASpec) throws -> IRProgram {
        try Pipeline.typedIR(Pipeline.lower(model), types: SourceTypeResolver())
    }

    /// z is overwritten last, so the first target cannot change a final value.
    private func model(firstTarget: String, parameter: String = "delta") -> TLASpec {
        scheduledModel(fields: ["x", "y", "z"], steps: [scheduledStep("advance",
            bindings: [.init(name: parameter, values: [.int(1), .int(2)])], [
                assigning(firstTarget, .int(1)), assigning("x", .int(1)), assigning("y", .variable("x")),
                assigning("x", .add(.variable("y"), .variable(parameter))), assigning("z", .int(0))
            ])])
    }
}
