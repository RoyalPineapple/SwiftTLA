import SwiftTLACheckedModel

/// Turns checked expressions into TLA+, and records which standard modules the result uses.
final class Translator {
    let model: Model
    let names: Names
    private(set) var modules: Set<StandardModule> = []
    private(set) var usesPrelude = false
    private(set) var usesNone = false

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

    /// An expression as TLA+, and the condition under which Swift evaluates it without a trap.
    struct Translated {
        let tla: TLA
        /// `nil` when the expression cannot trap.
        let defined: TLA?
    }

    func expression(_ expression: Expr, _ scope: Scope) throws(ExportDefect) -> Translated {
        if expression.type == .int { modules.insert(.integers) }
        func plain(_ tla: TLA) -> Translated { Translated(tla: tla, defined: nil) }
        switch expression.kind {
        case .bool(let value): return plain(.bool(value))
        case .int(let value): return plain(.int(value))
        case .string(let value): return plain(.string(value))
        case .none:
            usesNone = true
            return plain(.name(Prelude.none))
        case .field(let id): return plain(scope.assigned[id.index] ?? .name(names.fields[id.index]))
        case .constant(let id): return plain(.name(names.constants[id.index]))
        case .parameter(let id): return plain(.name(scope.parameters[id.index]))
        case .local(let id): return plain(scope.locals[id.index] ?? .name(names.locals[id.index]))
        case .apply(let op, let operands):
            let rule = op.rule
            if let module = rule.module { modules.insert(module) }
            if rule.usesPrelude { usesPrelude = true }
            if rule.usesNone { usesNone = true }
            var parts: [Translated] = []
            for operand in operands { parts.append(try self.expression(operand, scope)) }
            let values = parts.map(\.tla)
            let operandsDefined: TLA? =
                switch op {
                // Swift evaluates the right side only when the left side did not decide.
                case .and: Defined.all([parts[0].defined, Defined.when(values[0], parts[1].defined)])
                case .or: Defined.all([parts[0].defined, Defined.unless(values[0], parts[1].defined)])
                default: Defined.all(parts.map(\.defined))
                }
            return Translated(tla: rule.tla(values), defined: Defined.all([operandsDefined, rule.definedWhen?(values)]))
        case .conditional(let condition, let yes, let no):
            let test = try self.expression(condition, scope)
            let taken = try self.expression(yes, scope), other = try self.expression(no, scope)
            return Translated(
                tla: .ifThenElse(test.tla, taken.tla, other.tla),
                defined: Defined.all([test.defined, Defined.either(test.tla, taken.defined, other.defined)]))
        case .quantified(let quantifier, let variable, let collection, let body):
            // A TLA+ sequence is a function, not the set of its elements.
            if case .array = collection.type { throw ExportDefect("a closure over an array is not written yet") }
            let domain = try self.expression(collection, scope)
            let inner = try self.expression(body, scope)
            let bound = names.locals[variable.index]
            let defined = Defined.all([domain.defined, Defined.forEach(bound, in: domain.tla, inner.defined)])
            switch quantifier {
            case .allSatisfy: return Translated(tla: .quantified(.forAll, bound, in: domain.tla, inner.tla), defined: defined)
            case .containsWhere: return Translated(tla: .quantified(.exists, bound, in: domain.tla, inner.tla), defined: defined)
            case .filter: return Translated(tla: .filter(bound, in: domain.tla, inner.tla), defined: defined)
            case .choose:
                // Swift's pick among several matches follows the set's order, which differs from
                // run to run. Exactly one match makes the order irrelevant.
                modules.insert(.finiteSets)
                modules.insert(.integers)
                let matches = TLA.call(TLAName("Cardinality")!, [.filter(bound, in: domain.tla, inner.tla)])
                return Translated(
                    tla: .choose(bound, in: domain.tla, inner.tla),
                    defined: Defined.all([defined, .infix(.equal, matches, .int(1))]))
            }
        }
    }

    /// An expression that is evaluated once, before any state exists: a constant or a starting
    /// value. A trap there needs an `ASSUME`, which is not written yet.
    func fixed(_ expression: Expr, _ scope: Scope = .init()) throws(ExportDefect) -> TLA {
        let translated = try self.expression(expression, scope)
        guard translated.defined == nil else {
            throw ExportDefect("a constant or starting value that can trap is not written yet")
        }
        return translated.tla
    }

    /// The set of all values of a type, for `TypeOK`.
    func values(of type: ModelType) -> TLA {
        switch type {
        case .bool: return .name(TLAName("BOOLEAN")!)
        case .int:
            modules.insert(.integers)
            return .name(TLAName("Int")!)
        case .string: return .name(TLAName("STRING")!)
        case .optional(let wrapped):
            usesNone = true
            return .infix(.union, values(of: wrapped), .set([.name(Prelude.none)]))
        case .set(let element): return .prefix(.powerSet, values(of: element))
        case .array(let element):
            modules.insert(.sequences)
            return .call(TLAName("Seq")!, [values(of: element)])
        }
    }
}
