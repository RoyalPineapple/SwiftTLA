import SwiftTLA

/// An ordered path through a compiled choice. Both emitters need the same
/// split between shared evaluations and writes reached only in this arm.
package struct AlternativeFailureRegion {
    fileprivate typealias Binding = (binder: BinderID, target: VariableID)

    package let armOrdinal: Int
    fileprivate(set) var observesWholeAction = false
    let body: IRAction
    package let sharedBindingCount: Int
    let selector: IRExpr?
    let entryGuard: IRExpr?
    package let bindings: [(binder: BinderID, target: VariableID)]

    package func sharedIndex(of site: BinderID) -> Int? {
        bindings.indices.prefix(sharedBindingCount).first { bindings[$0].binder == site }
    }

    package func index(of site: BinderID) -> Int? {
        bindings.indices.dropFirst(sharedBindingCount).first { bindings[$0].binder == site }
    }
}

package extension IRAction {
    var orderedAlternativeFailureRegions: [AlternativeFailureRegion] {
        let flat = alternativeFailureRegions()
        return flat.isEmpty ? nestedAlternativeFailureRegions(counter: nil) : flat
    }

    func orderedAlternativeFailureRegions(afterControlGuardOf counter: VariableID?) -> [AlternativeFailureRegion] {
        guard let counter,
              case .and(.guard_(let entry), let choice) = self,
              entry.operation == .equal, entry.children.count == 2,
              entry.children[0].operation == .stateVariable(counter),
              case .controlLocation = entry.children[1].operation else {
            return orderedAlternativeFailureRegions
        }
        if case .ifElse = choice {
            let flat = choice.alternativeFailureRegions(entryGuard: entry, counter: counter)
            if !flat.isEmpty { return flat }
        }
        return choice.nestedAlternativeFailureRegions(counter: counter)
    }

    private func alternativeFailureRegions(entryGuard: IRExpr? = nil, counter: VariableID? = nil)
        -> [AlternativeFailureRegion] {
        typealias Definition = (binder: BinderID, value: IRExpr)

        func splitDefinitions(_ body: IRAction) -> ([Definition], IRAction) {
            var definitions: [Definition] = []
            var remainder = body
            while case .define(let binder, let value, let next) = remainder {
                definitions.append((binder, value))
                remainder = next
            }
            return (definitions, remainder)
        }
        func isIntValue(_ value: IRExpr) -> Bool {
            switch value.operation {
            case .value(.integer), .stateVariable, .boundValue:
                return value.resultType == .int && value.children.isEmpty
            default:
                return false
            }
        }
        func isBoolValue(_ value: IRExpr) -> Bool {
            switch value.operation {
            case .value(.boolean), .stateVariable, .boundValue:
                return value.resultType == .bool && value.children.isEmpty
            default:
                return false
            }
        }
        var choice = self
        while case .define(_, _, let body) = choice { choice = body }
        let branches: (IRAction, IRAction, IRExpr?)
        switch choice {
        case .or(let first, let second):
            branches = (first, second, nil)
        case .ifElse(let condition, let first, let second):
            guard condition.resultType == .bool,
                  condition.operation == .lessThan || condition.operation == .equal,
                  condition.children.count == 2, condition.children.allSatisfy(isIntValue) else { return [] }
            branches = (first, second, condition)
        default:
            return []
        }
        let (left, right, selector) = branches
        let (prefix, _) = splitDefinitions(self)

        func isFailureSite(_ value: IRExpr) -> Bool {
            guard value.isObservedAlternativeIntegerOperation else { return false }
            return selector == nil ? value.operation != .add : value.operation == .add
        }
        func isSupported(_ value: IRExpr) -> Bool {
            if isIntValue(value) { return true }
            if selector == nil {
                return isFailureSite(value) && value.children.count == 2 && value.children.allSatisfy(isIntValue)
            }
            if isBoolValue(value) { return true }
            var pending = [value]
            while let part = pending.popLast() {
                if isIntValue(part) { continue }
                guard isFailureSite(part), part.children.count == 2 else { return false }
                pending.append(contentsOf: part.children)
            }
            return true
        }
        // Branchwise alternatives retain their total shared-prefix profile.
        let sharedCanFail: Bool
        if selector != nil {
            guard prefix.allSatisfy({ isSupported($0.value) }) else { return [] }
            sharedCanFail = prefix.contains { isFailureSite($0.value) }
        } else {
            guard prefix.allSatisfy({ isIntValue($0.value) }) else { return [] }
            sharedCanFail = false
        }

        func withPrefix(_ body: IRAction) -> IRAction {
            prefix.reversed().reduce(body) { rest, definition in
                .define(definition.binder, definition.value, rest)
            }
        }
        func arm(_ body: IRAction, ordinal: Int) -> (region: AlternativeFailureRegion, canFail: Bool)? {
            let (local, frame) = splitDefinitions(body)
            guard local.allSatisfy({ isSupported($0.value) }) else { return nil }
            let canFail = local.contains { isFailureSite($0.value) }
            guard selector != nil || canFail else { return nil }

            var pending = [frame]
            var targets: [BinderID: VariableID] = [:]
            while let part = pending.popLast() {
                switch part {
                case .and(let left, let right):
                    pending.append(right)
                    pending.append(left)
                case .assign(let target, let value) where target == counter:
                    guard value.children.isEmpty else { return nil }
                    switch value.operation {
                    case .controlLocation: break
                    case .stateVariable(let id) where id == target: break
                    default: return nil
                    }
                case .assign(let target, let value) where isIntValue(value) || (selector != nil && isBoolValue(value)):
                    if case .boundValue(let binder) = value.operation {
                        guard targets.updateValue(target, forKey: binder) == nil else { return nil }
                    }
                case .guard_(let condition) where condition.children.isEmpty &&
                    (condition.operation == .value(.boolean(true))
                     || (entryGuard != nil && condition.operation == .value(.boolean(false)))):
                    break
                case .unchanged:
                    break
                default:
                    return nil
                }
            }
            let definitions = (prefix + local).map(\.binder)
            guard Set(definitions).count == definitions.count else { return nil }
            var mapped: [AlternativeFailureRegion.Binding] = []
            for binder in definitions {
                let terminal = targets[binder]
                guard let target = binder.displacedAssignmentTarget ?? terminal,
                      terminal == nil || terminal == target else { return nil }
                mapped.append((binder, target))
            }
            return (.init(armOrdinal: ordinal, body: withPrefix(body), sharedBindingCount: prefix.count,
                          selector: selector, entryGuard: entryGuard, bindings: mapped), canFail)
        }
        guard let first = arm(left, ordinal: 0), let second = arm(right, ordinal: 1),
              sharedCanFail || first.canFail || second.canFail,
              Set(first.region.bindings.dropFirst(prefix.count).map(\.binder))
                .isDisjoint(with: second.region.bindings.dropFirst(prefix.count).map(\.binder)),
              first.region.bindings.prefix(prefix.count)
                .elementsEqual(second.region.bindings.prefix(prefix.count),
                    by: { $0.binder == $1.binder && $0.target == $1.target })
        else { return [] }
        return [first.region, second.region]
    }
    // The flat adapter keeps its existing arm identities. For a nested fork,
    // number its scoped arms when visiting each choice, before visiting its children.
    private func nestedAlternativeFailureRegions(counter: VariableID?) -> [AlternativeFailureRegion] {
        typealias Definition = (binder: BinderID, value: IRExpr, arm: Int?)
        var nextArm = 0
        var sawNestedFork = false
        var regions: [AlternativeFailureRegion] = []
        var sites: [BinderID: Int] = [:]

        func isScalar(_ value: IRExpr) -> Bool {
            guard value.children.isEmpty, value.resultType == .int || value.resultType == .bool else { return false }
            switch value.operation {
            case .value(.integer), .value(.boolean), .stateVariable, .boundValue: return true
            default: return false
            }
        }

        func isScalarTest(_ value: IRExpr) -> Bool {
            guard value.resultType == .bool else { return false }
            if isScalar(value) { return true }
            return (value.operation == .lessThan || value.operation == .equal)
                && value.children.count == 2
                && value.children.allSatisfy { $0.resultType == .int && isScalar($0) }
        }

        func isAssignmentValue(_ value: IRExpr) -> Bool {
            var pending = [value]
            while let part = pending.popLast() {
                if isScalar(part) { continue }
                guard part.isObservedAlternativeIntegerOperation, part.children.count == 2 else { return false }
                pending.append(contentsOf: part.children)
            }
            return true
        }

        func retain(_ frame: IRAction, definitions: [Definition]) -> Bool {
            var pending = [frame]
            var targets: [BinderID: VariableID] = [:]
            while let part = pending.popLast() {
                switch part {
                case .and(let left, let right):
                    pending.append(right)
                    pending.append(left)
                case .assign(let target, let value) where target == counter:
                    guard value.children.isEmpty else { return false }
                    switch value.operation {
                    case .controlLocation: break
                    case .stateVariable(let id) where id == target: break
                    default: return false
                    }
                case .assign(let target, let value) where isScalar(value):
                    if case .boundValue(let binder) = value.operation,
                       targets.updateValue(target, forKey: binder) != nil { return false }
                // Frame completion can balance a trailing guard into the terminal conjunction.
                case .guard_(let test) where isScalarTest(test):
                    break
                case .unchanged:
                    break
                default:
                    return false
                }
            }
            var bindings: [AlternativeFailureRegion.Binding] = []
            for definition in definitions {
                let terminal = targets[definition.binder]
                guard let target = definition.binder.displacedAssignmentTarget ?? terminal,
                      terminal == nil || terminal == target else { return false }
                bindings.append((definition.binder, target))
                guard definition.value.isObservedAlternativeIntegerOperation else { continue }
                if let index = sites[definition.binder] {
                    let previous = regions[index]
                    guard previous.bindings.elementsEqual(bindings, by: { $0.binder == $1.binder && $0.target == $1.target }),
                          previous.armOrdinal == (definition.arm ?? 0) else { return false }
                } else {
                    sites[definition.binder] = regions.count
                    regions.append(.init(armOrdinal: definition.arm ?? 0, observesWholeAction: true, body: self,
                        sharedBindingCount: definition.arm == nil ? bindings.count : 0,
                        selector: nil, entryGuard: nil, bindings: bindings))
                }
            }
            return true
        }

        var pending: [(node: IRAction, definitions: [Definition], arm: Int?)] = [(self, [], nil)]
        while let (node, definitions, arm) = pending.popLast() {
            let first: IRAction
            let second: IRAction
            switch node {
            case .define(let binder, let value, let body):
                guard isAssignmentValue(value) else { return [] }
                pending.append((body, definitions + [(binder, value, arm)], arm))
                continue
            case .and(.guard_(let condition), let body) where isScalarTest(condition):
                pending.append((body, definitions, arm))
                continue
            case .ifElse(let condition, let yes, let no):
                guard isScalarTest(condition) else { return [] }
                (first, second) = (yes, no)
            case .or(let left, let right):
                (first, second) = (left, right)
            default:
                guard retain(node, definitions: definitions) else { return [] }
                continue
            }
            sawNestedFork = sawNestedFork || arm != nil
            pending.append((second, definitions, nextArm + 1))
            pending.append((first, definitions, nextArm))
            nextArm += 2
        }
        return sawNestedFork ? regions : []
    }

}

package extension IRExpr {
    var isObservedAlternativeIntegerOperation: Bool {
        resultType == .int && [.add, .divide, .integerDivide, .modulo, .swiftQuotient, .swiftRemainder].contains(operation)
    }
}
