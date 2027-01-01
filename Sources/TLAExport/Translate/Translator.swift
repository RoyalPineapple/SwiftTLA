import SwiftTLACheckedModel
import SwiftTLAIntegerEncoding
import TLAPlusSyntax

/// Turns checked expressions into TLA+, and records which standard modules the result uses.
final class Translator {
    let model: Model
    let names: Names
    let words: ConfiguredInteger?
    private(set) var modules: Set<StandardModule> = []
    private(set) var prelude: Set<Prelude> = []
    private(set) var needsWordDivision = false
    private(set) var usesNone = false
    /// Enumerations with model-value cases that some `#choose` picks from by the order of their cases.
    var orderedFamilies: Set<ModelType.Enumeration> = []
    /// The module declares `None` though none of its own values need it.
    func needsNone() { usesNone = true }
    func needsIntegers() { modules.insert(.integers) }
    func needsTLC() { modules.insert(.tlc) }

    /// Whether each helper written so far can trap, by position. `Export` writes helpers before
    /// their callers and records each one here.
    private var helperTraps: [Int: Bool] = [:]
    private var helperFailures: [Int: TLAName] = [:]
    private var partialReports: Set<Int> = []
    private var unorderedHelpers: Set<Int> = []
    let reportingFailures: Bool
    /// The fields each helper reads, itself or through the helpers it calls.
    let reads: [Set<Int>]
    let queries: [Set<Int>]
    private let memberQueries: [Set<Int>]
    private var offers: [(relation: TLAName, safety: TLAName?)] = []

    private let linked: LinkedEncoding?

    /// Every read observes a concrete member record, even when the stored variable is a class.
    func current(_ index: Int, primed: Bool = false) -> TLA {
        let variable = TLA.name(names.fields[index])
        let stored = primed ? TLA.prime(variable) : variable
        return linked?.decode(stored, field: index) ?? stored
    }

    init(_ model: Model, _ names: Names, reportingFailures: Bool = false, inheritedWords: Bool = false,
         linked: LinkedEncoding? = nil) throws(ExportDefect) {
        self.linked = linked
        self.reportingFailures = reportingFailures
        self.words = try model.integerEncoding(names, inheritedWords: inheritedWords)
        // The class map writes each member's integers as TLC integers.
        if linked != nil, words != nil { throw ExportDefect("A linked class map cannot export a model with 64-bit integers") }
        self.model = model
        self.names = names
        self.reads = model.helperReads
        self.queries = Model.helperQueries(model.helpers)
        self.memberQueries = model.memberOffers.isEmpty ? [] : Model.helperMemberQueries(model.helpers)
        if linked != nil { modules.insert(.tlc) }
    }

    /// A recursive call cannot inline its own body after an assignment. Pass the fields
    /// it reads explicitly so every recursive call sees the state at the original call.
    private struct RecursiveHelper {
        let target: Int
        let rule: Model.Helper.Recursion
        let fields: [(id: Int, name: TLAName)]
        let auxiliary: TLAName?
    }
    private var recursive: [Int: RecursiveHelper] = [:]

    /// Declare both sides of an alternating call before translating either body.
    /// The definedness and failure operators follow the same call graph.
    private func prepare(_ index: Int, target: Int, rule: Model.Helper.Recursion) -> [TLADeclaration] {
        let paired = index != target
        let fields = reads[index].sorted().map { (id: $0, name: fresh("current_" + names.fields[$0].text)) }
        let auxiliary: TLAName? = switch rule {
        case .lookup: fresh("visited")
        case .doubling: fresh("remaining")
        default: nil
        }
        recursive[index] = RecursiveHelper(target: target, rule: rule, fields: fields, auxiliary: auxiliary)
        let arity = names.helperParameters[index].count + fields.count + (auxiliary == nil ? 0 : 1)
        var declarations: [TLADeclaration] = [.recursive(names.helpers[index], arity: arity)]
        helperTraps[index] = true
        if paired { declarations.append(.recursive(names.helpersDefined[index], arity: arity)) }
        if reportingFailures {
            let report = fresh(names.helpers[index].text + "_failure")
            helperFailures[index] = report
            if paired { declarations.append(.recursive(report, arity: arity)) }
        }
        return declarations
    }

    func helper(_ index: Int) throws(ExportDefect) -> [TLADeclaration] {
        let helper = model.helpers[index]
        var parameters = names.helperParameters[index]
        var scope = Scope(parameters: parameters.map { .name($0) })
        var declarations: [TLADeclaration] = []
        let edge = helper.recursiveEdge(at: index, helper: { model.helpers[$0] })
        let paired = edge.map { $0.target != index } ?? false
        if let edge, recursive[index] == nil {
            declarations += prepare(index, target: edge.target, rule: edge.rule)
            if paired {
                let rule = model.helpers[edge.target].recursiveEdge(at: edge.target, helper: { model.helpers[$0] })?.rule ?? edge.rule
                declarations += prepare(edge.target, target: index, rule: rule)
            }
        }
        if let entry = recursive[index] {
            scope.caller = index
            for field in entry.fields {
                scope.assigned[field.id] = .name(field.name)
                parameters.append(field.name)
            }
            if let auxiliary = entry.auxiliary { parameters.append(auxiliary) }
        }
        let value = try expression(helper.value, scope)
        declarations.append(.define(names.helpers[index], parameters: parameters, as: value.tla))
        if let defined = value.defined {
            if recursive[index] != nil && !paired { declarations.append(.recursive(names.helpersDefined[index], arity: parameters.count)) }
            declarations.append(.define(names.helpersDefined[index], parameters: parameters, as: defined))
            if reportingFailures, let failure = defined.failure {
                switch failure {
                case .record:
                    let report = helperFailures[index] ?? fresh(names.helpers[index].text + "_failure")
                    if !failure.complete { partialReports.insert(index) }
                    helperFailures[index] = report
                    if recursive[index] != nil && !paired { declarations.append(.recursive(report, arity: parameters.count)) }
                    declarations.append(.define(report, parameters: parameters, as: failure.value))
                case .unordered, .alternatives: unorderedHelpers.insert(index)
                }
            }
        }
        helperTraps[index] = value.defined != nil
        return declarations
    }

