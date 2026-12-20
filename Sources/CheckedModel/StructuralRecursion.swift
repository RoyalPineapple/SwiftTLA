/// A recursive helper is finite if every call passes a child of the same enum parameter.
/// Keep it independent of the model's fields so the exporter can call it after assignments.
extension Model.Helper {
    package func descends(at index: Int) -> Bool {
        guard value.calledHelpers == [index], value.readFields.isEmpty else { return false }
        for (position, parameter) in parameters.enumerated() {
            guard case .enumeration(let family) = parameter.type, family.recursive else { continue }
            if descends(value, helper: index, parameter: position, children: []) { return true }
        }
        return false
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
