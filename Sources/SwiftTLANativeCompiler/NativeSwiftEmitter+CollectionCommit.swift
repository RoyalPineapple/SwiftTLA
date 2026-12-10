import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLA

/// A collection value can stay in its original buffer if only its destination consumes it.
struct CollectionWrite {
    enum Mutation {
        case append, insert, remove, update
        /// A sequence element is replaced, or two are exchanged. Each index is checked before any write.
        case replaceElement, swapElements
    }

    /// One assignment whose new collection differs from the old one by a single element.
    struct Site {
        let target: VariableID
        let mutation: Mutation
        /// The appended, inserted or removed member, the replacement value of an update, or the second index of a swap.
        let element: CompiledExpression
        /// The key of a dictionary update, or the index of a replacement and the first index of a swap.
        let key: CompiledExpression?
        /// The step that evaluates the operands, and the step that assigns the collection.
        let evaluation: Int
        let assignment: Int
    }

    /// Every eligible write, in step order. Each one targets a different variable.
    let sites: [Site]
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
                     .tupleDynamicAccess, .tupleReplacing, .tupleSwapping,
                     .in, .setLiteral, .union, .setDifference: break
                default: return nil
                }
                pending.append(contentsOf: node.children)
            }
            for id in read { readers[id, default: 0] += 1 }
        }
        var sites: [Site] = []
        for (index, step) in steps.enumerated() {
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
                sites.append(Site(target: slot, mutation: .append, element: value.children[1], key: nil,
                    evaluation: evaluation, assignment: index))
            case (.tupleReplacing, .array(let member)), (.tupleSwapping, .array(let member)):
                let replaces = value.operation == .tupleReplacing
                guard value.resultType == base.resultType, value.children.count == 3,
                      value.children[1].resultType == .int,
                      value.children[2].resultType == (replaces ? member : .int) else { continue }
                sites.append(Site(target: slot, mutation: replaces ? .replaceElement : .swapElements,
                    element: value.children[2], key: value.children[1], evaluation: evaluation, assignment: index))
            case (.union, .set(let member)), (.setDifference, .set(let member)):
                // `inserting` and `removing` lower to a union or difference with a one-member literal.
                guard usesSwiftStorage(base.resultType), value.resultType == base.resultType,
                      value.children.count == 2, case .setLiteral = value.children[1].operation,
                      value.children[1].children.count == 1,
                      value.children[1].children[0].resultType == member else { continue }
                sites.append(Site(target: slot, mutation: value.operation == .union ? .insert : .remove,
                    element: value.children[1].children[0], key: nil, evaluation: evaluation, assignment: index))
            case (.except, .dictionary(let keyType, let valueType)):
                // The control-location map and array-backed dictionaries keep their whole-value update.
                let plainIntegers = keyType == .int && valueType == .int
                guard value.children.count == 3, valueType != .controlLocation,
                      plainIntegers || (usesSwiftStorage(base.resultType)
                        && value.children[1].resultType == keyType && value.children[2].resultType == valueType)
                else { continue }
                sites.append(Site(target: slot, mutation: .update, element: value.children[2], key: value.children[1],
                    evaluation: evaluation, assignment: index))
            default: continue
            }
        }
        guard !sites.isEmpty else { return nil }
        self.sites = sites
        unusedBindings = Set(definitions.keys.filter { readers[$0] == nil })
    }
}