    private func helperSafety(_ index: Int, _ arguments: [TLA]) -> TLA {
        let condition = TLA.call(names.helpersDefined[index], arguments)
        if unorderedHelpers.contains(index) { return condition.reporting(.unordered) }
        guard let report = helperFailures[index] else { return condition }
        return condition.reporting(.record(TLA.call(report, arguments).syntax, complete: !partialReports.contains(index)))
    }

    private func recursiveCall(
        _ index: Int, _ helper: RecursiveHelper, _ parts: [Translated], _ scope: Scope
    ) throws(ExportDefect) -> Translated {
        var next = parts.map(\.tla)
        next += helper.fields.map { scope.assigned[$0.id] ?? current($0.id) }
        var conditions = parts.map(\.defined)
        var progress: TLA?
        if let caller = scope.caller, let origin = recursive[caller], origin.target == index {
            let current = scope.parameters
            switch origin.rule {
            case .subtree, .checkedByPeer: break
            case .subtracting(let position):
                modules.insert(.finiteSets)
                let count = TLAName(known: "Cardinality")
                progress = .infix(.less, .call(count, [next[position]]), .call(count, [current[position]]))
            case .step(let position, let ascending, let bound):
                let limit = try expression(bound, scope)
                conditions.append(limit.defined)
                progress = .infix(ascending ? .less : .greater, current[position], limit.tla)
            case .split(let lower, let upper):
                let contained = TLA.infix(.and, .infix(.lessOrEqual, current[lower], next[lower]),
                    .infix(.lessOrEqual, next[upper], current[upper]))
                let smaller = TLA.infix(.or, .infix(.less, current[lower], next[lower]), .infix(.less, next[upper], current[upper]))
                progress = .infix(.and, .infix(.lessOrEqual, next[lower], next[upper]), .infix(.and, contained, smaller))
            case .doubling(let position):
                guard let remaining = helper.auxiliary else { throw ExportDefect("missing bound for doubling") }
                progress = .infix(.and, .infix(.greater, .name(remaining), .int(0)), .infix(.notEqual, current[position], .int(0)))
                next.append(.infix(.minus, .name(remaining), .int(1)))
            case .lookup(let positions):
                guard let visited = helper.auxiliary else { throw ExportDefect("missing recursion path") }
                let here = TLA.tuple(positions.map { current[$0] })
                let path = TLA.infix(.union, .name(visited), .set([here]))
                progress = .infix(.notIn, .tuple(positions.map { next[$0] }), path)
                next.append(path)
            }
        } else {
            switch helper.rule {
            case .lookup: next.append(.set([]))
            case .doubling: next.append(.int(Int.bitWidth - 1))
            default: break
            }
        }
        let value = TLA.call(names.helpers[index], next)
        let defined = helperSafety(index, next)
        if let progress {
            // The action may be evaluated before the invariant. Never evaluate an
            // unbounded call, even if TLC starts with the action.
            modules.insert(.tlc)
            let stopped = TLA.call(TLAName(known: "Assert"), [.bool(false), .string("No progress in " + names.helpers[index].text)])
            conditions.append(Defined.either(progress, defined, .bool(false)))
            return Translated(tla: .ifThenElse(progress, value, stopped), defined: Defined.all(conditions))
        }
        conditions.append(defined)
        return Translated(tla: value, defined: Defined.all(conditions))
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
        var caller: Int?
        var postStateReceiver = false
    }

    /// An expression as TLA+, and the condition under which Swift evaluates it without a trap.
    struct Translated {
        let tla: TLA
        /// `nil` when the expression cannot trap.
        let defined: TLA?
    }

