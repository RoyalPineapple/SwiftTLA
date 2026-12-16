import Foundation

/// Imports a named TLA+ module as a source dependency.
///
/// The exporter writes the module separately and the consumer emits an
/// `EXTENDS` relationship, matching TLA+ module semantics.
package struct FormalModuleReplacement: Sendable, Equatable {
  /// The imported module operator to replace in a TLC configuration.
  package let operatorName: String
  /// The consumer-module definition that supplies the replacement value.
  package let definitionName: String
  /// The finite formal expression used by both SwiftTLA and TLC.
  package let expression: StateExpr

  package init(operatorName: String, definitionName: String, expression: StateExpr) {
    self.operatorName = operatorName
    self.definitionName = definitionName
    self.expression = expression
  }
}

/// Typed TLC configuration for one imported formal module.
///
/// The module remains a separate `.tla` source file. Its replacement values
/// live in the consumer module and are connected with scoped `.cfg` bindings.
package struct FormalModuleConfiguration: Sendable, Equatable {
  package let moduleName: String
  package let replacements: [FormalModuleReplacement]

  package init(moduleName: String, replacements: [FormalModuleReplacement]) {
    self.moduleName = moduleName
    self.replacements = replacements
  }
}

/// An actual expression supplied to a parameter of a named module instance.
package struct ModuleArgument: Sendable, Equatable {
  package let parameter: String
  package let value: StateExpr

  package init(_ parameter: String, value: some StateExprConvertible) {
    self.parameter = parameter
    self.value = value.stateExpr
  }

  package init(_ parameter: String, expression: StateExpr) {
    self.parameter = parameter
    self.value = expression
  }
}

/// A named TLA+ module instance.
///
/// `Instance("CC", of: ClientCentric.module)` exports as
/// `CC == INSTANCE ClientCentric` and exposes operators through a namespace
/// such as `CC!Check`.
package struct FormalModuleInstance: SpecComponent, Sendable, Equatable {
  package let name: String
  package let module: TLASpec
  package let arguments: [ModuleArgument]
  package let plusCalPhase: AuthoredPlusCalDeclarationPhase
  package let plusCalDependencies: [String]

  package init(
    _ name: String,
    of module: TLASpec,
    with arguments: [ModuleArgument] = [],
    plusCalPhase: AuthoredPlusCalDeclarationPhase = .prelude,
    dependsOn: [String] = []
  ) {
    self.name = name
    self.module = module
    self.arguments = arguments
    self.plusCalPhase = plusCalPhase
    self.plusCalDependencies = dependsOn
  }

  package static func == (lhs: FormalModuleInstance, rhs: FormalModuleInstance) -> Bool {
    lhs.name == rhs.name && lhs.module.name == rhs.module.name && lhs.arguments == rhs.arguments
      && lhs.plusCalPhase == rhs.plusCalPhase && lhs.plusCalDependencies == rhs.plusCalDependencies
  }

  package var reference: FormalModuleInstanceReference {
    .init(instance: self)
  }

  /// References one operator through this instance's TLA+ namespace.
  ///
  /// The expression exports as `Name!Operator(...)` and the checker resolves
  /// it against this instance's separately declared module.
  package func call(_ operatorName: String, _ arguments: StateExpr...) -> StateExpr {
    .recursiveCall("\(name)!\(operatorName)", arguments)
  }
}

/// A source-model reference to one declared module instance.
package struct FormalModuleInstanceReference: Sendable, Equatable {
  package let namespace: String

  package init(instance: FormalModuleInstance) {
    self.namespace = instance.name
  }

  package func resolves(_ instance: FormalModuleInstance) -> Bool {
    namespace == instance.name
  }
}

/// Applies a formal value operator by its TLA+ name while retaining its result type.
///
/// The operator name and arguments remain in `StateExpr` for binding,
/// evaluation, and TLA+ emission.
public func FormalCall<Result: TLAValueType>(
  _ name: String
) -> Expr<Result> {
  Expr(.operatorApplication(.reference(name, arity: 0), []))
}

/// Applies a nullary formal operator with an explicit result-type witness.
///
/// This form is for a formal value nested in an otherwise uncontextualized
/// expression, such as an imported predicate argument.
public func FormalCall<Result: TLAValueType>(
  as _: Result.Type,
  _ name: String
) -> Expr<Result> {
  checkedImportedRecord(FormalCall(name))
}

