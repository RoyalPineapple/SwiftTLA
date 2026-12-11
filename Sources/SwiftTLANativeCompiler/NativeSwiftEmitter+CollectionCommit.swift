import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLA

/// A function literal that changes one key of a dictionary.
struct DictionaryKeyChange {
    let function: CompiledExpression
    let key: CompiledExpression
    /// The value the key maps to afterwards; nil when the key is removed.
    let value: CompiledExpression?
}

extension CompiledExpression {
    /// `updatingValue(_:forKey:)` lowers to `[x \in DOMAIN f \union {k} |-> IF x = k THEN v ELSE f[x]]` and
    /// `removingValue(forKey:)` to `[x \in DOMAIN f \ {k} |-> f[x]]`. Any literal of either shape has that meaning.
    var dictionaryKeyChange: DictionaryKeyChange? {
        guard case .functionLiteral(let entry) = operation, case .dictionary(let keyType, let valueType) = resultType,
              children.count == 2, children[0].children.count == 2 else { return nil }
        let domain = children[0].children[0], member = children[0].children[1], body = children[1]
        guard domain.operation == .domain, let function = domain.children.first, function.resultType == resultType,
              member.operation == .setLiteral, member.children.count == 1,
              let key = member.children.first, key.resultType == keyType else { return nil }
        func readsEntry(_ node: Self) -> Bool {
            node.operation == .functionApply && node.children.count == 2 && node.resultType == valueType
                && node.children[0].repeats(function) && node.children[1].operation == .boundValue(entry)
        }
        switch children[0].operation {
        case .setDifference:
            return readsEntry(body) ? DictionaryKeyChange(function: function, key: key, value: nil) : nil
        case .union:
            guard body.operation == .ifThenElse, body.children.count == 3, readsEntry(body.children[2]),
                  body.children[0].operation == .equal, body.children[0].children.count == 2,
                  body.children[0].children[0].operation == .boundValue(entry),
                  body.children[0].children[1].repeats(key),
                  body.children[1].resultType == valueType, !body.children[1].reads(entry) else { return nil }
            return DictionaryKeyChange(function: function, key: key, value: body.children[1])
        default: return nil
        }
    }

    /// Whether `other` is the same computation, so that evaluating it once gives the value of both.
    /// The lowerer copies an operand each time the lowered form repeats it; each copy of a function
    /// literal binds its own entry.
    private func repeats(_ other: Self, renaming: [BinderID: BinderID] = [:]) -> Bool {
        guard resultType == other.resultType, children.count == other.children.count else { return false }
        var renaming = renaming
        switch (operation, other.operation) {
        // Each evaluation of these has its own outcome or output.
        case (.randomElement, _), (.randomSubset, _), (.printT, _), (.printReturning, _): return false
        case (.boundValue(let mine), .boundValue(let theirs)):
            return (renaming[mine] ?? mine) == theirs
        case (.functionLiteral(let mine), .functionLiteral(let theirs)): renaming[mine] = theirs
        default: guard operation == other.operation else { return false }
        }
        return zip(children, other.children).allSatisfy { $0.repeats($1, renaming: renaming) }
    }

    private func reads(_ binder: BinderID) -> Bool {
        operation == .boundValue(binder) || children.contains { $0.reads(binder) }
    }
}

/// A collection value can stay in its original buffer if only its destination consumes it.
struct CollectionWrite {
    enum Mutation {
        case append, insert, remove, update
        /// A dictionary gains or replaces one key, or loses one.
        case insertKey, removeKey
        /// A sequence element is replaced, or two are exchanged. Each index is checked before any write.
        case replaceElement, swapElements
    }

    /// One assignment whose new collection differs from the old one by a single element.
    struct Site {
        let target: VariableID
        let mutation: Mutation
        /// The appended, inserted or removed member, the removed key, the new value of an update or key insert,
        /// or the second index of a swap.
        let element: CompiledExpression
        /// The key of a dictionary update, or the index of a replacement and the first index of a swap.
        let key: CompiledExpression?
        /// The step that evaluates the operands, and the step that assigns the collection.
        let evaluation: Int
        let assignment: Int

        /// The empty collection that stands in for the target while its buffer is written.
        var empty: String {
            switch mutation {
            case .update, .insertKey, .removeKey: "[:]"
            case .append, .insert, .remove, .replaceElement, .swapElements: "[]"
            }
        }

        /// The staged operands, `key` or `element`, in the order the whole-value write evaluates them.
        var operands: [(role: Operand, value: CompiledExpression)] {
            switch mutation {
            // A sequence write evaluates its index first. A key insert evaluates its key first:
            // the key is in the literal's domain, the value in its body.
            case .replaceElement, .swapElements, .insertKey:
                return (key.map { [(.key, $0)] } ?? []) + [(.element, element)]
            // EXCEPT evaluates its replacement before the key, even when the key is absent.
            case .append, .insert, .remove, .update, .removeKey:
                return [(.element, element)] + (key.map { [(.key, $0)] } ?? [])
            }
        }

        /// The staged operands that are one-based sequence indices, checked before any write.
        var checkedIndices: [Operand] {
            switch mutation {
            case .replaceElement: [.key]
            case .swapElements: [.key, .element]
            default: []
            }
        }