    func expression(_ original: Expr, _ scope: Scope) throws(ExportDefect) -> Translated {
        // Nested `OneOf` cases contribute no formal structure. Translate only their payload.
        var expression = original
        while case .enumCase(_, let parts) = expression.kind, case .enumeration(let family) = expression.type, family.isUnion {
            expression = parts[0]
        }
        if expression.type == .int { modules.insert(.integers) }
        // `d[k] == nil` asks whether the key is missing; no `None` is needed to say so.
        if case .apply(.optionalIsNil, let operands) = expression.kind, case .apply(.dictLookup, let lookup) = operands[0].kind {
            let held = try self.expression(lookup[0], scope), key = try self.expression(lookup[1], scope)
            return Translated(tla: .infix(.notIn, key.tla, .prefix(.domain, held.tla)), defined: Defined.all([held.defined, key.defined]))
        }
        switch expression.kind {
        case .bool(let value): return plain(.bool(value))
        case .int(let value):
            return plain(words == nil ? .int(value) : ConfiguredInteger.word(value))
        case .string(let value): return plain(.string(value))
        case .keyValue(let value): return plain(try key(value, configuration: false))
        case .none: return plain(nilValue(for: expression.type))
        case .enumCase(let index, let arguments):
            return try enumCase(expression, index, arguments, scope)
        case .isCase(let base, let index), .caseField(let base, let index, _):
            return try projectCase(expression, base, index, scope)
        case .allCases:
            guard case .array(.enumeration(let declared)) = expression.type else { throw ExportDefect("allCases without its enum") }
            return plain(.tuple(declared.cases.map { caseValue($0, of: declared) }))
        case .setLiteral(let elements), .arrayLiteral(let elements):
            var parts: [Translated] = []
            for element in elements { parts.append(try self.expression(element, scope)) }
            let isSet = if case .setLiteral = expression.kind { true } else { false }
            return Translated(tla: isSet ? .set(parts.map(\.tla)) : .tuple(parts.map(\.tla)), defined: Defined.all(parts.map(\.defined)))
        case .dictionaryLiteral(let parts):
            return try dictionaryLiteral(parts, scope)
        case .mapped(let variable, let collection, let body):
            return try mapped(variable, collection, body, scope)
        case .dictionaryFrom(let variable, let keys, let value):
            let domain = try self.expression(keys, scope), each = try self.expression(value, scope)
            let bound = names.locals[variable.index]
            return Translated(
                tla: .function(bound, in: domain.tla, each.tla),
                defined: Defined.all([domain.defined, Defined.forEach(bound, in: domain.tla, each.defined)]))
        case .record(let values):
            guard case .record(let declared) = expression.type else { throw ExportDefect("a record without its struct") }
            var parts: [Translated] = []
            for value in values { parts.append(try self.expression(value, scope)) }
            if declared.isTuple { return Translated(tla: .tuple(parts.map(\.tla)), defined: Defined.all(parts.map(\.defined))) }
            let named = zip(declared.fields, parts).map { ($0.name, $1.tla) }
            return Translated(tla: record(named), defined: Defined.all(parts.map(\.defined)))
        case .recordField(let base, let index):
            guard case .record(let declared) = base.type else { throw ExportDefect("a property of something that is not a struct") }
            let whole = try self.expression(base, scope)
            let part = declared.isTuple ? TLA.apply(whole.tla, [.int(index + 1)]) : .reading(whole.tla, declared.fields[index].name)
            return Translated(tla: part, defined: whole.defined)
        case .recordWith(let base, let index, let value):
            guard case .record(let declared) = base.type else { throw ExportDefect("a property of something that is not a struct") }
            let whole = try self.expression(base, scope), new = try self.expression(value, scope)
            return Translated(
                tla: declared.isTuple ? .except(whole.tla, index: .int(index + 1), new.tla)
                    : .replacing(whole.tla, declared.fields[index].name, new.tla),
                defined: Defined.all([whole.defined, new.defined]))
        case .apply(.rangeArray, let operands):
            return try range(operands[0], scope, as: .array)
        case .apply(.arrayElements, let operands), .apply(.rangeMembers, let operands):
            return try members(operands[0], scope)
        case .apply(.dictValues, let operands):
            let function = try insidePositions { () throws(ExportDefect) in try self.expression(operands[0], scope) }
            let key = position(around: [function.tla])
            return Translated(
                tla: .map(.apply(function.tla, [.name(key)]), key, in: .prefix(.domain, function.tla)), defined: function.defined)
        case .field(let id): return plain(scope.assigned[id.index] ?? current(id.index))
        case .constant(let id): return plain(.name(names.constants[id.index]))
        case .setting(let id): return plain(.name(names.settings[id.index]))
        case .parameter(let id): return plain(scope.parameters[id.index])
        case .enabled(let id, let arguments):
            return try enabled(model.actions[id.index], arguments, scope, relation: names.actions[id.index])
        case .memberEnabled(let id, let arguments):
            guard offers.indices.contains(id.index) else { throw ExportDefect("A member offer must precede its reader") }
            let offer = offers[id.index]
            return try enabled(model.memberOffers[id.index], arguments, scope, relation: offer.relation, safety: offer.safety)
        case .call(let id, let arguments):
            return try helperCall(id, arguments, scope)
        case .local(let id): return plain(scope.locals[id.index] ?? .name(names.locals[id.index]))
        case .apply(let op, let operands):
            return try operation(expression, op, operands, scope)
        case .conditional(let condition, let yes, let no):
            let test = try self.expression(condition, scope)
            let taken = try self.expression(yes, scope), other = try self.expression(no, scope)
            return Translated(
                tla: .ifThenElse(test.tla, taken.tla, other.tla),
                defined: Defined.all([test.defined, Defined.either(test.tla, taken.defined, other.defined)]))
        case .binding(let variable, let value, let body):
            let held = try self.expression(value, scope), rest = try self.expression(body, scope)
            let name = names.locals[variable.index]
            return Translated(
                tla: .letIn(name, held.tla, rest.tla),
                defined: Defined.all([held.defined, Defined.binding(name, held.tla, rest.defined)]))
        case .quantified(let quantifier, let variable, let collection, let body):
            return try quantified(quantifier, variable, collection, body, scope)
        }
    }

    private func plain(_ tla: TLA) -> Translated { Translated(tla: tla, defined: nil) }

    private func enumCase(_ expression: Expr, _ index: Int, _ arguments: [Expr], _ scope: Scope) throws(ExportDefect) -> Translated {
        guard case .enumeration(let declared) = expression.type else { throw ExportDefect("an enum case without its enum") }
        let item = declared.cases[index]
        guard declared.tagged else { return plain(caseValue(item, of: declared)) }
        var fields: [(String, TLA)] = []
        var defined: [TLA?] = []
        for (field, argument) in zip(item.fields, arguments) {
            let part = try self.expression(argument, scope)
            fields.append((field.name, part.tla))
            defined.append(part.defined)
        }
        if let tag = declared.tagField {
            let payload = item.tuplePayload ? [("values", TLA.tuple(fields.map(\.1)))] : fields
            return Translated(tla: record([(tag, .string(item.text))] + payload), defined: Defined.all(defined))
        }
        let payload = record(fields)
        return Translated(tla: .record([(try property(item.text), payload)]), defined: Defined.all(defined))
    }

    private func projectCase(_ expression: Expr, _ base: Expr, _ index: Int, _ scope: Scope) throws(ExportDefect) -> Translated {
        guard case .enumeration(let family) = base.type else { throw ExportDefect("Expected an enum") }
        let value = try self.expression(base, scope)
        let item = family.cases[index]
        if family.isUnion {
            let matches = try unionTest(value.tla, family, selecting: index)
            if case .caseField = expression.kind {
                return Translated(tla: value.tla, defined: Defined.all([value.defined, matches]))
            }
            return Translated(tla: matches, defined: value.defined)
        }
        let matches = family.tagged ? Self.hasTag(value.tla, item, in: family) : TLA.infix(.equal, value.tla, caseValue(item, of: family))
        if case .caseField(_, _, let field) = expression.kind {
            if family.tagField != nil {
                let part = item.tuplePayload ? TLA.apply(.field(value.tla, TLAName(known: "values")), [.int(field + 1)])
                    : TLA.reading(value.tla, item.fields[field].name)
                return Translated(tla: part, defined: Defined.all([value.defined, matches]))
            }
            let payload = TLA.field(value.tla, try property(item.text))
            return Translated(tla: .reading(payload, item.fields[field].name),
                defined: Defined.all([value.defined, matches]))
        }
        return Translated(tla: matches, defined: value.defined)
    }

