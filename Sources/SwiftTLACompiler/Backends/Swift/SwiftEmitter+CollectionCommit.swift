import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLA

/// A function literal that changes one key of a dictionary.
struct DictionaryKeyChange {
    let function: IRExpr
    let key: IRExpr
    /// The value the key maps to afterwards; nil when the key is removed.
    let value: IRExpr?
}

extension IRExpr {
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
        let element: IRExpr
        /// The key of a dictionary update, or the index of a replacement and the first index of a swap.
        let key: IRExpr?
        /// The step that evaluates the operands, and the step that assigns the collection.
        let evaluation: Int
        let assignment: Int
        /// An element replacement that later statements of the step read through its binding, as PlusCal's
        /// `a[i] := v` before an `if`: the steps that assign the binding to the target, one on each path.
        /// The element is written at `evaluation`, in the target's own buffer, and the binding names that
        /// buffer. A path that fails, is disabled or assigns no binding writes the old element back.
        var publications: [Int] = []
        /// The binding of an early replacement, when a statement other than a publication reads it.
        var alias: BinderID?

        /// Whether the element is written where the operands are evaluated, before the rest of the step.
        var isEarly: Bool { !publications.isEmpty }

        /// The empty collection that stands in for the target while its buffer is written.
        var empty: String {
            switch mutation {
            case .update, .insertKey, .removeKey: "[:]"
            case .append, .insert, .remove, .replaceElement, .swapElements: "[]"
            }
        }

        /// The staged operands, `key` or `element`, in the order the whole-value write evaluates them.
        var operands: [(role: Operand, value: IRExpr)] {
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
            case .append: "SwiftTLA._nativeSequenceAppendInPlace(&\(buffer), \(element))"
            case .insert: "SwiftTLA._nativeSetInsert(&\(buffer), \(element))"
            case .remove: "SwiftTLA._nativeSetRemove(&\(buffer), \(element))"
            case .update: "SwiftTLA._nativeDictionaryReplaceInPlace(&\(buffer), at: \(key), with: \(element))"
            case .insertKey: "SwiftTLA._nativeDictionaryInsertInPlace(&\(buffer), at: \(key), with: \(element))"
            case .removeKey: "SwiftTLA._nativeDictionaryRemoveInPlace(&\(buffer), at: \(element))"
            case .replaceElement: "SwiftTLA._nativeSequenceReplaceInPlace(&\(buffer), at: \(key), with: \(element))"
            case .swapElements: "SwiftTLA._nativeSequenceSwapInPlace(&\(buffer), at: \(key), and: \(element))"
            }
        }

        /// The collection that `mutation` would leave in `buffer`, as a value. `buffer` keeps its own.
        func result(from buffer: String, key: String, element: String) -> String {
            switch mutation {
            case .append: "SwiftTLA._nativeSequenceAppend(\(buffer), \(element))"
            case .insert: "SwiftTLA._nativeSetUnion(\(buffer), [\(element)])"
            case .remove: "SwiftTLA._nativeSetDifference(\(buffer), [\(element)])"
            case .update: "SwiftTLA._nativeFunctionUpdated(\(buffer), at: \(key), to: \(element))"
            case .insertKey: "SwiftTLA._nativeFunctionInserting(\(buffer), key: \(key), value: \(element))"
            case .removeKey: "SwiftTLA._nativeFunctionRemoving(\(buffer), key: \(element))"
            case .replaceElement: "SwiftTLA._nativeSequenceReplacing(\(buffer), at: \(key), with: \(element))"
            case .swapElements: "SwiftTLA._nativeSequenceSwapping(\(buffer), at: \(key), and: \(element))"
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
        var definitions: [BinderID: (Int, IRExpr)] = [:]
        // The number of steps that read each binding.
        var readers: [BinderID: Int] = [:]
        // The in-place commit has no checking context. Keep contextual operations on the visitor.
        for (index, step) in steps.enumerated() {
            let root: IRExpr
            switch step {
            case .predicate(let predicate, _) where allowingConditions || predicate.guardObservation == nil:
                root = predicate
            case .condition(let predicate, _) where allowingConditions: root = predicate
            case .otherwise where allowingConditions, .end where allowingConditions: continue
            case .binding(let definition, let rhs, _):
                definitions[definition.binder] = (index, rhs)
                root = rhs
            case .write(_, let rhs, _): root = rhs
            default: return nil
            }
            var read = Set<BinderID>()
            var visited = Set<IRExpr>()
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
                     .add, .subtract, .multiply, .divide, .integerDivide, .modulo, .swiftQuotient, .swiftRemainder, .negate,
                     .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual,
                     .and, .or, .not, .ifThenElse, .recordLiteral, .variantLiteral, .recordAccess, .except,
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
        // The early replacements, by binding.
        var early: [BinderID: Int] = [:]
        for (index, step) in steps.enumerated() {
            guard case .write(let slot, let rhs, _) = step else { continue }
            var value = rhs, evaluation = index
            if case .boundValue(let id) = rhs.operation, let definition = definitions[id] {
                if readers[id] != 1 {
                    // Another reader of the binding needs the whole new collection as a value. An element
                    // replacement can give it the target's own buffer, written before that reader runs.
                    if let ordinal = early[id] {
                        // Another variable that takes the binding takes it as a value.
                        if sites[ordinal].target == slot { sites[ordinal].publications.append(index) }
                    } else if let site = Self.earlyReplacement(of: slot, definition: definition, steps: steps) {
                        early[id] = sites.count
                        sites.append(site)
                        sites[sites.count - 1].publications.append(index)
                    }
                    continue
                }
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
        for (id, ordinal) in early {
            if readers[id, default: 0] > sites[ordinal].publications.count { sites[ordinal].alias = id }
        }
        // An early replacement is the only write of its target in place.
        var writesPerTarget: [VariableID: Int] = [:]
        for site in sites { writesPerTarget[site.target, default: 0] += 1 }
        let earlyTargets = Set(early.values.map { sites[$0].target })
        sites.removeAll { site in
            site.isEarly ? writesPerTarget[site.target, default: 0] > 1 : earlyTargets.contains(site.target)
        }
        guard !sites.isEmpty else { return nil }
        self.sites = sites
        unusedBindings = Set(definitions.keys.filter { readers[$0] == nil })
    }

    /// The early replacement for a binding `definition` of `slot`'s array with one element replaced.
    /// Nothing after the binding reads `slot` itself: PlusCal's later statements read the binding instead,
    /// so they see the written buffer, and no read sees it before the write.
    private static func earlyReplacement(of slot: VariableID, definition: (index: Int, value: IRExpr),
                                         steps: [CompactStep]) -> Site? {
        let value = definition.value
        guard value.operation == .tupleReplacing, value.children.count == 3,
              let base = value.children.first, base.operation == .stateVariable(slot),
              case .array(let member) = base.resultType, value.resultType == base.resultType,
              value.children[1].resultType == .int, value.children[2].resultType == member else { return nil }
        for step in steps[(definition.index + 1)...] {
            let root: IRExpr
            switch step {
            case .binding(_, let rhs, _), .write(_, let rhs, _), .predicate(let rhs, _), .condition(let rhs, _),
                 .choice(_, let rhs): root = rhs
            case .otherwise, .end: continue
            }
            var pending = [root]
            while let node = pending.popLast() {
                if node.operation == .stateVariable(slot) { return nil }
                pending.append(contentsOf: node.children)
            }
        }
        return Site(target: slot, mutation: .replaceElement, element: value.children[2], key: value.children[1],
            evaluation: definition.index, assignment: definition.index)
    }
}
