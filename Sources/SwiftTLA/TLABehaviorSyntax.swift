import TLAPlusSyntax

extension TLAModuleSource.Section {
    static func definition(_ name: String, body: TLAExpressionSource) throws -> Self {
        try RenderedSpecificationDefinition.definition(named: name, predicates: [body])
    }

    /// An authored sole Next already supplies its definition.
    static func next(invocations: [TLAExpressionSource]) throws -> Self? {
        if invocations.count == 1, let node = invocations[0].expression,
           node.expressionKind == .reference, node.tokens().first?.text == "Next" {
            return nil
        }
        return try RenderedSpecificationDefinition.definition(named: "Next", predicates: invocations, junction: .or)
    }
}