        /// The statement that changes `buffer` with the staged operands `key` and `element`.
        func mutation(of buffer: String, key: String, element: String) -> String {
            switch mutation {
            case .append: "\(buffer).append(\(element))"
            // A member already present leaves the set equal to the whole-value union.
            case .insert: "\(buffer).insert(\(element))"
            // A member already absent leaves the set equal to the whole-value difference.
            case .remove: "\(buffer).remove(\(element))"
            // Like `functionUpdated`, an absent key leaves the dictionary unchanged.
            case .update: "if let _index = \(buffer).index(forKey: \(key)) { \(buffer).values[_index] = \(element) }"
            // An absent key is added; a present key keeps its place and takes the new value.
            case .insertKey: "\(buffer).updateValue(\(element), forKey: \(key))"
            // A key already absent leaves the dictionary equal to the whole-value literal.
            case .removeKey: "\(buffer).removeValue(forKey: \(element))"
            case .replaceElement: "\(buffer)[\(key) - 1] = \(element)"
            case .swapElements: "\(buffer).swapAt(\(key) - 1, \(element) - 1)"
            }
        }
    }

    enum Operand: String {
        case key, element
    }

    /// Every eligible write, in step order. Without conditions each one targets a different variable;
    /// with them, two arms can each write the same variable.
    let sites: [Site]
    let unusedBindings: Set<BinderID>

    /// `usesSwiftStorage` tells whether a set or dictionary type is stored in Swift's own `Set` or `Dictionary`.
    /// `allowingConditions` accepts a line with `If` arms. Each site then counts only on the path that reaches
    /// its assignment, so its writer must stage it until the step has evaluated every operand on that path.
    init?(_ steps: [CompactStep], allowingConditions: Bool = false, usesSwiftStorage: (CompiledValueType) -> Bool) {
        var definitions: [BinderID: (Int, CompiledExpression)] = [:]
        // The number of steps that read each binding.
        var readers: [BinderID: Int] = [:]
        // The in-place commit has no checking context. Keep contextual operations on the visitor.
        for (index, step) in steps.enumerated() {
            let root: CompiledExpression
            switch step {
            case .predicate(let predicate, _) where predicate.authoredArmOffset == nil || allowingConditions:
                root = predicate
            case .condition(let predicate, _) where allowingConditions: root = predicate
            case .otherwise where allowingConditions, .end where allowingConditions: continue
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
                if let change = node.dictionaryKeyChange {
                    pending += [change.function, change.key] + (change.value.map { [$0] } ?? [])
                    continue
                }
                switch node.operation {
                case .boundValue(let id): read.insert(id)
                case .value, .stateVariable, .controlLocation, .convert,
                     .add, .subtract, .multiply, .divide, .integerDivide, .modulo, .negate,
                     .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual,
                     .and, .or, .not, .ifThenElse, .recordLiteral, .recordAccess, .except,
                     .functionApply, .tupleAppend, .tupleLength, .tupleHead,
                     .tupleDynamicAccess, .tupleReplacing, .tupleSwapping,
                     .in, .domain, .setLiteral, .union, .setDifference: break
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
            if let change = value.dictionaryKeyChange {
                // A dictionary in other storage keeps the whole-value path.
                guard change.function.operation == .stateVariable(slot), usesSwiftStorage(value.resultType) else { continue }
                sites.append(Site(target: slot, mutation: change.value == nil ? .removeKey : .insertKey,
                    element: change.value ?? change.key, key: change.value == nil ? nil : change.key,
                    evaluation: evaluation, assignment: index))
                continue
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
            empties[site.target] = site.empty
            mutations.append(site.mutation(of: buffer, key: "_key\(suffix)", element: element))
        }
        var prefix: [String] = []
        var operands: [(name: String, type: String)] = []
        var values: [VariableID: String] = [:]
        func stage(_ name: String, _ node: CompiledExpression, _ operand: CompactOperand, keep: Bool = true) throws {
            let type = try swiftType(node.resultType)
            if keep { operands.append((name, type)) }
            prefix.append("let \(name): \(type) = \(operand.source)")
        }
        // `prepare` reads one borrowed snapshot. `install` writes the state, so its reads stay direct.
        let projection = enterStateProjection()
        var projecting = true
        defer { if projecting { leaveStateProjection() } }
        for (index, step) in steps.enumerated() {
            if let site = evaluations[index] {
                switch step {
                case .binding, .write: break
                default: throw unsupported("collection operand outside an assignment")
                }
                let suffix = site.target.ordinal
                // The operands evaluate in source order. Then each index is checked, so a step that fails writes nothing.
                for operand in site.operands {
                    try stage("_\(operand.role)\(suffix)", operand.value, compactOperand(operand.value))
                }
                let count = "\(try stateValue(site.target)).count"
                prefix += site.checkedIndices.map {
                    "try SwiftTLA._NativeMachineOperations.checkSequenceIndex(_\($0)\(suffix), count: \(count))"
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
        let projections = try stateProjectionDeclarations(projection)
        leaveStateProjection()
        projecting = false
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
                \((projections + prefix).joined(separator: "\n"))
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
