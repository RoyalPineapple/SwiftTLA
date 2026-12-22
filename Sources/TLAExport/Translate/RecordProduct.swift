import SwiftTLACheckedModel

extension Translator {
    /// A pair of independent loops constructing records is the Cartesian
    /// product of the fields. TLC can enumerate this without building a set of
    /// sets and sorting its union before it produces the first state.
    func recordProduct(_ groups: Expr, _ scope: Scope) throws(ExportDefect) -> Translated? {
        guard case .mapped(let first, let outer, let group) = groups.kind,
              case .mapped(let second, let inner, let result) = group.kind,
              case .record(let fields) = result.kind, fields.count == 2,
              case .record(let type) = result.type, !type.isTuple, let keys = type.fieldNamesForSet,
              case .local(let left) = fields[0].kind, case .local(let right) = fields[1].kind,
              (left == first && right == second) || (left == second && right == first) else { return nil }

        func dependsOnFirst(_ part: Expr) -> Bool {
            if case .local(let id) = part.kind { return id == first }
            return part.children.contains(where: dependsOnFirst)
        }
        // A record set takes a set for each field. An array domain keeps its order and repeats.
        func isSet(_ domain: Expr) -> Bool {
            switch domain.type {
            case .set, .range: true
            default: false
            }
        }
        guard isSet(outer), isSet(inner), !dependsOnFirst(inner) else { return nil }

        let a = try expression(outer, scope), b = try expression(inner, scope)
        var product = TLA.recordSet([
            (keys[0], left == first ? a.tla : b.tla),
            (keys[1], right == first ? a.tla : b.tla)
        ])
        // Swift never evaluates the second domain for an empty first one.
        if b.defined != nil { product = .ifThenElse(.infix(.equal, a.tla, .set([])), .set([]), product) }
        return Translated(tla: product, defined: Defined.all([
            a.defined, Defined.forEach(names.locals[first.index], in: a.tla, b.defined)
        ]))
    }
}