    private func dictionaryLiteral(_ parts: [Expr], _ scope: Scope) throws(ExportDefect) -> Translated {
        var translated: [Translated] = []
        for part in parts { translated.append(try self.expression(part, scope)) }
        let pairs = stride(from: 0, to: parts.count, by: 2).map { TLA.infix(.functionPair, translated[$0].tla, translated[$0 + 1].tla) }
        // The empty tuple is the function with no keys.
        guard let first = pairs.first else { return plain(.tuple([])) }
        modules.insert(.tlc)
        var distinct: TLA?
        let keys = stride(from: 0, to: parts.count, by: 2).map { parts[$0] }
        // Swift traps when a literal repeats a key. Keys that are written out and differ cannot.
        if pairs.count > 1, !keys.allSatisfy(\.isWrittenOut) || Set(keys.map(\.kind)).count != keys.count {
            modules.insert(.finiteSets)
            modules.insert(.integers)
            let written = TLA.set(stride(from: 0, to: parts.count, by: 2).map { translated[$0].tla })
            distinct = .infix(.equal, .call(TLAName(known: "Cardinality"), [written]), .int(pairs.count))
        }
        return Translated(
            tla: pairs.dropFirst().reduce(first) { .infix(.functionMerge, $0, $1) },
            defined: Defined.all(translated.map(\.defined) + [distinct]))
    }

    private func mapped(_ variable: LocalID, _ collection: Expr, _ body: Expr, _ scope: Scope) throws(ExportDefect) -> Translated {
        let bound = names.locals[variable.index]
        if case .range = collection.type {
            return try range(collection, scope, as: .mapped(bound, self.expression(body, scope)))
        }
        if case .set = collection.type {
            let source = try self.expression(collection, scope)
            let each = try self.expression(body, scope)
            return Translated(
                tla: .map(each.tla, bound, in: source.tla),
                defined: Defined.all([source.defined, Defined.forEach(bound, in: source.tla, each.defined)]))
        }
        // A sequence keeps its positions: the new one has the mapped element at each.
        modules.insert(.sequences)
        let source = try insidePositions { () throws(ExportDefect) in try self.expression(collection, scope) }
        let each = try insidePositions { () throws(ExportDefect) -> Translated in try self.expression(body, scope) }
        let position = self.position(around: [source.tla, each.tla])
        let positions = TLA.prefix(.domain, source.tla)
        let element = TLA.apply(source.tla, [.name(position)])
        return Translated(
            tla: .function(position, in: positions, .letIn(bound, element, each.tla)),
            defined: Defined.all([
                source.defined, Defined.forEach(position, in: positions, Defined.binding(bound, element, each.defined))
            ]))
    }

    func memberOffer(_ parameters: [TLAName], relation: TLA, defined: TLA?) -> [TLADeclaration] {
        let name = fresh("memberOffer")
        let safety = defined.map { _ in fresh("memberOfferDefined") }
        offers.append((name, safety))
        var declarations: [TLADeclaration] = [.define(name, parameters: parameters, as: relation)]
        if let defined, let safety { declarations.append(.define(safety, parameters: parameters, as: defined)) }
        return declarations
    }

    private func enabled(
        _ action: Model.Action, _ arguments: [Expr], _ scope: Scope, relation: TLAName, safety: TLAName? = nil
    ) throws(ExportDefect) -> Translated {
        var values: [TLA] = []
        var defined: [TLA?] = []
        var allowed: [TLA] = []
        for (argument, parameter) in zip(arguments, action.parameters) {
            let part = try self.expression(argument, scope)
            defined.append(part.defined)
            // The argument sees previous assignments. The action and its domain
            // see the state from which this step started.
            if case .members(let members) = parameter.domain {
                let domain = try self.members(members, .init(parameters: values))
                defined.append(domain.defined)
                allowed.append(.infix(.isIn, part.tla, domain.tla))
            }
            values.append(part.tla)
        }
        var query = TLA.prefix(.enabled, .call(relation, values))
        // An offer has no independent action check. Its guards and assertions
        // matter only when a property demands an in-domain binding.
        let safe = safety.map { TLA.call($0, values) }
        if let safe { query = .ifThenElse(safe, query, .bool(false)) }
        if allowed.isEmpty {
            defined.append(safe)
        } else {
            let permits = TLA.conjunction(allowed)
            query = .ifThenElse(permits, query, .bool(false))
            defined.append(Defined.when(permits, safe))
        }
        return Translated(tla: query, defined: Defined.all(defined))
    }

    /// Whether a step moves: it changes a field other than the requests each turn clears first, or it makes a request.
    /// A step that only clears the requests the step before made changes nothing, as the Swift checker reads it
    /// (`StateMachine._moves`). Without requests, any change is a move.
    func moves() -> TLA? {
        guard let effects = model.fields.firstIndex(where: { $0.storage == .effects }) else { return nil }
        let said = TLA.infix(.notEqual, current(effects, primed: true), .tuple([]))
        let others = model.fields.indices.filter { $0 != effects }.map { TLA.name(names.fields[$0]) }
        guard !others.isEmpty else { return said }
        let kept = others.count == 1 ? others[0] : .tuple(others)
        return .infix(.or, .prefix(.not, .prefix(.unchanged, kept)), said)
    }

