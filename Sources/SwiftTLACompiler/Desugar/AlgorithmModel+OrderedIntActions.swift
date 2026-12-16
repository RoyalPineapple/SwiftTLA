import SwiftTLA

extension AlgorithmModel {
    /// The actions of a straight-line Int algorithm: every label assigns Int roots from Int literals,
    /// Int reads and additions, with no loop. Their additions report an overflow at the failing assignment.
    func orderedIntActionNames(enclosingIntRoots: Set<String>, enumerateInitialControl: Bool) -> Set<String> {
        guard processes.isEmpty, procedures.isEmpty, !enumerateInitialControl else { return [] }
        let steps = sequentialSteps
        let shared = components.compactMap { component -> AlgorithmStateModel? in
            guard case .shared(let state) = component else { return nil }
            return state
        }
        guard steps.allSatisfy({ $0.loopCondition == nil }),
              shared.allSatisfy({ $0.swiftTypeName == "Int" }) else { return [] }
        let roots = enclosingIntRoots.union(shared.map(\.root))
        func isOrderedInt(_ root: StateExpr) -> Bool {
            var pending = [root]
            while let expression = pending.popLast() {
                switch expression {
                case .value(.int): break
                case .variable(let name) where roots.contains(name): break
                case .add(let left, let right): pending += [left, right]
                default: return false
                }
            }
            return true
        }
        var actionNames: Set<String> = []
        for (index, step) in steps.enumerated() {
            let next = steps.indices.contains(index + 1) ? steps[index + 1].label : nil
            // A process turn spells out the linear continuation that the algorithm lowerer otherwise supplies.
            let hasLinearTransfer = switch step.statements.last {
            case .goto(let target)?: target == next
            case .stop?: next == nil
            default: false
            }
            let assignments = hasLinearTransfer ? step.statements.dropLast() : step.statements[...]
            for assignment in assignments {
                guard case .set(.root(let root), let value) = assignment, roots.contains(root), isOrderedInt(value) else {
                    return []
                }
            }
            if !assignments.isEmpty { actionNames.insert(step.label.name) }
        }
        guard !actionNames.isEmpty else { return [] }
        actionNames.insert(CompilerControlSymbol.terminatingAction.rawValue)
        return actionNames
    }
}
