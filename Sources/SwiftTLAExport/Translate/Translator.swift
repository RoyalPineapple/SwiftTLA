import SwiftTLACheckedModel

/// Turns checked expressions into TLA+, and records which standard modules the result uses.
final class Translator {
    let model: Model
    let names: Names
    private(set) var modules: Set<StandardModule> = []
    private(set) var usesPrelude = false
    private(set) var usesNone = false

    /// Whether each helper written so far can trap, by position. `Export` writes helpers before
    /// their callers and records each one here.
    var helperTraps: [Int: Bool] = [:]
    /// The fields each helper reads, itself or through the helpers it calls.
    private let reads: [Set<Int>]

    init(_ model: Model, _ names: Names) {
        self.model = model
        self.names = names
        var reads = model.helpers.map(\.value.readFields)
        // Calls form no cycle, so this settles.
        var changed = true
        while changed {
            changed = false
            for (index, helper) in model.helpers.enumerated() {
                let wider = helper.value.calledHelpers.reduce(reads[index]) { $0.union(reads[$1]) }
                if wider != reads[index] { (reads[index], changed) = (wider, true) }
            }
        }
        self.reads = reads
    }

    /// What the names in an expression stand for at one point of a body.
    struct Scope {
        /// What each parameter of the action or helper being written stands for: its name, or
        /// the argument when a helper's body is written in place.
        var parameters: [TLA] = []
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
        case .enumCase(let index):
            guard case .enumeration(let declared) = expression.type else { throw ExportDefect("an enum case without its enum") }
            return plain(.string(declared.cases[index].text))
        case .allCases:
            guard case .array(.enumeration(let declared)) = expression.type else { throw ExportDefect("allCases without its enum") }
            return plain(.tuple(declared.cases.map { .string($0.text) }))
        case .setLiteral(let elements), .arrayLiteral(let elements):
            var parts: [Translated] = []
            for element in elements { parts.append(try self.expression(element, scope)) }
            let isSet = if case .setLiteral = expression.kind { true } else { false }
            return Translated(tla: isSet ? .set(parts.map(\.tla)) : .tuple(parts.map(\.tla)), defined: Defined.all(parts.map(\.defined)))
        case .record(let values):
            guard case .record(let declared) = expression.type else { throw ExportDefect("a record without its struct") }
            var parts: [Translated] = []
            for value in values { parts.append(try self.expression(value, scope)) }
            var named: [(TLAName, TLA)] = []
            for (field, part) in zip(declared.fields, parts) { named.append((try property(field.name), part.tla)) }
            return Translated(tla: .record(named), defined: Defined.all(parts.map(\.defined)))
        case .recordField(let base, let index):
            guard case .record(let declared) = base.type else { throw ExportDefect("a property of something that is not a struct") }
            let whole = try self.expression(base, scope)
            return Translated(tla: .field(whole.tla, try property(declared.fields[index].name)), defined: whole.defined)
        case .recordWith(let base, let index, let value):
            guard case .record(let declared) = base.type else { throw ExportDefect("a property of something that is not a struct") }
            let whole = try self.expression(base, scope), new = try self.expression(value, scope)
            return Translated(
                tla: .except(whole.tla, field: try property(declared.fields[index].name), new.tla),
                defined: Defined.all([whole.defined, new.defined]))
        case .apply(.arrayElements, let operands):
            return try members(operands[0], scope)
        case .field(let id): return plain(scope.assigned[id.index] ?? .name(names.fields[id.index]))
        case .constant(let id): return plain(.name(names.constants[id.index]))
        case .parameter(let id): return plain(scope.parameters[id.index])
        case .call(let id, let arguments):
            var parts: [Translated] = []
            for argument in arguments { parts.append(try self.expression(argument, scope)) }
            let values = parts.map(\.tla)
            // A helper's definition reads the state before the step. After an assignment to a
            // field it reads, Swift sees the new value, so its body is written here instead.
            if !reads[id.index].isDisjoint(with: scope.assigned.keys) {
                let inner = Scope(parameters: values, assigned: scope.assigned, locals: scope.locals)
                let body = try self.expression(model.helpers[id.index].value, inner)
                return Translated(tla: body.tla, defined: Defined.all(parts.map(\.defined) + [body.defined]))
            }
            guard let traps = helperTraps[id.index] else { throw ExportDefect("a helper is used before it is written") }
            func named(_ name: TLAName) -> TLA { values.isEmpty ? .name(name) : .call(name, values) }
            return Translated(
                tla: named(names.helpers[id.index]),
                defined: Defined.all(parts.map(\.defined) + [traps ? named(names.helpersDefined[id.index]) : nil]))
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
            // Filtering an array keeps its order, which a set of elements does not have.
            if case .array = collection.type, quantifier == .filter { throw ExportDefect("`filter` on an array is not written yet") }
            let domain = try members(collection, scope)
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

    /// A stored property's name as a record field. Field names are their own namespace in TLA+.
    private func property(_ name: String) throws(ExportDefect) -> TLAName {
        guard let checked = TLAName(name) else { throw ExportDefect("`\(name)` is not a TLA+ identifier") }
        return checked
    }

    /// The members of a collection as a TLA+ set. A set is itself; a sequence is a function, so
    /// its elements are collected.
    func members(_ collection: Expr, _ scope: Scope) throws(ExportDefect) -> Translated {
        guard case .array = collection.type else { return try expression(collection, scope) }
        if case .allCases = collection.kind { return Translated(tla: values(of: collection.type.element!), defined: nil) }
        if case .arrayLiteral(let elements) = collection.kind {
            var parts: [Translated] = []
            for element in elements { parts.append(try expression(element, scope)) }
            return Translated(tla: .set(parts.map(\.tla)), defined: Defined.all(parts.map(\.defined)))
        }
        let sequence = try expression(collection, scope)
        let position = TLA.name(names.position)
        return Translated(
            tla: .map(.apply(sequence.tla, [position]), names.position, in: .prefix(.domain, sequence.tla)), defined: sequence.defined)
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
        case .enumeration(let declared): return .set(declared.cases.map { .string($0.text) })
        case .record(let declared):
            // The gate accepts only property names that are TLA+ identifiers.
            return .recordSet(declared.fields.map { (TLAName($0.name)!, values(of: $0.type)) })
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
