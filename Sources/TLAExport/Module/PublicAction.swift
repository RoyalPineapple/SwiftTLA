import SwiftTLACheckedModel
import SwiftTLAFormalStrings
import SwiftTLAIntegerEncoding

extension ExportedModule {
    package struct ActionProbe: Sendable {
        package let module: Probe
        package let invariant: String
        package let postcondition: String
    }

    package enum ActionProbeError: Error {
        case unknownCall
        case unsupportedLiteral
        case initialFailure
        case unorderedFailure
    }

    /// Check one public dispatch. The caller has already checked that the
    /// configured action domain includes these arguments.
    package func actionProbe(
        in model: Model, index: Int, action: TLAName, arguments: [Expr],
        start: [TLAName: Expr], target: [TLAName: Expr]?, overflow: (operation: String, operands: [Int])?
    ) throws -> ActionProbe {
        guard checks.initialFailure == nil else { throw ActionProbeError.initialFailure }
        let names = try Names(model)
        guard names.module == identifiers.module, let position = names.actions.firstIndex(of: action),
              model.actions[position].parameters.map(\.type) == arguments.map(\.type),
              target == nil || overflow == nil else { throw ActionProbeError.unknownCall }
        let translate = try Translator(model, names)
        func literal(_ expression: Expr) throws -> TLA {
            func fits(_ value: Expr) -> Bool {
                if case .int(let n) = value.kind { return n.fitsTLCLiteral }
                return value.children.allSatisfy(fits)
            }
            guard translate.words != nil || fits(expression) else { throw ActionProbeError.unsupportedLiteral }
            return try translate.expression(expression, .init()).tla
        }
        func matches(_ state: [TLAName: Expr], next: Bool = false) throws -> TLA {
            var result = TLA.bool(true)
            for name in state.keys.sorted(by: { $0.text < $1.text }) {
                guard let value = state[name], let field = names.fields.firstIndex(of: name),
                      value.type == model.fields[field].type else { throw ActionProbeError.unsupportedLiteral }
                let variable = TLA.name(name)
                result = .infix(.and, result, .infix(.equal, next ? .prime(variable) : variable, try literal(value)))
            }
            return result
        }
        let values = try arguments.map(literal)
        // An action is a relation. An expected state is met when the action can step to it,
        // whatever other states the action can also reach.
        let send = TLA.call(action, values)
        let call = try target.map { TLA.infix(.and, send, try matches($0, next: true)) } ?? send
        let safe = checks.actionSafety[action].map { TLA.call($0, values) } ?? .bool(true)
        let enabled = TLA.prefix(.enabled, call)
        let observation: TLA
        if let overflow {
            guard !checks.unorderedFailures.contains(action) else { throw ActionProbeError.unorderedFailure }
            if let report = checks.actionFailure[action] {
                let wanted = OrderedFailure.overflow(overflow.operation, overflow.operands.map(ConfiguredInteger.word))
                let match = TLA.infix(.equal, .call(report, values), wanted.value)
                // A faulty action that also produces a successor must fail this check.
                observation = .ifThenElse(safe, .bool(false), .infix(.and, match, .prefix(.not, enabled)))
            } else {
                observation = .bool(false)
            }
        } else {
            observation = target == nil ? safe : .ifThenElse(safe, enabled, .bool(false))
        }

        let base = identifiers.module
        var prefix = DeclarationNames.tlaDeclarationStem(base.text + "__Expect\(index)")
        while tla.contains(prefix) || imports.values.contains(where: { $0.identifiers.module.text == prefix }) { prefix += "_" }
        let name = TLAName(known: prefix)
        let sent = TLAName(known: prefix + "Sent")
        let initial = TLAName(known: prefix + "Init"), next = TLAName(known: prefix + "Next")
        let invariant = TLAName(known: prefix + "Outcome"), count = TLAName(known: prefix + "Cardinality")
        let view = TLAName(known: prefix + "View")
        // The view counts each start, and every sent state as one. Cardinality then rules out a second
        // start, and, with a target, requires a step to it. The extra phase makes even a real self-loop
        // distinct from its start.
        let variables = names.fields + names.actions.compactMap { names.replyWitnesses[$0] }
        let distinct = TLA.field(.call(TLAName(known: "TLCGet"), [.string("stats")]), TLAName(known: "distinct"))
        let probe = TLAModule(name: name, extending: [base, TLAName(known: "TLC")], [
            .variables([sent]),
            .define(initial, as: .conjunction([try matches(start), .name(checks.initial), .infix(.equal, .name(sent), .bool(false))])),
            .define(next, as: .conjunction([.prefix(.not, .name(sent)), call, .infix(.equal, .prime(.name(sent)), .bool(true))])),
            .define(invariant, as: .ifThenElse(.name(sent), .bool(target != nil), observation)),
            .define(view, as: .ifThenElse(.name(sent), .tuple([.bool(true)]),
                .tuple([.bool(false)] + variables.map { .name($0) }))),
            .define(count, as: .infix(.equal, distinct, .int(target == nil ? 1 : 2)))
        ], wordDefinitions: [], inheritsWords: translate.words != nil)
        let lines = ["INIT \(initial.text)", "NEXT \(next.text)"] + checks.constantLines
            + ["CHECK_DEADLOCK FALSE", "INVARIANT \(invariant.text)", "VIEW \(view.text)", "POSTCONDITION \(count.text)"]
        let cfg = lines.joined(separator: "\n") + "\n"
        let source = FormalStringEncoding.declare(in: probe.text, configuration: cfg)
        return ActionProbe(module: Probe(name: name.text, tla: source, configuration: cfg),
            invariant: invariant.text, postcondition: count.text)
    }
}
