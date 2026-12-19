import SwiftTLACheckedModel

/// Turns checked expressions into TLA+, and records which standard modules the result uses.
final class Translator {
    let model: Model
    let names: Names
    private(set) var modules: Set<StandardModule> = []

    init(_ model: Model, _ names: Names) {
        self.model = model
        self.names = names
    }

    /// What the names in an expression stand for at one point of a body.
    struct Scope {
        /// The parameters of the action being written.
        var parameters: [TLAName] = []
        /// A field that has been assigned so far holds this, not its value before the step.
        var assigned: [Int: TLA] = [:]
        /// A `let` holds its value; a bound variable is absent here and is written by name.
        var locals: [Int: TLA] = [:]
    }

    func expression(_ expression: Expr, _ scope: Scope) throws(ExportDefect) -> TLA {
        if expression.type == .int { modules.insert(.integers) }
        switch expression.kind {
        case .bool(let value): return .bool(value)
        case .int(let value): return .int(value)
        case .string(let value): return .string(value)
        case .field(let id): return scope.assigned[id.index] ?? .name(names.fields[id.index])
        case .constant(let id): return .name(names.constants[id.index])
        case .parameter(let id): return .name(scope.parameters[id.index])
        case .local(let id): return scope.locals[id.index] ?? .name(names.locals[id.index])
        case .apply(let op, let operands):
            guard let rule = op.rule else {
                throw ExportDefect("\(op.rawValue) can trap in Swift and needs the definedness pass, which is not built yet")
            }
            if let module = rule.module { modules.insert(module) }
            var translated: [TLA] = []
            for operand in operands { translated.append(try self.expression(operand, scope)) }
            return rule.tla(translated)
        case .conditional(let condition, let yes, let no):
            return .ifThenElse(
                try self.expression(condition, scope), try self.expression(yes, scope), try self.expression(no, scope))
        case .quantified(let quantifier, let variable, let collection, let body):
            let domain = try self.expression(collection, scope)
            let inner = try self.expression(body, scope)
            switch quantifier {
            case .allSatisfy: return .quantified(.forAll, names.locals[variable.index], in: domain, inner)
            case .containsWhere: return .quantified(.exists, names.locals[variable.index], in: domain, inner)
            case .filter: throw ExportDefect("filter is not written yet")
            }
        }
    }

    /// The set of all values of a type, for `TypeOK`.
    func values(of type: ModelType) -> TLA {
        switch type {
        case .bool: return .name(TLAName("BOOLEAN")!)
        case .int:
            modules.insert(.integers)
            return .name(TLAName("Int")!)
        case .string: return .name(TLAName("STRING")!)
        case .set(let element): return .prefix(.powerSet, values(of: element))
        case .array(let element):
            modules.insert(.sequences)
            return .call(TLAName("Seq")!, [values(of: element)])
        }
    }
}
