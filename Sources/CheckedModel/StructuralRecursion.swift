/// The exporter checks progress only on paths that make a recursive call. An indirect
/// enum's child is smaller by construction. An integer step must still be on the right
/// side of its bound, and a binary split must shorten the interval.
extension Model.Helper {
    package enum Recursion {
        case subtree
        case step(parameter: Int, ascending: Bool, bound: Expr)
        case split(lower: Int, upper: Int)
        /// A nonzero Int can double at most Int.bitWidth - 1 times without overflow.
        case doubling(parameter: Int)
        /// All changing arguments come from fixed finite arrays. Revisiting an argument
        /// tuple on the same path repeats the very same call and cannot return.
        case lookup(parameters: [Int])
    }

    package func recursion(at index: Int) -> Recursion? {
        guard value.calledHelpers.contains(index) else { return nil }
        for (position, parameter) in parameters.enumerated() {
            guard case .enumeration(let family) = parameter.type, family.recursive else { continue }
            if descends(value, helper: index, parameter: position, children: []) { return .subtree }
        }

        let calls = value.selfCalls(index)
        guard !calls.isEmpty, calls.allSatisfy({ $0.count == parameters.count }) else { return nil }
        // Dropping an element gives a proper substructure only on a nonempty array.
        // Match `items.isEmpty ? base : ...` and check every recursive call in the other arm.
        if case .conditional(let test, let empty, _) = value.kind, !empty.calledHelpers.contains(index),
            case .apply(.equal, let terms) = test.kind, case .int(0) = terms[1].kind,
            case .apply(.arrayCount, let counted) = terms[0].kind, let position = counted[0].parameterIndex,
            parameters.indices.contains(position), calls.allSatisfy({ arguments in
                guard case .apply(let op, let parts) = arguments[position].kind,
                    op == .arrayDroppingFirst || op == .arrayDroppingLast else { return false }
                return parts[0].parameterIndex == position
            }) {
            return .subtree
        }
        let changing = parameters.indices.filter { position in calls.contains { $0[position].parameterIndex != position } }
        for position in changing where parameters[position].type == .int {
            for op in [Op.intAdd, .intSubtract] {
                guard calls.allSatisfy({ $0[position].steps(position, by: op) }) else { continue }
                if let bound = value.bound(for: position, changing: changing, ascending: op == .intAdd, helper: index) {
                    return .step(parameter: position, ascending: op == .intAdd, bound: bound)
                }
            }
        }
        if let split = value.split(calls: calls) { return split }
        if changing.count == 1, let position = changing.first, calls.count == 1,
            case .conditional(let condition, let yes, let no) = value.kind,
            !condition.calledHelpers.contains(index), yes.calledHelpers.contains(index) != no.calledHelpers.contains(index),
            case .apply(.intMultiply, let parts) = calls[0][position].kind,
            parts[0].parameterIndex == position, case .int(2) = parts[1].kind {
            return .doubling(parameter: position)
        }
        if !changing.isEmpty, changing.allSatisfy({ position in
            parameters[position].type == .int && calls.allSatisfy { call in
                guard case .apply(.arraySubscript, let operands) = call[position].kind else { return false }
                return operands[0].fixed(changing)
            }
        }) { return .lookup(parameters: changing) }
        return nil
    }

    private func descends(_ expr: Expr, helper: Int, parameter: Int, children: Set<LocalID>) -> Bool {
        if case .binding(let local, let bound, let body) = expr.kind,
            case .caseField(let base, _, _) = bound.kind, case .parameter(let id) = base.kind, id.index == parameter {
            return descends(body, helper: helper, parameter: parameter, children: children.union([local]))
        }
        if case .call(let id, let arguments) = expr.kind, id.index == helper {
            guard arguments.indices.contains(parameter), case .local(let local) = arguments[parameter].kind,
                children.contains(local) else { return false }
        }
        return expr.children.allSatisfy { descends($0, helper: helper, parameter: parameter, children: children) }
    }
}

