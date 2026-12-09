import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLA

/// A collection value can stay in its original buffer if only its destination consumes it.
struct CollectionWrite {
    enum Mutation {
        case append, insert, remove, update
    }

    /// One assignment whose new collection differs from the old one by a single element.
    struct Site {
        let target: VariableID
        let mutation: Mutation
        /// The appended, inserted or removed member, or the replacement value of an update.
        let element: CompiledExpression
        let key: CompiledExpression?
        /// The step that evaluates the operands, and the step that assigns the collection.
        let evaluation: Int
        let assignment: Int
    }

    let site: Site
    let unusedBindings: Set<BinderID>

    /// `usesSwiftStorage` tells whether a set or dictionary type is stored in Swift's own `Set` or `Dictionary`.
    init?(_ steps: [CompactStep], usesSwiftStorage: (CompiledValueType) -> Bool) {
        var definitions: [BinderID: (Int, CompiledExpression)] = [:]
        // The number of steps that read each binding.
        var readers: [BinderID: Int] = [:]
        // The in-place commit has no checking context. Keep contextual operations on the visitor.
        for (index, step) in steps.enumerated() {
            let root: CompiledExpression
            switch step {
            case .predicate(let predicate, _) where predicate.authoredArmOffset == nil: root = predicate
            case .binding(let id, let rhs, _):
                definitions[id] = (index, rhs)
                root = rhs
            case .write(_, let rhs, _): root = rhs
            default: return nil
            }
            var read = Set<BinderID>()
            var visited = Set<CompiledExpression>()
            var pending = [root]
            while let node = pending.popLast() {
                guard visited.insert(node).inserted else { continue }
                switch node.operation {
                case .boundValue(let id): read.insert(id)
                case .value, .stateVariable, .controlLocation, .convert,
                     .add, .subtract, .multiply, .divide, .integerDivide, .modulo, .negate,
                     .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual,
                     .and, .or, .not, .ifThenElse, .recordLiteral, .recordAccess, .except,
                     .functionApply, .tupleAppend, .tupleLength, .tupleHead,
                     .in, .setLiteral, .union, .setDifference: break
                default: return nil
                }
                pending.append(contentsOf: node.children)
            }
            for id in read { readers[id, default: 0] += 1 }
        }
        var found: Site?
        for (index, step) in steps.enumerated() where found == nil {
            guard case .write(let slot, let rhs, _) = step else { continue }
            var value = rhs, evaluation = index
            if case .boundValue(let id) = rhs.operation, let definition = definitions[id] {
                // Another reader of the binding needs the whole new collection as a value.
                guard readers[id] == 1 else { continue }
                (evaluation, value) = definition
            }
            guard let base = value.children.first, base.operation == .stateVariable(slot) else { continue }
            switch (value.operation, base.resultType) {
            case (.tupleAppend, .array):
                found = Site(target: slot, mutation: .append, element: value.children[1], key: nil,
                    evaluation: evaluation, assignment: index)
            case (.union, .set(let member)), (.setDifference, .set(let member)):
                // `inserting` and `removing` lower to a union or difference with a one-member literal.
                guard usesSwiftStorage(base.resultType), value.resultType == base.resultType,
                      value.children.count == 2, case .setLiteral = value.children[1].operation,
                      value.children[1].children.count == 1,
                      value.children[1].children[0].resultType == member else { continue }
                found = Site(target: slot, mutation: value.operation == .union ? .insert : .remove,
                    element: value.children[1].children[0], key: nil, evaluation: evaluation, assignment: index)
            case (.except, .dictionary(let keyType, let valueType)):
                // The control-location map and array-backed dictionaries keep their whole-value update.
                let plainIntegers = keyType == .int && valueType == .int
                guard value.children.count == 3, valueType != .controlLocation,
                      plainIntegers || (usesSwiftStorage(base.resultType)
                        && value.children[1].resultType == keyType && value.children[2].resultType == valueType)
                else { continue }
                found = Site(target: slot, mutation: .update, element: value.children[2], key: value.children[1],
                    evaluation: evaluation, assignment: index)
            default: continue
            }
        }
        guard let found else { return nil }
        site = found
        unusedBindings = Set(definitions.keys.filter { readers[$0] == nil })
    }
}

extension NativeSwiftEmitter {
    mutating func collectionCommit(
        _ write: CollectionWrite, steps: [CompactStep], action: CompiledAction, configurationParameters: String
    ) throws -> DeclSyntax {
        let site = write.site
        let collection = site.target
        let empty: String
        let mutation: String
        switch site.mutation {
        case .append:
            empty = "[]"
            mutation = "_buffer.append(_element)"
        case .insert:
            // A member already present leaves the set equal to the whole-value union.
            empty = "[]"
            mutation = "_buffer.insert(_element)"
        case .remove:
            // A member already absent leaves the set equal to the whole-value difference.
            empty = "[]"
            mutation = "_buffer.remove(_element)"
        case .update:
            empty = "[:]"
            // Like `functionUpdated`, an absent key leaves the dictionary unchanged.
            mutation = "if let _index = _buffer.index(forKey: _key) { _buffer.values[_index] = _element }"
        }
        var prefix: [String] = []
        var operands: [(name: String, type: String)] = []
        var values: [VariableID: String] = [:]
        func stage(_ name: String, _ node: CompiledExpression, _ operand: CompactOperand, keep: Bool = true) throws {
            let type = try swiftType(node.resultType)
            if keep { operands.append((name, type)) }
            prefix.append("let \(name): \(type) = \(operand.source)")
        }
        for (index, step) in steps.enumerated() {
            if index == site.evaluation {
                // EXCEPT evaluates its replacement before the key, even when the key is absent.
                switch step {
                case .binding, .write: break
                default: throw unsupported("collection operand outside an assignment")
                }
                try stage("_element", site.element, compactOperand(site.element))
                if let key = site.key { try stage("_key", key, compactOperand(key)) }
            } else if index != site.assignment {
                switch step {
                case .predicate(let predicate, _):
                    if predicate.booleanConstant != true {
                        let operand = try compactOperand(predicate)
                        prefix.append("guard \(operand.source) else { return nil }")
                    }
                case .binding(let id, let rhs, _):
                    let name = binder(id)
                    try stage(name, rhs, compactOperand(rhs), keep: false)
                    if write.unusedBindings.contains(id) { prefix.append("_ = \(name)") }
                case .write(let id, let rhs, _):
                    let name = "_staged\(id.ordinal)"
                    try stage(name, rhs, compactOperand(rhs))
                    values[id] = name
                default: throw unsupported("nonlinear collection commit")
                }
            }
        }
        let release = try executionState { $0 == collection ? empty : try stateValue($0) }
        let result = try executionState { $0 == collection ? "_buffer" : try (values[$0] ?? stateValue($0)) }
        func tuple(_ parts: [String]) -> String {
            parts.count == 1 ? parts[0] : "(" + parts.joined(separator: ", ") + ")"
        }
        let names = tuple(operands.map(\.name))
        let types = tuple(operands.map(\.type))
        let helper = DeclSyntax(stringLiteral: """
        private static func _commit\(action.id.ordinal)(_ state: inout Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
            func prepare(_ state: Snapshot) throws -> \(types)? {
                \(prefix.joined(separator: "\n"))
                return \(names)
            }
            func install(_ prepared: \(types), into state: inout Snapshot) {
                let \(names) = prepared
                var _buffer = \(try stateValue(collection))
                state = \(release)
                \(mutation)
                state = \(result)
            }
            guard let prepared = try prepare(state) else { return false }
            install(prepared, into: &state)
            return true
        }
        """)
        return helper
    }
}
