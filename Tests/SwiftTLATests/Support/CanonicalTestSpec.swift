@testable import SwiftTLA
@testable import SwiftTLACompiler

func loweredSourceSpecification(_ algorithm: Algorithm) throws -> TLASpec {
    try TLASpec(algorithm.model.name) { algorithm }.loweredSourceModel()
}

func renderedSourceAlgorithmPlusCal(_ algorithm: Algorithm,
    registering domains: [any FiniteTLAValueDomain.Type] = []) throws -> String {
    try TLASpec(algorithm.model.name) { algorithm }
        .compile()
        .productExport(registering: domains).plusCalBundle()
        .root
        .tla
}

func canonicalTestSpec(
    variables: [(name: String, initialization: VariableInitialization)] = [],
    actions: [(name: String, body: ActionExpr, bindings: [ActionBinding])] = [],
    invariants: [(name: String, body: StateExpr)] = [],
    temporal: [(name: String, expr: TemporalCondition<StateExpr>)] = [],
    fairness: [FairnessCondition] = [],
    constraint: StateExpr? = nil,
    imports: [TLASpec] = [],
    importConfigurations: [FormalModuleConfiguration] = [],
    moduleInstances: [FormalModuleInstance] = [],
    formalParameters: [FormalModuleParameter] = [],
    formalOperatorDefinitions: [FormalOperatorDefinition] = [],
    symmetrySets: [SymmetrySet] = []
) -> TLASpec {
    TLASpec(
        name: "CanonicalTestSpec",
        variables: variables.map {
            NamedVar(name: $0.name, initialization: $0.initialization, origin: .source)
        },
        formalParameters: formalParameters,
        actions: actions.map {
            NamedAction(name: $0.name, body: $0.body, bindings: $0.bindings)
        },
        invariants: invariants.map { NamedStatePredicate(name: $0.name, body: $0.body) },
        temporalProperties: temporal.map { NamedTemporal(name: $0.name, expr: $0.expr) },
        fairness: fairness,
        constraints: constraint.map { [.init($0)] } ?? [],
        formalOperatorDefinitions: formalOperatorDefinitions,
        imports: imports,
        importConfigurations: importConfigurations,
        moduleInstances: moduleInstances,
        symmetrySets: symmetrySets
    )
}

extension Algorithm {
    func withFormalDeclarations(_ variables: [VarDecl]) -> Algorithm {
        let declarations = variables.map {
            AlgorithmComponentModel.shared(.init(root: $0.name, initialization: $0.initialization,
                tlaName: $0.tlaName, displayLabel: $0.displayLabel, swiftTypeName: $0.generatedSwiftType))
        }
        return Algorithm(model: .init(name: model.name, displayLabel: model.displayLabel,
            sequentialFairness: model.sequentialFairness, components: declarations + model.components))
    }
}

/// The text of an exported PlusCal file that the translator keeps: everything except our translation.
/// The translator writes its own `Termination` there, so an author's declaration may not take that name.
func outsideTranslation(_ plusCal: String) -> String {
    guard let begin = plusCal.range(of: "\\* BEGIN TRANSLATION"),
          let end = plusCal.range(of: "\\* END TRANSLATION") else { return plusCal }
    return String(plusCal[..<begin.lowerBound] + plusCal[end.upperBound...])
}
