@testable import SwiftTLA
@testable import SwiftTLACompiler

/// Two parsed models built by hand, in the form the syntax front end gives the combining pass.
///
/// The asker asks and counts answers. The helper serves at most `limit` requests and replies to each.
/// `request()` and `reply()` are meant to be wired. `log()` and `note(count:)` are not.
enum PairedMachineFixture {
    static let askerQueue = "$swiftTLA.queue.asker"
    static let helperQueue = "$swiftTLA.queue.helper"

    static func effect(_ signature: String, _ arguments: [TransitionEffectOperand] = []) -> AlgorithmStatementModel {
        TransitionEffectCall(signature, arguments: arguments).append
    }

    static func step(_ label: String, _ statements: [AlgorithmStatementModel], bindings: [ActionBinding] = []) -> AtomicStep {
        AtomicStep(model: .init(label: .init(name: label), statements: statements), bindings: bindings)
    }

    static func model(_ name: String, variables: [(String, StateExpr)], steps: [AtomicStep]) -> TLASpec {
        var model = TLASpec(name: name, variables: variables.map {
            NamedVar(name: $0.0, initialization: .expression($0.1), origin: .source)
        }, actions: [], invariants: [])
        model.sourceAtomicSteps = steps
        model.observesTransitionEffects = true
        return model
    }

    static var asker: TLASpec {
        model("Asker", variables: [("pending", .bool(false)), ("answers", .int(0))], steps: [
            step("ask", [
                .when(.not(.variable("pending"))),
                .set(target: .root("pending"), value: .bool(true)),
                effect("request()"),
                effect("log()")
            ]),
            step("answered", [
                .when(.variable("pending")),
                .set(target: .root("pending"), value: .bool(false)),
                .set(target: .root("answers"), value: .add(.variable("answers"), .int(1)))
            ])
        ])
    }

    static func helper(limit: Int = 2) -> TLASpec {
        model("Helper", variables: [("served", .int(0))], steps: [
            step("serve", [
                .when(.lessThan(.variable("served"), .int(limit))),
                .set(target: .root("served"), value: .add(.variable("served"), .int(1))),
                effect("reply()")
            ])
        ])
    }

    /// A sender that passes an integer, and a receiver whose action takes one from a finite domain.
    static var counter: TLASpec {
        model("Counter", variables: [("sent", .int(0))], steps: [
            step("send", [
                .when(.lessThan(.variable("sent"), .int(2))),
                .set(target: .root("sent"), value: .add(.variable("sent"), .int(1))),
                effect("note(count:)", [.integer(.variable("sent"))])
            ])
        ])
    }

    static var recorder: TLASpec {
        model("Recorder", variables: [("last", .int(0))], steps: [
            step("record", [.set(target: .root("last"), value: .variable("value"))],
                bindings: [.init(name: "value", values: [.int(0), .int(1)], generatedSwiftType: "Int")])
        ])
    }

    static func pair(wires: [PairedMachines.Wire], capacity: Int = 2, helperLimit: Int = 2) -> PairedMachines {
        PairedMachines(name: "AskAndServe", first: .init(role: "asker", model: asker),
            second: .init(role: "helper", model: helper(limit: helperLimit)), wires: wires, capacity: capacity)
    }

    static let bothWires: [PairedMachines.Wire] = [
        .init(from: .first, effect: "request", action: "serve"),
        .init(from: .second, effect: "reply", action: "answered")
    ]

    /// `Len(queue)`.
    static func length(_ queue: String) -> StateExpr { .tupleLength(.variable(queue)) }

    /// The message at the front of `queue` is `signature`.
    static func isFront(_ queue: String, _ signature: String) -> StateExpr {
        .ifThenElse(.greaterThan(length(queue), .int(0)),
            .equal(.tupleAccess(.tupleHead(.variable(queue)), 1), .value(.string(signature))), .bool(false))
    }

    /// The same request, appended to a queue instead of `$swiftTLA.effects`.
    static func queued(_ signature: String, _ arguments: [TransitionEffectOperand] = [], in queue: String) -> AlgorithmStatementModel {
        effect(signature, arguments).substitutingVariable(TransitionEffectOperand.root, with: .variable(queue),
            assignmentTargets: .replaceWhenVariable)
    }

    /// The wait that a step ends with when it adds to `queue`.
    static func fits(_ queue: String, capacity: Int = 2) -> AlgorithmStatementModel {
        .when(.or(.equal(.variable("__queueStart"), .int(0)), .lessOrEqual(length(queue), .int(capacity))),
            observesQueueCapacity: true)
    }
}
