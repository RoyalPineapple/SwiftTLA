package enum SymmetryDomain: Hashable, Sendable {
  case finite(Set<TLAValue>)
  case parameter(ParameterReference)
  case independentParameters(ParameterReference, ParameterReference)
}

package struct SymmetrySetDecl: SpecComponent, Sendable {
  package let variableName: String
  package let domain: SymmetryDomain
  package let sourceIssue: SourceModelIssue?

  package init(_ variableName: String, _ values: Set<TLAValue>, sourceIssue: SourceModelIssue? = nil) {
    self.init(variableName, domain: .finite(values), sourceIssue: sourceIssue)
  }

  package init(_ variableName: String, domain: SymmetryDomain, sourceIssue: SourceModelIssue? = nil) {
    self.variableName = variableName
    self.domain = domain
    self.sourceIssue = sourceIssue
  }

  package func resolved() -> SymmetrySet {
    SymmetrySet(variableName: variableName, domain: domain, sourceIssue: sourceIssue)
  }
}

package func Symmetry(_ variableName: String, _ values: Set<some TLAValueConvertible>) -> SymmetrySetDecl {
  finiteSymmetryDeclaration(variableName, values)
}

package func Symmetry(_name: String = "", _ values: Set<some TLAValueConvertible>) -> SymmetrySetDecl {
  finiteSymmetryDeclaration(_name, values)
}

private func finiteSymmetryDeclaration<Member: TLAValueConvertible & Hashable>(
  _ name: String, _ values: Set<Member>
) -> SymmetrySetDecl {
  let converted = Set(values.map(\.tlaValue))
  let issue = values.compactMap(\.sourceIssue).first
    ?? (converted.count == values.count ? nil : .formalDeclaration(
      kind: "symmetry", name: name, problem: "distinct Swift members have the same formal value"))
  return SymmetrySetDecl(name, converted, sourceIssue: issue)
}

package func Symmetry<Domain: FormalSetValue>(_ name: String, _ members: ModelParameter<Domain>) -> SymmetrySetDecl {
  SymmetrySetDecl(name, domain: .parameter(members.reference))
}

package func Symmetry<Domain: FormalSetValue>(_name: String = "", _ members: ModelParameter<Domain>) -> SymmetrySetDecl {
  SymmetrySetDecl(_name, domain: .parameter(members.reference))
}

/// Permute values within each set independently.
package func Symmetry<A: FormalSetValue, B: FormalSetValue>(
  _name: String = "", independently first: ModelParameter<A>, _ second: ModelParameter<B>
) -> SymmetrySetDecl {
  SymmetrySetDecl(_name, domain: .independentParameters(first.reference, second.reference))
}

/// Permute values within each set independently, registered under a literal name.
package func Symmetry<A: FormalSetValue, B: FormalSetValue>(
  _ name: String, independently first: ModelParameter<A>, _ second: ModelParameter<B>
) -> SymmetrySetDecl {
  SymmetrySetDecl(name, domain: .independentParameters(first.reference, second.reference))
}

extension TLASpec {
  package func renderedDeclarationNames(includingActions: Bool = true, includingVariables: Bool = true,
    includingProperties: Bool = true) -> Set<String> {
    var names = Set(
      constants.map(\.name)
        + formalParameters.map(\.name)
        + recursiveFuncs.map(\.name)
        + formalOperatorDefinitions.map(\.name)
        + moduleInstances.map(\.name)
    )
    if includingProperties {
      names.formUnion(invariants.map(\.name) + reachabilityProperties.map(\.name)
        + temporalProperties.map(\.name))
    }
    if includingVariables { names.formUnion(variables.map { $0.tlaName ?? $0.name }) }
    if includingActions { names.formUnion(actions.map(\.name)) }
    return names
  }

  package func validateSymmetryDeclarations() throws {
    var renderedSymbols = renderedDeclarationNames()

    var names = Set<String>()

    for (index, symmetry) in symmetrySets.enumerated() {
      let path = "symmetrySets[\(index)]"
      if let issue = symmetry.sourceIssue {
        throw symmetryDiagnostic(path: "\(path).values",
          expected: "distinct valid formal members", actual: issue.description)
      }
      guard symmetry.variableName.isEmpty == false,
            case .some = TLAStateProjection.Token(validating: symmetry.variableName) else {
        throw symmetryDiagnostic(
          path: "\(path).name",
          expected: "a non-empty formal identifier",
          actual: symmetry.variableName.isEmpty ? "an empty name" : "'\(symmetry.variableName)'"
        )
      }
      guard names.insert(symmetry.variableName).inserted else {
        throw symmetryDiagnostic(
          path: "\(path).name",
          expected: "one direct symmetry declaration named '\(symmetry.variableName)'",
          actual: "a duplicate declaration"
        )
      }
      let renderedSymbol = "Symm\(symmetry.variableName)"
      guard renderedSymbols.insert(renderedSymbol).inserted else {
        throw symmetryDiagnostic(
          path: "\(path).renderedName",
          expected: "an unclaimed rendered symbol",
          actual: "'\(renderedSymbol)' is already declared"
        )
      }
    }
  }

  private func symmetryDiagnostic(
    path: String,
    expected: String,
    actual: String
  ) -> CompilationDiagnostic {
    CompilationDiagnostic(
      code: .invalidSymmetryDeclaration,
      stage: .validation,
      path: path,
      expected: expected,
      actual: actual,
      nextSafeAction: "Correct the direct symmetry declaration, then compile again."
    )
  }
}
