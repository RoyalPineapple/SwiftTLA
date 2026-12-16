extension TLASpec {
    /// Supplies an operator-only library to the typed formal module linker.
    /// A named instance substitutes each formal variable parameter.
    @_spi(FormalLibrary)
    public init(
        formalLibrary name: String,
        extending standardModules: [StandardModule],
        imports: [TLASpec],
        variableParameters: [String] = [],
        operators: [FormalOperatorDecl]
    ) {
        self.init(
            name: name,
            variables: [],
            formalParameters: variableParameters.map { FormalModuleParameter($0, kind: .variable) },
            actions: [],
            invariants: [],
            extendsModules: standardModules,
            formalOperatorDefinitions: operators.map(\.definition),
            imports: imports
        )
    }
}
