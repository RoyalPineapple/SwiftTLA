import SwiftTLACheckedModel

extension Translator {
    /// A pair of independent loops constructing records is the Cartesian
    /// product of the fields. TLC can enumerate this without building a set of
    /// sets and sorting its union before it produces the first state.
    func recordProduct(
        _ groups: Expr, _ scope: Scope, filtering filter: (variable: LocalID, body: Expr)? = nil
    ) throws(ExportDefect) -> Translated? {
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
        func coordinates(_ x: TLA, _ y: TLA) -> [(TLAName, TLA)] {
            [(keys[0], left == first ? x : y), (keys[1], right == first ? x : y)]
        }
        var product = TLA.recordSet(coordinates(a.tla, b.tla))
        // Swift never evaluates the second domain for an empty first one.
        if b.defined != nil { product = .ifThenElse(.infix(.equal, a.tla, .set([])), .set([]), product) }
        let defined = Defined.all([a.defined, Defined.forEach(names.locals[first.index], in: a.tla, b.defined)])
        guard let filter else { return Translated(tla: product, defined: defined) }

        let row = names.locals[filter.variable.index]
        let predicate = try expression(filter.body, scope)
        let kept = TLA.filter(row, in: product, predicate.tla)
        guard let safe = predicate.defined else { return Translated(tla: kept, defined: defined) }
        // TLC materializes a quantified record set. Check the original two domains instead.
        // Negating the search for a bad pair also keeps Init from expanding a conjunction
        // with one recursive call per pair. The filter can fail even on a discarded row.
        let x = fresh("coordinate"), y = fresh("coordinate")
        let record = TLA.record(coordinates(.name(x), .name(y)))
        let bad = TLA.letIn(row, record, .prefix(.not, safe))
        let anyBad = TLA.quantified(.exists, x, in: a.tla, .quantified(.exists, y, in: b.tla, bad))
        let allSafe = TLA.prefix(.not, anyBad).reporting(safe.failure == nil ? nil : .unordered)
        return Translated(tla: kept, defined: Defined.all([defined, allSafe]))
    }
}
