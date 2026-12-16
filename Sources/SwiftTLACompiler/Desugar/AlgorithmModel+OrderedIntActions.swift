import SwiftTLA

extension AlgorithmModel {
    /// Each straight-line turn that assigns Int roots from literals, reads and additions can report
    /// overflow at its failing assignment, even when another turn branches or loops.
    func orderedIntActionNames(enclosingIntRoots: Set<String>, enumerateInitialControl: Bool) -> Set<String> {
        guard processes.isEmpty, procedures.isEmpty, !enumerateInitialControl else { return [] }
        let steps = sequentialSteps
        let sharedIntRoots = components.compactMap { component -> String? in
            guard case .shared(let state) = component, state.swiftTypeName == "Int" else { return nil }
            return state.root
        }
        let roots = enclosingIntRoots.union(sharedIntRoots)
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
            guard step.loopCondition == nil else { continue }
            let next = steps.indices.contains(index + 1) ? steps[index + 1].label : nil
            // A process turn spells out the linear continuation that the algorithm lowerer otherwise supplies.
            let hasLinearTransfer = switch step.statements.last {
            case .goto(let target)?: target == next
            case .stop?: next == nil
            default: false
            }
            let assignments = hasLinearTransfer ? step.statements.dropLast() : step.statements[...]
            let hasOnlyIntAssignments = assignments.allSatisfy { assignment in
                guard case .set(.root(let root), let value) = assignment else { return false }
                return roots.contains(root) && isOrderedInt(value)
            }
            if !assignments.isEmpty, hasOnlyIntAssignments { actionNames.insert(step.label.name) }
        }
        guard !actionNames.isEmpty else { return [] }
        actionNames.insert(CompilerControlSymbol.terminatingAction.rawValue)
        return actionNames
    }
}
