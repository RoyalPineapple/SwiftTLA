package struct AuthoredPlusCalAlgorithmPlan: Sendable {
    package let name: String
    package let renderedName: String
    package let sequentialFairness: SequentialAlgorithmFairness
    package let shared: [AlgorithmStateModel]
    package let procedures: [AlgorithmProcedureModel]
    package let processes: [AuthoredPlusCalProcessPlan]
    package let sequentialSteps: [AlgorithmStepModel]

    package init(_ source: AlgorithmModel, enclosingVariables: [NamedVar] = []) {
        let algorithm = source.plusCalProjection(enclosingVariables: enclosingVariables)
        var used = algorithm.authoredIdentifiers
        var renderedName = algorithm.name
        while isPlusCalDeclarationName(renderedName) == false {
            renderedName = "_\(renderedName)"
        }
        renderedName = StateExpr.freshBoundName(renderedName, avoiding: used)
        used.insert(renderedName)
        let processNames = algorithm.processes.indices.map { index in
            if let name = algorithm.processes[index].name { return name }
            let stem = "pcalProcess\(index + 1)"
            var candidate = stem
            var suffix = 2
            while used.contains(candidate) {
                candidate = "\(stem)_\(suffix)"
                suffix += 1
            }
            used.insert(candidate)
            return candidate
        }

        name = algorithm.name
        self.renderedName = renderedName
        sequentialFairness = algorithm.sequentialFairness
        shared = algorithm.components.compactMap {
            guard case .shared(let declaration) = $0 else { return nil }
            return declaration
        }
        procedures = algorithm.procedures
        processes = zip(algorithm.processes, processNames).enumerated().map { index, value in
            .init(
                process: value.0,
                name: value.1,
                owner: .process(
                    algorithm: algorithm.name,
                    ordinal: index,
                    typeName: value.0.typeName
                )
            )
        }
        sequentialSteps = algorithm.sequentialSteps
    }

    package var processNames: [String] {
        processes.map(\.name)
    }
}

package struct AuthoredPlusCalProcessPlan: Sendable {
    package let name: String
    package let owner: ControlOwner
    package let swiftType: String
    package let fixedID: StateExpr?
    package let domain: StateExpr
    package let fairness: AlgorithmFairness
    package let fairnessExcludedLabels: [AlgorithmLabelModel]
    package let locals: [AlgorithmStateModel]
    package let steps: [AlgorithmStepModel]

    package init(process: AlgorithmProcessModel, name: String, owner: ControlOwner) {
        self.name = name
        self.owner = owner
        swiftType = process.typeName
        fixedID = process.population.fixedID
        domain = process.domain
        fairness = process.fairness
        fairnessExcludedLabels = process.fairnessExcludedLabels
        locals = process.components.compactMap {
            guard case .local(let declaration) = $0 else { return nil }
            return declaration
        }
        steps = process.steps
    }
}

package indirect enum AlgorithmComponentModel: Sendable {
    case shared(AlgorithmStateModel)
    case process(AlgorithmProcessModel)
    case procedure(AlgorithmProcedureModel)
    case invariant(NamedStatePredicate)
    case reachable(NamedStatePredicate)
    case temporal(NamedTemporal)
    case formalOperator(FormalOperatorDefinition)
    /// A TLC state-space bound whose excluded states are omitted from exploration.
    case stateConstraint(ModelPredicateClause)
    case actionConstraint(ModelPredicateClause)
    case invalidPlacement(InvalidAlgorithmComponent)
    case local(AlgorithmStateModel)
    case step(AlgorithmStepModel)
}