    private func helperCall(_ id: HelperID, _ arguments: [Expr], _ scope: Scope) throws(ExportDefect) -> Translated {
        var parts: [Translated] = []
        for argument in arguments { parts.append(try self.expression(argument, scope)) }
        // Arguments above retain their individual endpoint bindings. Only implicit self
        // changes here. Nested calls inherit the ordinary assigned-field environment.
        var scope = scope
        if scope.postStateReceiver {
            for index in reads[id.index] { scope.assigned[index] = scope.parameters[index] }
            scope.postStateReceiver = false
        }
        if let helper = recursive[id.index] { return try recursiveCall(id.index, helper, parts, scope) }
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
            defined: Defined.all(parts.map(\.defined) + [traps ? helperSafety(id.index, values) : nil]))
    }

    private func nilValue(for type: ModelType) -> TLA {
        let encoding = NilEncoding(name: names.none, isString: type.usesStringNil)
        if !encoding.isString { usesNone = true }
        return encoding.value
    }

    private func operation(_ expression: Expr, _ op: Op, _ operands: [Expr], _ scope: Scope) throws(ExportDefect) -> Translated {
        // A membership test compares the bounds. Enumerating 0...Int.max is
        // infeasible and converting a half-open upper bound to its predecessor
        // would overflow at Int.min. Form the range before reading the candidate.
        if let words, op == .setContains, case .apply(.rangeMembers, let ranges) = operands[0].kind,
            case .apply(let kind, let bounds) = ranges[0].kind, kind == .closedRange || kind == .halfOpenRange {
            let lower = try self.expression(bounds[0], scope)
            let upper = try self.expression(bounds[1], scope)
            let candidate = try self.expression(operands[1], scope)
            let le = TLAName(known: words.lessEqual)
            let end = kind == .closedRange ? le : TLAName(known: words.less)
            let ordered: TLA? = ranges[0].hasOrderedBounds ? nil : .call(le, [lower.tla, upper.tla])
            let inside = TLA.infix(.and, .call(le, [lower.tla, candidate.tla]), .call(end, [candidate.tla, upper.tla]))
            return Translated(tla: inside, defined: Defined.all([lower.defined, upper.defined, ordered, candidate.defined]))
        }
        if words != nil, op == .closedRange || op == .halfOpenRange {
            throw ExportDefect("Cannot store a range with 64-bit integer bounds")
        }
        // A written signed literal is one operand. Do not add a separate,
        // impossible negation failure ahead of its containing operation.
        if words != nil, op == .intNegate, let value = expression.writtenNumber {
            return .init(tla: ConfiguredInteger.word(value), defined: nil)
        }
        if let words, expression.dividesByMinusOne {
            return words.dividedByMinusOne(try self.expression(operands[0], scope))
        }
        if op == .setFlatten, let product = try recordProduct(operands[0], scope) { return product }
        // A forced union view already has a definedness test on its payload.
        if op == .optionalUnwrap, let payload = operands[0].unionProjection {
            return try self.expression(payload, scope)
        }
        let optional = op == .dictLookup ? expression.type : operands.first?.type ?? expression.type
        let rule = op.rule(none: NilEncoding(name: names.none, isString: optional.usesStringNil))
        if let module = rule.module { modules.insert(module) }
        let wordDivision = words != nil && (op == .intDivide || op == .intRemainder)
        if let needed = rule.prelude, !wordDivision, !(words != nil && op == .intAbsolute) { prelude.insert(needed) }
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
        if wordDivision, let words {
            needsWordDivision = true
            return words.division(values, remainder: op == .intRemainder, defined: operandsDefined)
        }
        if op == .mapSum, let present = rule.definedWhen?(values) {
            let missing = OrderedFailure.record(TLA.tuple([.string("functionArgumentOutsideDomain"), .tuple([])]).syntax)
            let domain = reportingFailures ? present.reporting(missing) : present
            if let words {
                if reportingFailures { modules.insert(.sequences) }
                return words.sum(values, domain: domain, defined: operandsDefined, reporting: reportingFailures)
            }
            return Translated(tla: rule.tla(values), defined: Defined.all([operandsDefined, domain]))
        }
        if let encoded = words?.operation(op, values, defined: operandsDefined) { return encoded }
        // A disjunction in an action gives TLC two ways to step. Keep an
        // enabledness query behind its Swift guard, including calls through helpers.
        if op == .or || op == .and {
            let rhs = operands[1]
            let asks = !rhs.queriedActions.isEmpty || rhs.calledHelpers.contains { !queries[$0].isEmpty }
                || (!offers.isEmpty && (!rhs.queriedMembers.isEmpty || rhs.calledHelpers.contains { !memberQueries[$0].isEmpty }))
            if op == .or, asks || parts[1].defined != nil {
                return Translated(tla: .ifThenElse(values[0], .bool(true), values[1]), defined: operandsDefined)
            }
            if op == .and, asks {
                return Translated(tla: .ifThenElse(values[0], values[1], .bool(false)), defined: operandsDefined)
            }
        }
        // `1...3`: both bounds are written numbers in order, so there is nothing to ask.
        if expression.hasOrderedBounds {
            return Translated(tla: rule.tla(values), defined: operandsDefined)
        }
        var safe = rule.definedWhen?(values)
        if reportingFailures {
            switch op {
            case .intDivide, .intRemainder:
                safe = safe?.reporting(.record(TLA.tuple([.string("divisionByZero"), .tuple([values[1]])]).syntax))
            case .dictValue:
                safe = safe?.reporting(.record(TLA.tuple([.string("missingKey"), .tuple([values[1]])]).syntax))
            default: break
            }
        }
        return Translated(tla: rule.tla(values), defined: Defined.all([operandsDefined, safe]))
    }

    private func quantified(
        _ quantifier: Expr.Quantifier, _ variable: LocalID, _ collection: Expr, _ body: Expr, _ scope: Scope
    ) throws(ExportDefect) -> Translated {
        if quantifier == .filter, case .apply(.setFlatten, let parts) = collection.kind,
           let product = try recordProduct(parts[0], scope, filtering: (variable, body)) {
            return product
        }
        let domain = try members(collection, scope)
        let inner = try self.expression(body, scope)
        let bound = names.locals[variable.index]
        let defined = Defined.all([domain.defined, Defined.forEach(bound, in: domain.tla, inner.defined)])
        // An array keeps its order and counts an element as often as it is there, which the
        // set of its elements does not. `SelectSeq` keeps both.
        if case .array = collection.type, [.filter, .countWhere].contains(quantifier) {
            modules.insert(.sequences)
            let kept = TLA.call(TLAName(known: "SelectSeq"), [try self.expression(collection, scope).tla, .lambda([bound], inner.tla)])
            return Translated(tla: quantifier == .filter ? kept : .call(TLAName(known: "Len"), [kept]), defined: defined)
        }
        switch quantifier {
        case .allSatisfy: return Translated(tla: .quantified(.forAll, bound, in: domain.tla, inner.tla), defined: defined)
        case .containsWhere: return Translated(tla: .quantified(.exists, bound, in: domain.tla, inner.tla), defined: defined)
        case .filter: return Translated(tla: .filter(bound, in: domain.tla, inner.tla), defined: defined)
        case .countWhere:
            modules.insert(.finiteSets)
            return Translated(tla: .call(TLAName(known: "Cardinality"), [.filter(bound, in: domain.tla, inner.tla)]), defined: defined)
        case .choose:
            let matches = TLA.filter(bound, in: domain.tla, inner.tla)
            guard let element = collection.type.element else { throw ExportDefect("a choice from a collection with no element type") }
            var nonempty = TLA.infix(.notEqual, matches, .set([]))
            if reportingFailures {
                nonempty = nonempty.reporting(.record(TLA.tuple([.string("noSatisfyingChoice"), .tuple([])]).syntax))
            }
            if element == .int, words == nil {
                modules.insert(.integers)
                prelude.insert(.minimum)
                return Translated(tla: .call(Prelude.minimum.name, [matches]), defined: Defined.all([defined, nonempty]))
            }
            if let least = leastChoice(matches, element: element) {
                if element == .string {
                    modules.insert(.sequences)
                    prelude.insert(.utf8)
                }
                if element != .bool { modules.insert(.integers) }
                return Translated(tla: least, defined: Defined.all([defined, nonempty]))
            }
            // Without a formal order for this shape, require the result to
            // be independent of enumeration order.
            modules.insert(.finiteSets)
            modules.insert(.integers)
            let count = TLA.call(TLAName(known: "Cardinality"), [matches])
            return Translated(tla: .choose(bound, in: domain.tla, inner.tla),
                defined: Defined.all([defined, .infix(.equal, count, .int(1))]))
        }
    }

    private static func hasTag(_ value: TLA, _ item: ModelType.Enumeration.Case, in family: ModelType.Enumeration) -> TLA {
        if let tag = family.tagField {
            return .infix(.equal, .reading(value, tag), .string(item.text))
        }
        let matches = TLA.infix(.equal, .prefix(.domain, value), .set([.string(item.text)]))
        guard family.cases.contains(where: { $0.text == item.text && $0 != item }) else { return matches }
        // Overloads share a base name. Inspect their argument labels only after the outer field exists.
        let payload = TLA.reading(value, item.text)
        let labels = TLA.set(item.fields.map { .string(Name.unescaped($0.name)) })
        return .ifThenElse(matches, .infix(.equal, .prefix(.domain, payload), labels), .bool(false))
    }

    func property(_ name: String) throws(ExportDefect) -> TLAName {
        guard let checked = TLAName(name) else { throw ExportDefect("`\(name)` is not a TLA+ identifier") }
        return checked
    }

    private enum RangeUse {
        case members
        case array
        case mapped(TLAName, Translated)
    }

    /// Keep a range's bounds when it is stored. Use an interval to test membership and
    /// an ascending sequence when Swift observes order. A literal needs no intermediate record.
    private func range(_ value: Expr, _ scope: Scope, as use: RangeUse) throws(ExportDefect) -> Translated {
        guard case .range(let bounds) = value.type else { throw ExportDefect("Expected an integer range") }
        modules.insert(.integers)
        if let words {
            guard case .members = use, case .apply(let op, let limits) = value.kind, op == .closedRange || op == .halfOpenRange,
                let lower = limits[0].writtenNumber, let upper = limits[1].writtenNumber else {
                throw ExportDefect("A 64-bit range requires literal bounds and can only be enumerated as a set")
            }
            return plain(try words.members(from: lower, to: upper, closed: bounds == .closed, index: fresh("offset")))
        }
        let lower: TLA, upper: TLA, defined: TLA?
        if case .apply(let op, let limits) = value.kind, op == .closedRange || op == .halfOpenRange {
            let low = try expression(limits[0], scope), high = try expression(limits[1], scope)
            lower = low.tla
            upper = high.tla
            let orderedBounds = value.hasOrderedBounds ? nil : op.rule.definedWhen?([lower, upper])
            defined = Defined.all([low.defined, high.defined, orderedBounds])
        } else {
            let stored = try expression(value, scope)
            lower = Op.lowerBound.rule.tla([stored.tla])
            upper = Op.upperBound.rule.tla([stored.tla])
            defined = stored.defined
        }
        let last = bounds == .closed ? upper : TLA.infix(.minus, upper, .int(1))
        let members = TLA.infix(.range, lower, last)
        if case .members = use { return Translated(tla: members, defined: defined) }

        let width = TLA.infix(.minus, upper, lower)
        let count = bounds == .closed ? TLA.infix(.plus, width, .int(1)) : width
        let positions = TLA.infix(.range, .int(1), count)
        let index = fresh("index")
        let element = TLA.infix(.plus, lower, .infix(.minus, .name(index), .int(1)))
        if case .mapped(let bound, let each) = use {
            return Translated(tla: .function(index, in: positions, .letIn(bound, element, each.tla)),
                defined: Defined.all([defined, Defined.forEach(bound, in: members, each.defined)]))
        }
        return Translated(tla: .function(index, in: positions, element), defined: defined)
    }

    /// The members of a collection as a TLA+ set. A set is itself; a sequence is a function, so
    /// its elements are collected.
    func members(_ collection: Expr, _ scope: Scope) throws(ExportDefect) -> Translated {
        if case .range = collection.type { return try range(collection, scope, as: .members) }
        guard case .array = collection.type else { return try expression(collection, scope) }
        if case .mapped(let variable, let source, let body) = collection.kind, case .range = source.type {
            let domain = try members(source, scope)
            let inner = try expression(body, scope)
            let bound = names.locals[variable.index]
            return Translated(tla: .map(inner.tla, bound, in: domain.tla),
                defined: Defined.all([domain.defined, Defined.forEach(bound, in: domain.tla, inner.defined)]))
        }
        if case .quantified(.filter, let variable, let source, let body) = collection.kind,
            case .apply(.rangeArray, let operands) = source.kind {
            let domain = try members(operands[0], scope)
            let inner = try expression(body, scope)
            let bound = names.locals[variable.index]
            return Translated(tla: .filter(bound, in: domain.tla, inner.tla),
                defined: Defined.all([domain.defined, Defined.forEach(bound, in: domain.tla, inner.defined)]))
        }
        if case .allCases = collection.kind {
            guard let element = collection.type.element else { throw ExportDefect("allCases of a type with no element type") }
            return Translated(tla: try values(of: element), defined: nil)
        }
        if case .arrayLiteral(let elements) = collection.kind {
            var parts: [Translated] = []
            for element in elements { parts.append(try expression(element, scope)) }
            return Translated(tla: .set(parts.map(\.tla)), defined: Defined.all(parts.map(\.defined)))
        }
        let sequence = try insidePositions { () throws(ExportDefect) in try self.expression(collection, scope) }
        let position = self.position(around: [sequence.tla])
        return Translated(
            tla: .map(.apply(sequence.tla, [.name(position)]), position, in: .prefix(.domain, sequence.tla)), defined: sequence.defined)
    }

    /// A starting value can depend on an earlier initial choice. Check its
    /// precondition in each branch, before evaluating the value. Filtering out
    /// branches with a false precondition would hide a Swift trap.
    func initial(_ part: Translated, field: TLAName, readsState: Bool, assumed: inout [TLA]) -> TLA {
        guard let defined = part.defined else { return part.tla }
        if !readsState {
            assumed.append(defined)
            return part.tla
        }
        modules.insert(.tlc)
        let failure = TLA.call(TLAName(known: "Assert"), [.bool(false), .string("Invalid starting value for " + field.text)])
        return .ifThenElse(defined, part.tla, failure)
    }

    /// A constant evaluated before any state exists. Collect its precondition as an `ASSUME`.
    func fixed(_ expression: Expr, _ assumed: inout [TLA], _ scope: Scope = .init()) throws(ExportDefect) -> TLA {
        let translated = try self.expression(expression, scope)
        if let defined = translated.defined { assumed.append(defined) }
        return translated.tla
    }

    private var made = 0
    private var openPositions = 0

    /// The variable for a loop over positions whose source and body are `inside`: `i`, or a fresh name inside another
    /// such loop or when `inside` already uses `i`. A state an earlier statement wrote is placed inside as it was
    /// translated, with its own loops.
    func position(around inside: [TLA]) -> TLAName {
        let used = inside.contains { part in
            part.syntax.tokens(viewMode: .sourceAccurate).contains { $0.text == names.position.text }
        }
        return openPositions == 0 && !used ? names.position : fresh("i")
    }

    /// Translates the body of a loop that binds a position, so a loop inside it binds another name.
    func insidePositions<Result>(_ body: () throws(ExportDefect) -> Result) throws(ExportDefect) -> Result {
        openPositions += 1
        defer { openPositions -= 1 }
        return try body()
    }

    /// A name the module does not use yet, for a variable the export binds itself.
    func fresh(_ wanted: String) -> TLAName {
        while true {
            made += 1
            if let name = TLAName(made == 1 ? wanted : "\(wanted)\(made)"), !names.taken.contains(name.text) { return name }
        }
    }

    private var predicates: [ModelType.Enumeration: TLAName] = [:]
    private(set) var typeDeclarations: [TLADeclaration] = []

    private func tagged(_ value: TLA, _ declared: ModelType.Enumeration) throws(ExportDefect) -> TLA {
        // Only project a case after checking its domain. Cases can have unrelated field types.
        var other = TLA.bool(false)
        for index in declared.cases.indices.reversed() {
            let item = declared.cases[index]
            let matches = Self.hasTag(value, item, in: declared)
            if let tag = declared.tagField {
                let fields = declared.payload(index)
                let labels = item.tuplePayload ? ["values"] : fields.map { Name.unescaped($0.name) }
                let keys = TLA.infix(.equal, .prefix(.domain, value), .set(([tag] + labels).map { .string($0) }))
                var checks = [keys]
                if item.tuplePayload {
                    let tuple = TLA.field(value, TLAName(known: "values"))
                    checks += try tupleChecks(tuple, fields: fields)
                } else {
                    for field in fields { checks.append(try belongs(.reading(value, field.name), to: field.type)) }
                }
                let valid = checks.dropFirst().reduce(keys) { TLA.infix(.and, $0, $1) }
                other = .ifThenElse(matches, valid, other)
                continue
            }
            let payload = TLA.reading(value, item.text)
            let valid = try item.fields.isEmpty ? TLA.infix(.equal, payload, .tuple([]))
                : belongs(payload, to: .record(.init(name: item.name, fields: declared.payload(index))))
            other = .ifThenElse(matches, valid, other)
        }
        return other
    }

    private func tupleChecks(_ tuple: TLA, fields: [ModelType.Record.Field]) throws(ExportDefect) -> [TLA] {
        modules.insert(.sequences)
        var checks = [TLA.infix(.equal, .call(TLAName(known: "Len"), [tuple]), .int(fields.count))]
        for (offset, field) in fields.enumerated() {
            checks.append(try belongs(.apply(tuple, [.int(offset + 1)]), to: field.type))
        }
        return checks
    }

    /// Whether `value` is a value of the type, for `TypeOK`. A type whose values form a set TLC
    /// can test membership in is written `value \in S`; a dictionary may have any of its keys,
    /// so it is tested key by key.
    func belongs(_ value: TLA, to type: ModelType) throws(ExportDefect) -> TLA {
        if let words, type == .int { return .call(TLAName(known: words.inRange), [value]) }
        let holdsWords = words != nil && (type == .set(.int) || type == .array(.int))
        guard type.needsStructuralCheck || holdsWords else { return .infix(.isIn, value, try values(of: type)) }
        switch type {
        case .range:
            let lower = Op.lowerBound.rule.tla([value]), upper = Op.upperBound.rule.tla([value])
            let record = TLA.infix(.isIn, value, try values(of: type))
            return .infix(.and, record, .infix(.lessOrEqual, lower, upper))
        case .bool, .int, .string, .identifier, .key: return .infix(.isIn, value, try values(of: type))
        case .enumeration(let declared):
            if declared.isUnion { return try unionTest(value, declared) }
            guard declared.recursive else { return try tagged(value, declared) }
            if let predicate = predicates[declared] { return .call(predicate, [value]) }
            let predicate = fresh("IsRecursiveValue")
            let parameter = fresh("item")
            predicates[declared] = predicate
            let body = try tagged(.name(parameter), declared)
            typeDeclarations.append(.recursive(predicate, arity: 1))
            typeDeclarations.append(.define(predicate, parameters: [parameter], as: body))
            return .call(predicate, [value])
        case .recursiveEnum: preconditionFailure("An indirect payload is resolved in its enum")
        case .optional(let wrapped):
            return .infix(.or, .infix(.equal, value, nilValue(for: type)), try belongs(value, to: wrapped))
        case .set(let element):
            let each = fresh("member")
            return .quantified(.forAll, each, in: value, try belongs(.name(each), to: element))
        case .array(let element):
            let each = fresh("position")
            modules.formUnion([.integers, .sequences])
            let domain = TLA.prefix(.domain, value)
            let indices = TLA.infix(.range, .int(1), .call(TLAName(known: "Len"), [value]))
            let elements = TLA.quantified(.forAll, each, in: domain, try belongs(.apply(value, [.name(each)]), to: element))
            return .infix(.and, .infix(.equal, domain, indices), elements)
        case .dictionary(let key, let held), .totalMap(let key, let held):
            let each = fresh("key")
            let both = TLA.infix(.and, try belongs(.name(each), to: key), try belongs(.apply(value, [.name(each)]), to: held))
            return .quantified(.forAll, each, in: .prefix(.domain, value), both)
        case .record(let declared):
            var parts: [TLA] = []
            if declared.isTuple {
                parts = try tupleChecks(value, fields: declared.fields)
            } else {
                for field in declared.fields { parts.append(try belongs(.reading(value, field.name), to: field.type)) }
            }
            let fields = parts.dropFirst().reduce(parts[0]) { TLA.infix(.and, $0, $1) }
            guard !declared.isTuple, declared.fieldNamesForSet == nil else { return fields }
            let keys = TLA.set(declared.fields.map { .string(Name.unescaped($0.name)) })
            return .ifThenElse(.infix(.equal, .prefix(.domain, value), keys), fields, .bool(false))
        }
    }

    /// The set of all values of a type. Only for a type that holds no dictionary.
    func values(of type: ModelType) throws(ExportDefect) -> TLA {
        switch type {
        case .recursiveEnum: preconditionFailure("An indirect payload is resolved in its enum")
        case .range: return .recordSet([(TLAName(known: "lowerBound"), try values(of: .int)), (TLAName(known: "upperBound"), try values(of: .int))])
        case .bool: return .name(TLAName(known: "BOOLEAN"))
        case .int:
            modules.insert(.integers)
            return .name(TLAName(known: "Int"))
        case .string: return .name(TLAName(known: "STRING"))
        // The pool of ids a check takes, a constant set of model values: `HubLightIDs`.
        case .key(let parameter):
            guard let index = model.keyParameters.firstIndex(of: parameter) else {
                preconditionFailure("The key type \(parameter) is no parameter of the model")
            }
            return .name(names.keys[index])
        case .identifier(let model):
            guard let index = names.poolDefinitions.firstIndex(where: { $0.model == model }) else {
                throw ExportDefect("Missing pool for MemberID<\(model)>")
            }
            return .name(names.pools[index])
        case .enumeration(let declared): return .set(declared.cases.map { caseValue($0, of: declared) })
        case .dictionary(let key, let value), .totalMap(let key, let value):
            // Not every dictionary: only those with every key. `belongs` does not come here.
            return .functionSet(try values(of: key), try values(of: value))
        case .record(let declared):
            // Only the structural membership test sees a record with contextual keys.
            // `belongs` checks a record with a TLA+ word for a field by its fields, so a set of such records is never written.
            guard let labels = declared.fieldNamesForSet else { preconditionFailure("The set of records with a TLA+ word for a field") }
            var fields: [(TLAName, TLA)] = []
            for (label, field) in zip(labels, declared.fields) { fields.append((label, try values(of: field.type))) }
            return .recordSet(fields)
        case .optional(let wrapped):
            return .infix(.union, try values(of: wrapped), .set([nilValue(for: type)]))
        case .set(let element): return .prefix(.powerSet, try values(of: element))
        case .array(let element):
            modules.insert(.sequences)
            return .call(TLAName(known: "Seq"), [try values(of: element)])
        }
    }
}