extension NativeSwiftEmitter {
    mutating func collectionCommit(
        _ write: CollectionWrite, steps: [CompactStep], action: CompiledAction, configurationParameters: String
    ) throws -> DeclSyntax {
        var evaluations: [Int: CollectionWrite.Site] = [:]
        var assignments = Set<Int>()
        var empties: [VariableID: String] = [:]
        var buffers: [VariableID: String] = [:]
        var takes: [String] = []
        var mutations: [String] = []
        for site in write.sites {
            evaluations[site.evaluation] = site
            assignments.insert(site.assignment)
            let suffix = site.target.ordinal
            let buffer = "_buffer\(suffix)"
            let element = "_element\(suffix)"
            buffers[site.target] = buffer
            let current = try stateValue(site.target)
            takes.append("var \(buffer) = \(current)")
            switch site.mutation {
            case .append:
                empties[site.target] = "[]"
                mutations.append("\(buffer).append(\(element))")
            case .insert:
                // A member already present leaves the set equal to the whole-value union.
                empties[site.target] = "[]"
                mutations.append("\(buffer).insert(\(element))")
            case .remove:
                // A member already absent leaves the set equal to the whole-value difference.
                empties[site.target] = "[]"
                mutations.append("\(buffer).remove(\(element))")
            case .update:
                // Like `functionUpdated`, an absent key leaves the dictionary unchanged.
                empties[site.target] = "[:]"
                mutations.append(
                    "if let _index = \(buffer).index(forKey: _key\(suffix)) { \(buffer).values[_index] = \(element) }")
            case .replaceElement:
                empties[site.target] = "[]"
                mutations.append("\(buffer)[_key\(suffix) - 1] = \(element)")
            case .swapElements:
                empties[site.target] = "[]"
                mutations.append("\(buffer).swapAt(_key\(suffix) - 1, \(element) - 1)")
            }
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
            if let site = evaluations[index] {
                // EXCEPT evaluates its replacement before the key, even when the key is absent.
                switch step {
                case .binding, .write: break
                default: throw unsupported("collection operand outside an assignment")
                }
                let suffix = site.target.ordinal
                switch site.mutation {
                case .replaceElement, .swapElements:
                    // The operands evaluate in source order. Then each index is checked, so a step that fails writes nothing.
                    guard let key = site.key else { throw unsupported("sequence element write without an index") }
                    try stage("_key\(suffix)", key, compactOperand(key))
                    try stage("_element\(suffix)", site.element, compactOperand(site.element))
                    let count = "\(try stateValue(site.target)).count"
                    let indices = site.mutation == .replaceElement ? ["_key\(suffix)"] : ["_key\(suffix)", "_element\(suffix)"]
                    prefix += indices.map { "try SwiftTLA._NativeMachineOperations.checkSequenceIndex(\($0), count: \(count))" }
                case .append, .insert, .remove, .update:
                    try stage("_element\(suffix)", site.element, compactOperand(site.element))
                    if let key = site.key { try stage("_key\(suffix)", key, compactOperand(key)) }
                }
            } else if !assignments.contains(index) {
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
        // Every buffer leaves the state before any is changed, so each is uniquely held when it is written.
        let release = try executionState { try (empties[$0] ?? stateValue($0)) }
        let result = try executionState { try (buffers[$0] ?? values[$0] ?? stateValue($0)) }
        func tuple(_ parts: [String]) -> String {
            parts.count == 1 ? parts[0] : "(" + parts.joined(separator: ", ") + ")"
        }
        let names = tuple(operands.map(\.name))
        let types = tuple(operands.map(\.type))
        // A payload reaches the operands as a parameter, under the name its binder has in every expression.
        let payload = try action.bindings.map {
            ", \(binder($0.binder)): \(try swiftType(program.bindingTypes[$0.binder]!))"
        }.joined()
        let helper = DeclSyntax(stringLiteral: """
        private static func _commit\(action.id.ordinal)(_ state: inout Snapshot\(payload)\(configurationParameters)) throws -> \(nativeBoolType) {
            func prepare(_ state: Snapshot) throws -> \(types)? {
                \(prefix.joined(separator: "\n"))
                return \(names)
            }
            func install(_ prepared: \(types), into state: inout Snapshot) {
                let \(names) = prepared
                \(takes.joined(separator: "\n"))
                state = \(release)
                \(mutations.joined(separator: "\n"))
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
