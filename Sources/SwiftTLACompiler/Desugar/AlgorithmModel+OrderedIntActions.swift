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
        guard steps.allSatisfy({ $0.loopCondition == nil }), steps.contains(where: { !$0.statements.isEmpty }),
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
        for statement in steps.flatMap(\.statements) {
            guard case .set(.root(let root), let value) = statement, roots.contains(root), isOrderedInt(value) else {
                return []
            }
        }
        return Set(steps.filter { !$0.statements.isEmpty }.map(\.label.name)
            + [CompilerControlSymbol.terminatingAction.rawValue])
    }
}