extension ModelType {
    /// Dictionaries and tagged cases need a membership test at the actual value.
    var needsStructuralCheck: Bool {
        switch self {
        case .bool, .int, .string, .recursiveEnum, .identifier, .key: false
        case .enumeration(let declared): declared.tagged
        case .dictionary, .totalMap, .range: true
        case .set(let inner), .array(let inner), .optional(let inner): inner.needsStructuralCheck
        case .record(let declared):
            declared.isTuple || declared.fieldNamesForSet == nil || declared.fields.contains { $0.type.needsStructuralCheck }
        }
    }
}

extension Expr {
    var dividesByMinusOne: Bool {
        guard case .apply(.intDivide, let operands) = kind else { return false }
        return operands[1].writtenNumber == -1
    }

    fileprivate var hasOrderedBounds: Bool {
        guard case .apply(let op, let limits) = kind, op == .closedRange || op == .halfOpenRange,
            let lower = limits[0].writtenNumber, let upper = limits[1].writtenNumber else { return false }
        return lower <= upper
    }

    /// The value of `3` or `-3` as written.
    var writtenNumber: Int? {
        switch kind {
        case .int(let value): value
        case .apply(.intNegate, let operands): operands[0].writtenNumber.flatMap { $0 == .min ? nil : -$0 }
        default: nil
        }
    }
}
