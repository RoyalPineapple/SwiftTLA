import SwiftTLACheckedModel
import SwiftTLAIntegerEncoding

extension Model {
    /// TLC only parses natural literals up to 2^31 - 1. Once one literal needs
    /// words, every Swift Int in the same expression or state must use them.
    func integerEncoding(_ names: Names) throws(ExportDefect) -> ConfiguredInteger? {
        var wide = false, subtraction = false, multiplication = false
        var unsupported: String?
        func visit(_ value: Expr) {
            switch value.kind {
            case .int(let n): if n.magnitude > Int32.max { wide = true }
            case .apply(let operation, _):
                switch operation {
                case .intSubtract, .intNegate, .intAbsolute: subtraction = true
                case .intMultiply: multiplication = true
                case .intAdd, .intLess, .intLessOrEqual, .intGreater, .intGreaterOrEqual, .intMinimum, .intMaximum,
                    .and, .or, .not, .equal, .notEqual, .setContains: break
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
        for parameter in actions.flatMap(\.parameters) + temporals.flatMap(\.parameters) {
            if case .members(let domain) = parameter.domain { visit(domain) }
        }
        for statement in actions.flatMap(\.body) + takes.flatMap(\.body) { statement.expressions.forEach(visit) }
        for claim in claims { visit(claim.condition) }
        for symmetry in symmetries { symmetry.domains.forEach(visit) }
        func visitTemporal(_ shape: Temporal.Shape) {
            switch shape {
            case .alwaysStep(let selected, _, _, let predicate): visit(selected); visit(predicate)
            case .conditional(let test, let yes, let no): visit(test); visitTemporal(yes); visitTemporal(no)
            default: shape.conditions.forEach(visit)
            }
        }
        for temporal in temporals { visitTemporal(temporal.shape) }
        for refinement in refinements { (refinement.settings + refinement.fields).forEach(visit) }
        guard wide else { return nil }

        // Ranges, indexes, sizes and recursion bounds use TLC integers internally.
        // Never feed them a tuple or mix integer representations across an INSTANCE.
        if let unsupported { throw ExportDefect("Cannot export \(unsupported) with 64-bit integers") }
        guard refinements.isEmpty, helpers.indices.allSatisfy({ helpers[$0].recursion(at: $0) == nil }) else {
            throw ExportDefect("64-bit integers with refinements or recursion are unsupported")
        }
        for field in fields {
            switch field.type {
            case .bool, .int, .string, .identifier: break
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

    /// The arithmetic and the guard use the same operands, after earlier Swift
    /// assignments have been substituted. Sequencer scopes the guard to this path.
    func operation(_ op: Op, _ values: [TLA], defined: TLA?) -> Translator.Translated? {
        func call(_ name: String, _ arguments: [TLA]) -> TLA { .call(TLAName(name)!, arguments) }
        func checked(_ name: String, _ test: String, _ arguments: [TLA]) -> Translator.Translated {
            .init(tla: call(name, arguments), defined: Defined.all([defined, call(test, arguments)]))
        }
        let value: TLA
        switch op {
        case .intAdd: return checked(add, canAdd, values)
        case .intSubtract: return checked(subtract, canSubtract, values)
        case .intMultiply: return checked(multiply, canMultiply, values)
        case .intNegate: return checked(subtract, canSubtract, [Self.word(0), values[0]])
        case .intAbsolute:
            let negative = checked(subtract, canSubtract, [Self.word(0), values[0]])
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
