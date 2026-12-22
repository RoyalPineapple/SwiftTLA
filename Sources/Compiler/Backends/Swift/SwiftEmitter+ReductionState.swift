extension SwiftEmitter {
    /// Use the current machine's configuration, never the initializer's start
    /// predicate. A cache entry describes a reachable state at any depth.
    func reductionStateBindings(configuration: String, canRestore: Bool, emptyEffects: String) -> String {
        guard canRestore, !model.surface.isOwnPart else { return "" }
        let settings = configuration.isEmpty ? "SwiftTLA.TLAStateProjection(validating: [])" : "configuration.formalParameters()"
        let bindings = model.api.variables.map { variable in
            let index = variable.id.ordinal
            let token = "SwiftTLA._nativeFormalProjectionToken(Self.__swifttlaFormalProjectionTokens, at: \(index))"
            let field = "_execution.state.\(variable.swiftIdentifier)"
            return "guard let _field\(index) = _saved._restoringField(\(token), matching: \(field)) else { return nil }"
        }
        let fields = model.api.variables.map { "\($0.argumentLabel): _field\($0.id.ordinal)" }.joined(separator: ", ")
        return """
        @_documentation(visibility: internal)
        public func _reductionConfiguration() throws -> SwiftTLA.TLAStateProjection? { try \(settings) }
        @_documentation(visibility: internal)
        public func _restoringReductionState(_ _saved: SwiftTLA.TLAStateProjection) throws -> Self? {
            guard _saved.entries.count == \(program.layout.variables.count) else { return nil }
            \(bindings.joined(separator: "\n"))
            let _result = Self(execution: Snapshot(state: State(\(fields))\(emptyEffects))\(configuration))
            guard try _result.formalProjection(of: _result.snapshot) == _saved else { return nil }
            return _result
        }
        """
    }
}
