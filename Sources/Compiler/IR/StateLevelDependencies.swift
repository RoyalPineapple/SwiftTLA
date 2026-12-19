import SwiftTLA

/// The state dependency of a specialized expression, including only arguments that its calls demand.
/// This tracks the constant/state distinction used by formal state predicates.
struct StateLevelDependencies {
    private struct Demand: Equatable {
        var readsState = false
        var parameters: Set<Int> = []
    }

    private let functions: [Demand]

    init(functions: [ResolvedFunction]) {
        let parameterIndices = functions.map { function in
            Dictionary(uniqueKeysWithValues: function.parameters.enumerated().map { ($1.binder, $0) })
        }
        // A helper can read state through a recursive call or ignore a state-valued argument. Propagate only demanded reads.
        // [Compiler invariants](../README.md#state-dependencies)
        var demands = Array(repeating: Demand(), count: functions.count)
        var changed = true
        while changed {
            changed = false
            for (index, function) in functions.enumerated() {
                let roots = [function.body] + (function.domainGuard.map { [$0] } ?? [])
                let demand = Self.demand(in: roots, parameters: parameterIndices[index], functions: demands)
                if demand != demands[index] {
                    demands[index] = demand
                    changed = true
                }
            }
        }
        self.functions = demands
    }

    func readsState(in expression: IRExpr, loweredRequirements: CompiledStateRequirements) -> Bool {
        // Imported modules keep lowered operator references and their own substitution scopes.
        // With no resolved functions, the lowerer's dependency walk has already handled these.
        if functions.isEmpty { return !loweredRequirements.variables.isEmpty }
        return Self.demand(in: [expression], parameters: [:], functions: functions).readsState
    }

    private static func demand(
        in roots: [IRExpr], parameters: [BinderID: Int], functions: [Demand]
    ) -> Demand {
        var result = Demand()
        var pending = roots
        while let expression = pending.popLast() {
            switch expression.operation {
            case .stateVariable:
                result.readsState = true
            case .boundValue(let binder):
                if let index = parameters[binder] { result.parameters.insert(index) }
            case .call(let id):
                let callee = functions[id.ordinal]
                if callee.readsState { result.readsState = true }
                for (index, argument) in expression.children.enumerated() where callee.parameters.contains(index) {
                    pending.append(argument)
                }
                continue
            default:
                break
            }
            expression.forEachStructuralOperand { _, child in pending.append(child) }
        }
        return result
    }
}
