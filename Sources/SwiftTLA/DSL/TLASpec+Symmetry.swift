import Foundation

package struct SymmetryReference: Hashable, Sendable {
  private let identity = UUID()
}

package enum SymmetryDomain: Hashable, Sendable {
  case finite(Set<TLAValue>)
  case parameter(ParameterReference)
  case independentParameters(ParameterReference, ParameterReference)

  package func renderedPermutations(parameterNames: [ParameterReference: String]) -> String? {
    switch self {
    case .finite(let values):
      return "Permutations({\(values.sorted().map(\.description).joined(separator: ", "))})"
    case .parameter(let reference):
      return parameterNames[reference].map { "Permutations(\($0))" }
    case .independentParameters(let first, let second):
      guard let a = parameterNames[first], let b = parameterNames[second] else { return nil }
      return "Permutations(\(a)) \\union Permutations(\(b))"
    }
  }
}

package struct SymmetrySetDecl: SpecComponent, Sendable {
  package let variableName: String
  package let reference: SymmetryReference
  package let domain: SymmetryDomain
  package let sourceIssue: SourceModelIssue?

  package init(_ variableName: String, _ values: Set<TLAValue>, sourceIssue: SourceModelIssue? = nil) {
    self.init(variableName, domain: .finite(values), sourceIssue: sourceIssue)
  }

  package init(_ variableName: String, domain: SymmetryDomain, sourceIssue: SourceModelIssue? = nil) {
    self.variableName = variableName
    reference = .init()
    self.domain = domain
    self.sourceIssue = sourceIssue
  }

  package func resolved() -> SymmetrySet {
    return SymmetrySet(variableName: variableName, domain: domain, reference: reference, sourceIssue: sourceIssue)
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
        + temporalProperties.map(\.name) + refinements.map(\.name))
    }
    if includingVariables { names.formUnion(variables.map { $0.tlaName ?? $0.name }) }
    if includingActions { names.formUnion(actions.map(\.name)) }
    return names
  }

  package func validateSymmetryDeclarations() throws {
    var renderedSymbols = renderedDeclarationNames()

    var names = Set<String>()
    var domainOwner: [TLAValue: String] = [:]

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

      /// Nil when the parameter has no domain: its members are given with the configuration, and the
      /// formal export checks them there.
      func members(of reference: ParameterReference) throws -> Set<TLAValue>? {
        guard let parameter = parameters.first(where: { $0.reference == reference }) else {
          throw symmetryDiagnostic(path: "\(path).values",
            expected: "a model-owned set parameter", actual: "a foreign parameter")
        }
        guard let domain = parameter.domain else { return nil }
        guard let values = possibleSymmetryValues(in: domain) else {
          throw symmetryDiagnostic(path: "\(path).values",
            expected: "a finite domain of nonempty atomic member sets",
            actual: "an unsupported parameter domain")
        }
        return values
      }
      let possibleValues: Set<TLAValue>
      switch symmetry.domain {
      case .finite(let values): possibleValues = values
      case .parameter(let reference):
        guard let values = try members(of: reference) else { continue }
        possibleValues = values
      case .independentParameters(let first, let second):
        guard let a = try members(of: first), let b = try members(of: second) else { continue }
        guard !a.isEmpty, !b.isEmpty, a.isDisjoint(with: b) else {
          throw symmetryDiagnostic(path: "\(path).values",
            expected: "two nonempty disjoint symmetry domains", actual: "empty or overlapping domains")
        }
        possibleValues = a.union(b)
      }
      guard !possibleValues.isEmpty else {
        throw symmetryDiagnostic(
          path: "\(path).values",
          expected: "at least one symmetric value",
          actual: "an empty domain"
        )
      }

      for value in possibleValues.sorted() {
        switch value {
        case .int, .bool, .string, .constant:
          break
        case .set, .tuple, .record, .function:
          throw symmetryDiagnostic(
            path: "\(path).values",
            expected: "atomic integers, booleans, strings, or model constants",
            actual: "a composite symmetry member: \(value)"
          )
        }
      }

      if let overlap = possibleValues.sorted().first(where: domainOwner.keys.contains),
         let owner = domainOwner[overlap] {
        throw symmetryDiagnostic(
          path: "\(path).values",
          expected: "a domain disjoint from every other symmetry declaration",
          actual: "\(overlap) is already owned by \(owner)"
        )
      }
      for value in possibleValues {
        domainOwner[value] = "direct symmetry '\(symmetry.variableName)'"
      }
    }
  }

  private func possibleSymmetryValues(
    in domain: StateExpr, visited: Set<ParameterReference> = []
  ) -> Set<TLAValue>? {
    let alternatives: [StateExpr]
    switch domain {
    case .setLiteral(let values): alternatives = values
    case .value(.set(let values)): alternatives = values.map(StateExpr.value)
    case .powerSet, .typedEmptySet: return []
    case .setDifference(.powerSet(let members), .setLiteral(let excluded))
      where excluded.count == 1 && literalSymmetrySet(excluded[0])?.isEmpty == true:
      if let values = literalSymmetrySet(members) { return values }
      guard case .parameter(let reference) = members,
            !visited.contains(reference),
            let parameter = parameters.first(where: { $0.reference == reference }),
            let domain = parameter.domain else { return nil }
      return possibleSymmetryValues(in: domain, visited: visited.union([reference]))
    default: return nil
    }
    let candidates = alternatives.map(literalSymmetrySet)
    guard candidates.allSatisfy({ $0 != nil }) else { return nil }
    let values = candidates.compactMap { $0 }
    guard values.allSatisfy({ !$0.isEmpty }) else { return [] }
    return Set(values.flatMap { $0 })
  }

  private func literalSymmetrySet(_ expression: StateExpr) -> Set<TLAValue>? {
    switch expression {
    case .value(.set(let values)): return values
    case .typedEmptySet: return []
    case .assertView(let source, let shape):
      guard let members = literalSymmetrySet(source), shape.accepts(CompiledValue(formal: .set(members))) else {
        return nil
      }
      return members
    case .setLiteral(let values):
      let members = values.compactMap { value -> TLAValue? in
        if case .value(let literal) = value { return literal }
        return nil
      }
      return members.count == values.count ? Set(members) : nil
    default: return nil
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
