import SwiftTLACheckedModel
import SwiftTLAIntegerEncoding

extension Int {
    /// TLC parses natural literals up to 2^31 - 1, and a negative number is the negation of one.
    var fitsTLCLiteral: Bool { magnitude <= Int32.max }
}

extension Model {
    /// TLC only parses natural literals up to 2^31 - 1. Once one literal needs
    /// words, every Swift Int in the same expression or state must use them.
    func integerEncoding(_ names: Names, inheritedWords: Bool) throws(ExportDefect) -> ConfiguredInteger? {
        var wide = inheritedWords, subtraction = false, multiplication = false
        var unsupported: String?
        func visit(_ value: Expr) {
            switch value.kind {
            case .int(let n): if !n.fitsTLCLiteral { wide = true }
            case .apply(let operation, _):
                switch operation {
                case .intSubtract, .intNegate, .intAbsolute, .intDivide, .intRemainder: subtraction = true
                case .intMultiply: multiplication = true
                case .intAdd, .intLess, .intLessOrEqual, .intGreater, .intGreaterOrEqual, .intMinimum, .intMaximum,
                    .and, .or, .not, .equal, .notEqual, .setContains, .setIsEmpty, .setUnion, .setSubtracting, .arrayAppending,
                    .arrayReversed, .arrayDroppingFirst, .arrayCount, .arraySubscript, .mapSum,
                    .closedRange, .halfOpenRange, .rangeMembers: break
                default: unsupported = "\(operation)"
                }
            case .quantified(.countWhere, _, _, _): unsupported = "count(where:)"
            default: break
            }
            value.children.forEach(visit)
        }
        for field in fields {
            switch field.start {
            case .value(let value), .anyOf(let value): visit(value)
            }
        }
        for setting in settings { if let value = setting.value { visit(value) } }
        for constant in constants { visit(constant.value) }
        for helper in helpers { visit(helper.value) }
        for parameter in actions.flatMap(\.parameters) + memberOffers.flatMap(\.parameters) + temporals.flatMap(\.parameters) {
            if case .members(let domain) = parameter.domain { visit(domain) }
        }
        // A literal rejection ends the path. Keep looking for wide literals so the
        // encoding choice agrees with the sequencer, but ignore unreachable operators.
        func visitBody(_ statements: [Stmt]) {
            for (index, statement) in statements.enumerated() {
                switch statement {
                case .branch(let test, let yes, let no, _):
                    visit(test)
                    visitBody(yes)
                    visitBody(no)
                case .when(let test, _) where test.kind == .bool(false):
                    let reached = unsupported
                    for rest in statements.dropFirst(index + 1) { rest.expressions.forEach(visit) }
                    unsupported = reached
                    return
                default: statement.expressions.forEach(visit)
                }
            }
        }
        for action in actions { visitBody(action.body) }
        for offer in memberOffers { visitBody(offer.body) }
        for take in takes { visitBody(take.body) }
        for claim in claims { visit(claim.condition) }
        for symmetry in symmetries { symmetry.domains.forEach(visit) }
        func visitTemporal(_ shape: Temporal.Shape) {
            switch shape {
            case .all(let children): children.forEach(visitTemporal)
            case .alwaysStep(let selected, _, _, let predicate): visit(selected); visit(predicate)
            case .conditional(let test, let yes, let no): visit(test); visitTemporal(yes); visitTemporal(no)
            default: shape.conditions.forEach(visit)
            }
        }
        for temporal in temporals { visitTemporal(temporal.shape) }
        // An INSTANCE substitutes expressions directly. Any wide literal in
        // either module requires words throughout the refinement tree.
        for refinement in refinements {
            (refinement.settings + refinement.fields).forEach(visit)
            if !wide {
                let target = refinement.target
                wide = try target.integerEncoding(Names(target), inheritedWords: false) != nil
            }
        }
        guard wide else { return nil }

        // Ranges, indexes, sizes and recursion bounds use TLC integers internally.
        // Never feed them a tuple or mix integer representations across an INSTANCE.
        if let unsupported { throw ExportDefect("Cannot export \(unsupported) with 64-bit integers") }
        for index in helpers.indices {
            guard let edge = helpers[index].recursiveEdge(at: index, helper: { helpers[$0] }) else { continue }
            // A smaller substructure needs no runtime integer comparison.
            // Set cardinalities are ordinary TLC integers even for sets of words.
            switch edge.rule {
            case .subtree, .subtracting, .checkedByPeer: break
            default: throw ExportDefect("64-bit integers with this recursion bound are unsupported")
            }
        }
        for field in fields {
            switch field.type {
            case .bool, .int, .string, .identifier, .set(.int), .set(.bool), .array(.int): break
            case .dictionary(.int, .int), .totalMap(.int, .int): break
            case .enumeration(let family) where !family.tagged && !family.isUnion: break
            default: throw ExportDefect("Cannot export \(field.name.swift) with 64-bit integers")
            }
        }
        var prefix = "__SwiftInt"
        while names.taken.contains(where: { $0.hasPrefix(prefix) }) { prefix += "_" }
        return ConfiguredInteger(prefix: prefix, hasSubtraction: subtraction, hasMultiplication: multiplication)
    }
}

extension ConfiguredInteger {
    static func word(_ value: Int) -> TLA { TLA(literalSyntax(value), .closed) }

    /// Sequence lengths and range offsets fit in the low two limbs.
    private static func natural(_ value: TLA) -> TLA {
        .tuple([TLA(marker, .closed), .int(0), .int(0),
            .infix(.integerDivision, value, .int(65536)), .infix(.modulus, value, .int(65536))])
    }

