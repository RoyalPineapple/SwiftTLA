import SwiftTLA

/// The emitted failure catches are the only readers of the reached write values. Enabledness
/// suspends recording, and successor callbacks receive complete snapshots rather than the prefix.
struct NativeWriteHistory {
    struct Projection {
        let binding: BinderID
        let line: Int
        let reads: String
        let source: (SwiftEmitter) throws -> String
    }

    var failures: Set<BinderID> = []
    var projections: [Projection] = []

    func observedBindings(in body: IRAction) -> Set<BinderID> {
        guard !failures.isEmpty else { return [] }
        enum Work {
            case visit(IRAction, then: Bool)
            case leftConjunct(IRAction)
            case secondArm(IRAction, then: Bool, after: Bool)
            case merge(Bool)
            case define(BinderID)
        }
        var pending: [Work] = [.visit(body, then: false)]
        var observed: Set<BinderID> = []
        var demand = false
        while let work = pending.popLast() {
            switch work {
            case .visit(let node, let continuation):
                switch node {
                case .assign, .unchanged: demand = continuation
                case .guard_(let predicate): demand = continuation && predicate.booleanConstant != false
                case .define(let definition, _, let child):
                    if definition.target != nil { pending.append(.define(definition.binder)) }
                    pending.append(.visit(child, then: continuation))
                case .and(let lhs, let rhs):
                    // The right conjunct runs in the left conjunct's emit callback.
                    pending += [.leftConjunct(lhs), .visit(rhs, then: continuation)]
                case .ifElse(_, let yes, let no):
                    pending += [.secondArm(no, then: continuation, after: false), .visit(yes, then: continuation)]
                case .or(let lhs, let rhs):
                    // Alternatives buffer their outcomes and rewind their own writes before forwarding.
                    pending += [.secondArm(rhs, then: false, after: continuation), .visit(lhs, then: false)]
                case .existsAction(_, _, let child):
                    pending += [.merge(continuation), .visit(child, then: false)]
                }
            case .leftConjunct(let lhs):
                pending.append(.visit(lhs, then: demand))
            case .secondArm(let other, let continuation, let after):
                pending += [.merge(demand || after), .visit(other, then: continuation)]
            case .merge(let other):
                demand = demand || other
            case .define(let binding):
                if demand { observed.insert(binding) }
                demand = demand || failures.contains(binding)
            }
        }
        return observed
    }

    mutating func record(_ definition: IRDefinition, on line: Int, value: String, type: CompiledValueType) {
        projections.append(Projection(binding: definition.binder, line: line, reads: value) { emitter in
            try emitter.reachedWriteSource(definition, value: value, type: type)
        })
    }

    func retainedProjections(in body: IRAction) -> [Projection] {
        let observed = observedBindings(in: body)
        return projections.filter { observed.contains($0.binding) }
    }
}

extension IRExpr {
    /// Whether evaluation can raise a failure that `NativeMachineEvaluationError.isModelEvaluationFailure` accepts.
    /// An operation that is not listed can. A range or a mapping over it can only exceed a capacity limit,
    /// which ends the run without a reached prefix.
    var canRaiseModelFailure: Bool {
        var pending = [self]
        var visited: Set<IRExpr> = []
        while let node = pending.popLast() {
            guard visited.insert(node).inserted else { continue }
            switch node.operation {
            case .value, .boundValue, .stateVariable, .controlLocation,
                 .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual,
                 .and, .or, .not, .ifThenElse, .letValue,
                 .setLiteral, .tupleLiteral, .recordLiteral, .integerRange, .functionLiteral: break
            case .sequenceFromFunction where node.children[0].mapsOneBasedRange: break
            default: return true
            }
            pending += node.children
        }
        return false
    }

    /// `[i \in 1..n |-> e]`, which always has a sequence's domain.
    private var mapsOneBasedRange: Bool {
        guard case .functionLiteral = operation, let domain = children.first, domain.operation == .integerRange else { return false }
        return domain.children[0].operation == .value(.integer(1))
    }
}

extension SwiftEmitter {
    func reachedWriteSource(_ definition: IRDefinition, value: String, type: CompiledValueType) throws -> String {
        guard case .write(let binder, let target, _) = definition else { return "" }
        return try reachedWriteSource(binder: binder, target: target, projected: formalValue(value, type: type, receiver: "Self"))
    }

    func reachedWriteSource(binder: BinderID, target: VariableID, projected: String) -> String {
        "SwiftTLA._nativeRecordReachedWrite(&context, binding: \(binder.ordinal), target: \(target.ordinal), value: \(projected))"
    }

    func reachedWriteFailureSource(_ definition: IRDefinition, action: ActionID) -> String {
        guard case .write(let binder, let target, let arm) = definition else { return "" }
        let branch = arm.map(String.init) ?? "nil"
        return "SwiftTLA._nativeRecordReachedWriteFailure(&context, action: \(action.ordinal), branch: \(branch), "
            + "site: \(binder.ordinal), target: \(target.ordinal), reason: failure)"
    }

    func reachedWriteEvaluationSource(
        _ evaluation: String, definition: IRDefinition, action: ActionID, onFailure: String = "throw failure"
    ) -> String {
        """
        do {
            \(evaluation)
        } catch let failure as NativeMachineEvaluationError where SwiftTLA._nativeIsModelEvaluationFailure(failure) {
            \(reachedWriteFailureSource(definition, action: action))
            \(onFailure)
        }
        """
    }

    func actionBindingEvaluationSource(
        _ definition: IRDefinition, action: ActionID, source: String, type: CompiledValueType, canThrow: Bool,
        onFailure: String = "throw failure"
    ) throws -> String {
        let name = binder(definition.binder)
        let binding = "let \(name) = \(source)"
        guard definition.target != nil, canThrow else { return binding }
        let checked = reachedWriteEvaluationSource("\(name) = \(source)", definition: definition, action: action, onFailure: onFailure)
        return "let \(name): \(try swiftType(type))\n\(checked)"
    }

    var writeHistoryScopeSource: String {
        """
        let _writeCheckpoint = SwiftTLA._nativeWriteHistoryCheckpoint(context)
        defer { SwiftTLA._nativeRewindWriteHistory(&context, to: _writeCheckpoint) }
        """
    }
}