private extension Expr {
    var parameterIndex: Int? {
        if case .parameter(let id) = kind { return id.index }
        return nil
    }

    func selfCalls(_ index: Int) -> [[Expr]] {
        var calls = children.flatMap { $0.selfCalls(index) }
        if case .call(let id, let arguments) = kind, id.index == index { calls.append(arguments) }
        return calls
    }

    /// The helper cannot change a field or setting. Reject a local, a helper call or any
    /// argument that can change between calls as part of the bound.
    func fixed(_ changing: [Int]) -> Bool {
        switch kind {
        case .field, .constant, .setting, .int: true
        case .parameter(let id): !changing.contains(id.index)
        case .apply(.arrayCount, let parts), .apply(.arraySubscript, let parts),
            .apply(.intAdd, let parts), .apply(.intSubtract, let parts): parts.allSatisfy { $0.fixed(changing) }
        default: false
        }
    }

    func steps(_ position: Int, by op: Op) -> Bool {
        guard case .apply(let operation, let values) = kind, operation == op, values[0].parameterIndex == position,
            case .int(1) = values[1].kind else { return false }
        return true
    }

    /// A comparison dominates every self-call, including the short-circuit guards of && and ||.
    func bound(for position: Int, changing: [Int], ascending: Bool, helper: Int) -> Expr? {
        func endpoint(_ condition: Expr, when truth: Bool) -> Expr? {
            guard case .apply(let op, let parts) = condition.kind else { return nil }
            if (op == .and && truth) || (op == .or && !truth) {
                return endpoint(parts[0], when: truth) ?? endpoint(parts[1], when: truth)
            }
            // A comparison that unconditionally reads array[i] bounds i even if it
            // compares the element with another value. The next read must also be in bounds.
            if ascending, [.intLess, .intGreater, .intLessOrEqual, .intGreaterOrEqual, .equal, .notEqual].contains(op) {
                for part in parts {
                    if case .apply(.arraySubscript, let indexed) = part.kind,
                        indexed[1].parameterIndex == position, indexed[0].fixed(changing) {
                        return try? .apply(.arrayCount, [indexed[0]], at: condition.span)
                    }
                }
            }
            guard parts.count == 2, parts[0].parameterIndex == position, parts[1].fixed(changing) else { return nil }
            if op == .equal && !truth || op == .notEqual && truth { return parts[1] }
            if truth, op == (ascending ? .intLess : .intGreater) { return parts[1] }
            return nil
        }
        let calling = children.filter { $0.calledHelpers.contains(helper) }
        guard calling.count == 1, let branch = calling.first else { return nil }
        switch kind {
        case .conditional(let condition, let yes, _):
            if !condition.calledHelpers.contains(helper), let found = endpoint(condition, when: yes.calledHelpers.contains(helper)) {
                return found
            }
        case .apply(let op, let parts) where op == .and || op == .or:
            if parts[1].calledHelpers.contains(helper), let found = endpoint(parts[0], when: op == .and) { return found }
        default: break
        }
        return branch.bound(for: position, changing: changing, ascending: ascending, helper: helper)
    }

    /// The midpoint splits [from, to) into [from, middle) and [middle, to).
    func split(calls: [[Expr]]) -> Model.Helper.Recursion? {
        guard case .binding(let middle, let value, let body) = kind else { return nil }
        guard case .apply(.intAdd, let sum) = value.kind, let lower = sum[0].parameterIndex,
            case .apply(.intDivide, let quotient) = sum[1].kind, case .int(2) = quotient[1].kind,
            case .apply(.intSubtract, let width) = quotient[0].kind, let upper = width[0].parameterIndex,
            width[1].parameterIndex == lower, lower != upper else { return body.split(calls: calls) }
        for call in calls {
            guard call.indices.contains(lower), call.indices.contains(upper) else { return nil }
            if call[lower].parameterIndex == lower, case .local(middle) = call[upper].kind { continue }
            if call[upper].parameterIndex == upper, case .local(middle) = call[lower].kind { continue }
            return nil
        }
        return .split(lower: lower, upper: upper)
    }
}