public func FormalCall<Result: TLAValueType, Value: StateExprConvertible>(
  _ name: String,
  _ value: Value
) -> Expr<Result> {
  Expr(.operatorApplication(.reference(name, arity: 1), [.value(value.stateExpr)]))
}

public func FormalCall<Result: TLAValueType, Value: StateExprConvertible>(
  as _: Result.Type,
  _ name: String,
  _ value: Value
) -> Expr<Result> {
  checkedImportedRecord(FormalCall(name, value))
}

public func FormalCall<
  Result: TLAValueType,
  First: StateExprConvertible,
  Second: StateExprConvertible
>(
  _ name: String,
  _ first: First,
  _ second: Second
) -> Expr<Result> {
  Expr(.operatorApplication(.reference(name, arity: 2), [
    .value(first.stateExpr), .value(second.stateExpr)
  ]))
}

/// Applies a binary formal operator with an explicit result-type witness.
public func FormalCall<
  Result: TLAValueType,
  First: StateExprConvertible,
  Second: StateExprConvertible
>(
  as _: Result.Type,
  _ name: String,
  _ first: First,
  _ second: Second
) -> Expr<Result> {
  checkedImportedRecord(FormalCall(name, first, second))
}

private func checkedImportedRecord<Result: TLAValueType>(_ value: Expr<Result>) -> Expr<Result> {
  guard case .record = Result.formalValueShape else { return value }
  return Expr(.assertView(value.stateExpr, Result.formalValueShape))
}

/// Applies an executable formal operator exported by a named `INSTANCE`.
///
/// The instance name remains an explicit source-level namespace in the
/// compiled expression.
public func ModuleCall<Result: TLAValueType>(
  _ instance: String,
  _ operatorName: String
) -> Expr<Result> {
  FormalCall("\(instance)!\(operatorName)")
}

public func ModuleCall<Result: TLAValueType, Value: StateExprConvertible>(
  _ instance: String,
  _ operatorName: String,
  _ value: Value
) -> Expr<Result> {
  FormalCall("\(instance)!\(operatorName)", value)
}

public func ModuleCall<
  Result: TLAValueType,
  First: StateExprConvertible,
  Second: StateExprConvertible
>(
  _ instance: String,
  _ operatorName: String,
  _ first: First,
  _ second: Second
) -> Expr<Result> {
  FormalCall("\(instance)!\(operatorName)", first, second)
}

/// Applies a binary imported operator with an explicit result-type witness.
///
/// A record result validates its complete field shape before projection.
public func ModuleCall<
  Result: TLAValueType,
  First: StateExprConvertible,
  Second: StateExprConvertible
>(
  as _: Result.Type,
  _ instance: String,
  _ operatorName: String,
  _ first: First,
  _ second: Second
) -> Expr<Result> {
  FormalCall(as: Result.self, "\(instance)!\(operatorName)", first, second)
}

package struct ImportDecl: SpecComponent {
  package let module: TLASpec
  package let configuration: FormalModuleConfiguration?

  package init(_ module: TLASpec, configuring configuration: FormalModuleConfiguration? = nil) {
    self.module = module
    self.configuration = configuration
  }
}

// swiftlint:disable:next identifier_name
package func Import(_ module: TLASpec) -> ImportDecl { ImportDecl(module) }

// swiftlint:disable:next identifier_name
package func Import(
  _ module: TLASpec,
  configuring configuration: FormalModuleConfiguration
) -> ImportDecl {
  ImportDecl(module, configuring: configuration)
}

// swiftlint:disable identifier_name
/// Adds a named, source-level TLA+ `INSTANCE` declaration.
package func Instance(
  _ name: String,
  of module: TLASpec,
  with arguments: [ModuleArgument] = [],
  plusCalPhase: AuthoredPlusCalDeclarationPhase = .prelude,
  dependsOn: [String] = []
) -> FormalModuleInstance {
  FormalModuleInstance(name, of: module, with: arguments, plusCalPhase: plusCalPhase, dependsOn: dependsOn)
}
// swiftlint:enable identifier_name
