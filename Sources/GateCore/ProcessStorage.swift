import SwiftTLACheckedModel

/// A family can hand off an entry it already owns instead of retaining a
/// second copy forever. Prove this on the checked actions, including writes
/// on paths that return pending and writes made by other family members.
private struct ProcessStorage {
    typealias Plan = Model.Process.Plan

    let plan: Plan
    let actions: [Model.Action]
    let position: FieldID

    private func isMember(_ key: Expr, at index: Int) -> Bool {
        if case .parameter(let id) = key.kind { return id.index == 0 }
        guard case .local(let local) = key.kind else { return false }
        return plan.turns[index].bindings.contains {
            guard case .local(local, let value, _) = $0, case .parameter(let id) = value.kind else { return false }
            return id.index == 0
        }
    }

    private func destination(_ body: [Stmt]) -> Int? {
        guard body.count == 1, case .assign(position, let assignment, _) = body[0],
              case .apply(.dictSetting, let parts) = assignment.kind,
              case .enumCase(let index, _) = parts[2].kind else { return nil }
        return index
    }

    private func writes(_ field: FieldID, in body: [Stmt]) -> [Expr] {
        body.flatMap { statement -> [Expr] in
            switch statement {
            case .assign(field, let value, _): return [value]
            case .branch(_, let yes, let no, _): return writes(field, in: yes) + writes(field, in: no)
            default: return []
            }
        }
    }

    /// The producer is the only way to enter the consumer. Its successful
    /// returns must all be the same map lookup. A retry of the consumer must
    /// still see that value, so even a write to its own entry is unsafe there.
    func source(for local: Plan.Local) -> FieldID? {
        // Native collection and record storage can differ from the method's
        // parameter type. Keep a separate result until that conversion is known.
        guard [.bool, .int, .string].contains(local.type) else { return nil }
        let producers = plan.turns.indices.filter { plan.turns[$0].result == local.field }
        guard producers.count == 1, let producer = producers.first,
              let consumer = destination(plan.turns[producer].completed),
              plan.turns.indices.contains(consumer), consumer != producer, consumer != plan.entry else { return nil }
        var source: FieldID?
        for write in writes(local.field, in: actions[producer].body) {
            guard case .apply(.dictSetting, let parts) = write.kind else { return nil }
            if case .none = parts[2].kind { continue }
            guard case .apply(.optionalSome, let wrapped) = parts[2].kind,
                  case .apply(.dictValue, let read) = wrapped[0].kind,
                  case .field(let field) = read[0].kind, field.index < position.index,
                  isMember(read[1], at: producer), source == nil || source == field else { return nil }
            source = field
        }
        guard let source else { return nil }
        for (index, turn) in plan.turns.enumerated() {
            guard let next = destination(turn.completed), (next == consumer) == (index == producer) else { return nil }
            for other in [turn.otherwise, turn.absent].compactMap({ $0 }) {
                guard let alternate = destination(other), alternate != consumer else { return nil }
            }
            for binding in turn.bindings where binding.expressions.contains(where: { $0.readFields.contains(local.field.index) }) {
                guard index == consumer, case .local(_, let value, _) = binding,
                      case .apply(.optionalUnwrap, let held) = value.kind, case .apply(.dictValue, let read) = held[0].kind,
                      case .field(local.field) = read[0].kind, isMember(read[1], at: index) else { return nil }
            }
            for write in writes(source, in: actions[index].body) {
                guard index != consumer, case .apply(let op, let parts) = write.kind, op == .replacingValue || op == .dictSetting,
                      case .field(source) = parts[0].kind, isMember(parts[1], at: index) else { return nil }
            }
        }
        return source
    }
}

extension Scope {
    /// Only remove a whole suffix of process slots. Leave the layout alone
    /// when a range or another kept value would need its field ID renumbered.
    mutating func reuseProcessFields(
        _ plan: Model.Process.Plan, actions: [Model.Action], position: FieldID, in state: inout [Model.Field]
    ) -> (Swift.Result<[Model.Action], Refusal>, Model.Process.Plan) {
        guard !plan.locals.isEmpty, position.index + 1 + plan.locals.count == state.count,
              plan.locals.allSatisfy({ $0.start == nil }),
              plan.turns.allSatisfy({ $0.frame == nil && !$0.isImplicit && $0.call == nil && $0.captures.isEmpty }) else {
            return (.success(actions), plan)
        }
        let storage = ProcessStorage(plan: plan, actions: actions, position: position)
        var sources: [FieldID: FieldID] = [:]
        var forwarded: [FieldID: String] = [:]
        for local in plan.locals {
            guard let field = storage.source(for: local) else { return (.success(actions), plan) }
            sources[local.field] = field
            forwarded[field] = state[field.index].name.swift
        }
        var replacements: [LocalID: Expr] = [:]
        for binding in plan.turns.flatMap(\.bindings) {
            guard case .local(let id, let value, let at) = binding, case .apply(.optionalUnwrap, let held) = value.kind,
                  case .apply(.dictValue, let read) = held[0].kind, case .field(let slot) = read[0].kind,
                  let field = sources[slot] else { continue }
            let map = Expr.field(field, state[field.index].type, at: at)
            guard let lookup = try? Expr.apply(.dictValue, [map, read[1]], at: at) else { return (.success(actions), plan) }
            replacements[id] = lookup
        }
        func rewrite(_ body: [Stmt], _ scope: inout Scope) -> [Stmt] {
            body.compactMap { statement in
                switch statement {
                case .local(let id, _, let at) where replacements[id] != nil:
                    return replacements[id].map { .local(id, $0, at) }
                case .assign(let field, let write, let at) where sources[field] != nil:
                    guard case .apply(.dictSetting, let parts) = write.kind, case .apply(.optionalSome, let wrapped) = parts[2].kind else {
                        return nil
                    }
                    // A missing key still fails at the return, before any intervening turn.
                    let id = scope.block { $0.bind("returned", wrapped[0].type, at: at) }
                    return .local(id, wrapped[0], at)
                case .branch(let test, let yes, let no, let at):
                    return .branch(test, then: rewrite(yes, &scope), else: rewrite(no, &scope), at)
                default: return statement
                }
            }
        }
        let turns = plan.turns.map { turn in
            Model.Process.Plan.Turn(method: turn.method, inputs: turn.inputs, resultKind: turn.resultKind,
                payload: turn.payload, fairness: turn.fairness, frame: nil, entry: turn.entry,
                bindings: rewrite(turn.bindings, &self), result: turn.result.flatMap { sources[$0] }, conditional: turn.conditional,
                completed: turn.completed, otherwise: turn.otherwise, absent: turn.absent, isImplicit: turn.isImplicit,
                isServiceReply: turn.isServiceReply, assertions: turn.assertions,
                choiceArms: turn.choiceArms, asksEnabledness: turn.asksEnabledness)
        }
        let updated = actions.map { action in
            Model.Action(name: action.name, parameters: action.parameters, fairness: action.fairness,
                body: rewrite(action.body, &self), span: action.span, fairnessProjection: action.fairnessProjection,
                isServiceReply: action.isServiceReply)
        }
        state.removeLast(plan.locals.count)
        discardProcessFields(plan.locals.count)
        return (.success(updated), .init(entry: plan.entry, canOmitPosition: plan.canOmitPosition,
            locals: [], turns: turns, forwarded: forwarded))
    }
}
