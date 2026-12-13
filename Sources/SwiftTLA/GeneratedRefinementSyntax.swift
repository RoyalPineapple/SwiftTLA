import TLAPlusSyntax

extension TLAExpressionSource {
    /// Group each substitution once. The action frame uses these same operands
    /// in target declaration order, independent of WITH's sorted parameter order.
    func refinementOperand() throws -> Self {
        if let operand = try TLAModuleSource.Section.substitutionExpression(self) {
            return .syntax(.parentheses(operand))
        }
        // External mappings can include opaque TLA fragments with trailing trivia.
        return .text("(\(self))")
    }
}

extension TLAModuleSource.Section {
    func initialAndNextRefinement(_ name: String, through alias: String,
                                  targetVariables: [String], bindings: [String: TLAExpressionSource]) throws -> Self {
        let variables = Set(targetVariables)
        let complete = !variables.isEmpty && variables.count == targetVariables.count
            && variables == Set(bindings.keys) && targetVariables.allSatisfy(isTLADeclarationName)
        // Hidden control must stay in the target frame if the mapping covers only user fields.
        let mapped = complete ? targetVariables.compactMap { bindings[$0] } : []
        let values = mapped.compactMap(\.expression)
        if case .syntax(let declarations) = self, case .instance(let instance)? = declarations.first,
           values.count == mapped.count, let id = try? IdentifierSyntax(validating: name) {
            let frame: ExprSyntax
            switch values.count {
            case 0: frame = instance.reference(to: try IdentifierSyntax(validating: "vars"))
            case 1: frame = values[0]
            default: frame = .tuple(values)
            }
            let initial = instance.reference(to: try IdentifierSyntax(validating: "Init"))
            let next = instance.reference(to: try IdentifierSyntax(validating: "Next"))
            let steps = try ExprSyntax.alwaysStuttering(action: next, frame: frame)
            let property = ExprSyntax.binary(initial, .and, steps, grouping: .byPrecedence)
            return try .syntax(DeclListSyntax([.definition(OperatorDeclSyntax(id.text, body: property))]))
        }

        // Raw external substitutions and names outside the syntax library's identifier grammar.
        let contents: String
        switch mapped.count {
        case 0: contents = "\(alias)!vars"
        case 1: contents = mapped[0].description
        default: contents = "<<\(mapped.map(\.description).joined(separator: ", "))>>"
        }
        return .rendered("\(name) == \(alias)!Init /\\ [][\(alias)!Next]_\(contents)")
    }
}