    /// TLC enumerates ordinary offsets. The Swift values are words even when
    /// both bounds happen to fit in a TLC integer. The last sum is at most upper.
    func members(from lower: Int, to upper: Int, closed: Bool, index: TLAName) throws(ExportDefect) -> TLA {
        let (width, overflow) = upper.subtractingReportingOverflow(lower)
        guard !overflow, width >= 0, width <= Int(Int32.max) - (closed ? 1 : 0) else {
            throw ExportDefect("The 64-bit range must be ordered and its size must fit in a TLC integer")
        }
        let count = closed ? width + 1 : width
        if count == 0 { return .set([]) }
        let offset = Self.natural(.name(index))
        let word = TLA.call(TLAName(known: add), [Self.word(lower), offset])
        return .map(word, index, in: .infix(.range, .int(0), .int(count - 1)))
    }

    /// The arithmetic and the guard use the same operands, after earlier Swift
    /// assignments have been substituted. Sequencer scopes the guard to this path.
    /// Swift traps on Int.min / -1. The word subtraction checks the same bound,
    /// but the report must identify division and keep both original operands.
    func dividedByMinusOne(_ number: Translator.Translated) -> Translator.Translated {
        let arguments = [Self.word(0), number.tla]
        let safe = TLA.call(TLAName(known: canSubtract), arguments).reporting(.overflow("division", [number.tla, Self.word(-1)]))
        return .init(tla: .call(TLAName(known: subtract), arguments), defined: Defined.all([number.defined, safe]))
    }

    func operation(_ op: Op, _ values: [TLA], defined: TLA?) -> Translator.Translated? {
        func call(_ name: String, _ arguments: [TLA]) -> TLA { .call(TLAName(known: name), arguments) }
        func checked(_ name: String, _ test: String, _ operation: String, _ arguments: [TLA]) -> Translator.Translated {
            let safe = call(test, arguments).reporting(.overflow(operation, values))
            return .init(tla: call(name, arguments), defined: Defined.all([defined, safe]))
        }
        let value: TLA
        switch op {
        case .arrayCount:
            value = Self.natural(call("Len", values))
        case .arraySubscript:
            // Compare all four limbs before using the low pair as a TLC index.
            let index = values[1]
            let size = Self.natural(call("Len", [values[0]]))
            let inside = TLA.infix(.and, call(lessEqual, [Self.word(0), index]), call(less, [index, size]))
            let high = TLA.infix(.times, .apply(index, [.int(4)]), .int(65536))
            let offset = TLA.infix(.plus, high, .apply(index, [.int(5)]))
            let item = TLA.apply(values[0], [.infix(.plus, offset, .int(1))])
            return .init(tla: item, defined: Defined.all([defined, inside]))
        case .intAdd: return checked(add, canAdd, "addition", values)
        case .intSubtract: return checked(subtract, canSubtract, "subtraction", values)
        case .intMultiply: return checked(multiply, canMultiply, "multiplication", values)
        case .intNegate: return checked(subtract, canSubtract, "negation", [Self.word(0), values[0]])
        case .intAbsolute:
            let negative = checked(subtract, canSubtract, "negation", [Self.word(0), values[0]])
            return .init(tla: .ifThenElse(call(less, [values[0], Self.word(0)]), negative.tla, values[0]), defined: negative.defined)
        case .intLess: value = call(less, values)
        case .intLessOrEqual: value = call(lessEqual, values)
        case .intGreater: value = call(greater, values)
        case .intGreaterOrEqual: value = call(greaterEqual, values)
        case .intMinimum: value = .ifThenElse(call(less, values), values[0], values[1])
        case .intMaximum: value = .ifThenElse(call(greater, values), values[0], values[1])
        default: return nil
        }
        return .init(tla: value, defined: defined)
    }
}

extension ConfiguredInteger {
    var sumOperands: TLAName { TLAName(known: prefix + "SumOperands") }

    /// The native error retains the sorted operands. Remove a key per step so
    /// two different keys with the same value still contribute two operands.
    func sortedSumOperands(fresh: (String) -> TLAName) -> TLADeclaration {
        let d = fresh("d"), s = fresh("s"), k = fresh("k"), i = fresh("i"), j = fresh("j")
        func value(_ key: TLAName) -> TLA { .apply(.name(d), [.name(key)]) }
        let least = TLA.quantified(.forAll, j, in: .name(s), .call(TLAName(known: lessEqual), [value(i), value(j)]))
        let pick = TLA.choose(i, in: .name(s), least)
        let remaining = TLA.infix(.setDifference, .name(s), .set([.name(k)]))
        let rest = TLA.call(sumOperands, [.name(d), remaining])
        let step = TLA.letIn(k, pick, .infix(.concatenation, .tuple([value(k)]), rest))
        return .define(sumOperands, parameters: [d, s], as: .ifThenElse(.infix(.equal, .name(s), .set([])), .tuple([]), step))
    }

    func sum(_ values: [TLA], domain: TLA, defined: TLA?, reporting: Bool) -> Translator.Translated {
        let result = TLA.call(Prelude.mapSum.name, values + [Self.word(0)])
        var safe = TLA.apply(result, [.int(1)])
        if reporting {
            let operands = TLA.call(sumOperands, values)
            safe = safe.reporting(.record(TLA.tuple([.string("integerOverflow.summation"), operands]).syntax))
        }
        return .init(tla: .apply(result, [.int(2)]), defined: Defined.all([defined, domain, safe]))
    }
}
