import Foundation

public struct GeneratedModelParameterBinding<Configuration: GeneratedModelFields>: Sendable {
    package let fieldName: String
    package let source: StateExpr
    package let projected: Bool
}

public func Bind<Configuration: GeneratedModelFields, Value: TLAValueType>(
    _ target: KeyPath<Configuration, Value>, to source: some TypedExpression<Value>, _fieldName: String = ""
) -> GeneratedModelParameterBinding<Configuration> {
    let identity = Configuration.fieldIdentities[target]
    return .init(fieldName: identity?.swiftName ?? _fieldName, source: source.stateExpr, projected: false)
}

/// Binds a parameter across distinct Swift types that represent the same complete formal value.
public func Bind<Configuration: GeneratedModelFields, Target: TLAValueType, Source: TLAValueType>(
    _ target: KeyPath<Configuration, Target>, projecting source: some TypedExpression<Source>, _fieldName: String = ""
) -> GeneratedModelParameterBinding<Configuration> {
    let identity = Configuration.fieldIdentities[target]
    return .init(fieldName: identity?.swiftName ?? _fieldName, source: source.stateExpr, projected: true)
}

@resultBuilder
public enum GeneratedModelParameterBuilder<Configuration: GeneratedModelFields> {
    public static func buildExpression(_ binding: GeneratedModelParameterBinding<Configuration>)
        -> GeneratedModelParameterBinding<Configuration> { binding }

    public static func buildBlock(_ bindings: GeneratedModelParameterBinding<Configuration>...)
        -> [GeneratedModelParameterBinding<Configuration>] { bindings }
}

package protocol GeneratedModelInstanceSource: SpecComponent {
    var name: String { get }
    var targetModelType: String { get }
    var fieldBindings: [GeneratedModelFieldBinding] { get }
}

package struct GeneratedModelFieldBinding: Hashable, Sendable {
    package let fieldName: String
    package let source: StateExpr
    package let projected: Bool
    /// The enum type of a `to:`/`from:` value the parser typed, which a formal literal alone does not carry
    /// (`Node.other` encodes to the model value `other`).
    package let valueType: CompiledValueType?

    package init(fieldName: String, source: StateExpr, projected: Bool = false, valueType: CompiledValueType? = nil) {
        self.fieldName = fieldName
        self.source = source
        self.projected = projected
        self.valueType = valueType
    }
}

package struct ParsedGeneratedModelInstance: GeneratedModelInstanceSource {
    package let name: String
    package let targetModelType: String
    package let fieldBindings: [GeneratedModelFieldBinding]

    package init(name: String, targetModelType: String, fieldBindings: [GeneratedModelFieldBinding]) {
        self.name = name
        self.targetModelType = targetModelType
        self.fieldBindings = fieldBindings
    }
}

public struct GeneratedModelInstance<Model: ConfiguredGeneratedModel>: GeneratedModelInstanceSource {
    public let name: String
    package let bindings: [GeneratedModelParameterBinding<Model.Configuration>]
    package let targetModelType: String
    package var fieldBindings: [GeneratedModelFieldBinding] {
        bindings.map { .init(fieldName: $0.fieldName, source: $0.source, projected: $0.projected) }
    }

    package init(name: String, targetModelType: String,
        bindings: [GeneratedModelParameterBinding<Model.Configuration>]) {
        self.name = name
        self.targetModelType = targetModelType
        self.bindings = bindings
    }
}

public func Instance<Model: ConfiguredGeneratedModel>(
    _name: String = "", of model: Model.Type, _typeName: String = "",
    @GeneratedModelParameterBuilder<Model.Configuration> _ bindings: () -> [GeneratedModelParameterBinding<Model.Configuration>]
) -> GeneratedModelInstance<Model> {
    .init(name: _name,
        targetModelType: _typeName.isEmpty ? String(describing: model) : _typeName,
        bindings: bindings())
}

public struct GeneratedModelStateMapping<State: GeneratedModelFields>: Sendable {
    package let fieldName: String
    package let source: StateExpr
    package let projected: Bool
}

public func Map<State: GeneratedModelFields, Value: TLAValueType>(
    _ target: KeyPath<State, Value>, from source: some TypedExpression<Value>, _fieldName: String = ""
) -> GeneratedModelStateMapping<State> {
    let identity = State.fieldIdentities[target]
    return .init(fieldName: identity?.swiftName ?? _fieldName, source: source.stateExpr, projected: false)
}

/// Reads a generated concrete state field at the refinement boundary.
public func Map<State: GeneratedModelFields, Concrete: GeneratedModelFields, Value: TLAValueType>(
    _ target: KeyPath<State, Value>, from source: KeyPath<Concrete, Value>, _fieldName: String = ""
) -> GeneratedModelStateMapping<State> {
    let targetIdentity = State.fieldIdentities[target]
    let sourceIdentity = Concrete.fieldIdentities[source]
    let value = sourceIdentity.map { StateExpr.variable($0.sourceName) }
        ?? .sourceIssue(.formalDeclaration(kind: "generated state field", name: nil,
            problem: "unregistered concrete key path"))
    return .init(fieldName: targetIdentity?.swiftName ?? _fieldName, source: value, projected: false)
}

/// Projects a structurally equivalent formal value into the abstract model's
/// distinct Swift type. The generated checker verifies the complete value.
public func Map<State: GeneratedModelFields, Target: TLAValueType, Source: TLAValueType>(
    _ target: KeyPath<State, Target>, from source: some TypedExpression<Source>,
    projecting _: Target.Type, _fieldName: String = ""
) -> GeneratedModelStateMapping<State> {
    let identity = State.fieldIdentities[target]
    return .init(fieldName: identity?.swiftName ?? _fieldName, source: source.stateExpr, projected: true)
}

/// Uses the target key path to infer the type of the checked formal projection.
public func Map<State: GeneratedModelFields, Target: TLAValueType, Source: TLAValueType>(
    _ target: KeyPath<State, Target>, projecting source: some TypedExpression<Source>, _fieldName: String = ""
) -> GeneratedModelStateMapping<State> {
    Map(target, from: source, projecting: Target.self, _fieldName: _fieldName)
}

/// Projects a generated concrete field with the same complete formal value as the abstract field.
public func Map<State: GeneratedModelFields, Concrete: GeneratedModelFields,
    Target: TLAValueType, Source: TLAValueType>(
    _ target: KeyPath<State, Target>, from source: KeyPath<Concrete, Source>,
    projecting _: Target.Type, _fieldName: String = ""
) -> GeneratedModelStateMapping<State> {
    let targetIdentity = State.fieldIdentities[target]
    let sourceIdentity = Concrete.fieldIdentities[source]
    let value = sourceIdentity.map { StateExpr.variable($0.sourceName) }
        ?? .sourceIssue(.formalDeclaration(kind: "generated state field", name: nil,
            problem: "unregistered concrete key path"))
    return .init(fieldName: targetIdentity?.swiftName ?? _fieldName, source: value, projected: true)
}

@resultBuilder
public enum GeneratedModelStateMappingBuilder<State: GeneratedModelFields> {
    public static func buildExpression(_ mapping: GeneratedModelStateMapping<State>)
        -> GeneratedModelStateMapping<State> { mapping }

    public static func buildBlock(_ mappings: GeneratedModelStateMapping<State>...)
        -> [GeneratedModelStateMapping<State>] { mappings }
}

/// The target constructor is a property of each projection. A model may refine both
/// a public state and a machine whose complete state also contains execution control.
package enum RefinementDestination: Sendable {
    /// The full Swift initializer. The target owns the split between settings and state.
    case model
    case state
    case refinementState
}

package protocol GeneratedModelRefinementSource: SpecComponent, ModelProperty {
    var destination: RefinementDestination { get }
    var name: String { get }
    var instanceName: String { get }
    var behavior: ModelBehavior { get }
    var fieldMappings: [GeneratedModelFieldBinding] { get }
}

package struct ParsedGeneratedModelRefinement: GeneratedModelRefinementSource {
    package let name: String
    package let reference: PropertyReference
    package let instanceName: String
    package let behavior: ModelBehavior
    package let fieldMappings: [GeneratedModelFieldBinding]
    package let destination: RefinementDestination

    package init(
        name: String, reference: PropertyReference, instanceName: String, behavior: ModelBehavior,
        fieldMappings: [GeneratedModelFieldBinding], destination: RefinementDestination = .refinementState
    ) {
        self.destination = destination
        self.name = name
        self.reference = reference
        self.instanceName = instanceName
        self.behavior = behavior
        self.fieldMappings = fieldMappings
    }
}

public struct GeneratedModelRefinement<Model: ConfiguredGeneratedModel>: GeneratedModelRefinementSource {
    package var destination: RefinementDestination { .refinementState }
    public let name: String
    public let reference: PropertyReference
    public let behavior: ModelBehavior
    package let instance: GeneratedModelInstance<Model>
    package let mappings: [GeneratedModelStateMapping<Model.RefinementState>]
    package var instanceName: String { instance.name }
    package var fieldMappings: [GeneratedModelFieldBinding] {
        mappings.map { .init(fieldName: $0.fieldName, source: $0.source, projected: $0.projected) }
    }

    package init(name: String, label: String?, instance: GeneratedModelInstance<Model>, behavior: ModelBehavior,
        mappings: [GeneratedModelStateMapping<Model.RefinementState>]) {
        self.name = name
        reference = .init(name: name, displayLabel: label)
        self.behavior = behavior
        self.instance = instance
        self.mappings = mappings
    }
}

public func Refinement<Model: ConfiguredGeneratedModel>(
    _ name: String, instance: GeneratedModelInstance<Model>, behavior: ModelBehavior = .specification,
    label: String? = nil,
    @GeneratedModelStateMappingBuilder<Model.RefinementState> _ mappings: () -> [GeneratedModelStateMapping<Model.RefinementState>]
) -> GeneratedModelRefinement<Model> {
    .init(name: name, label: label, instance: instance, behavior: behavior, mappings: mappings())
}

public func Refinement<Model: ConfiguredGeneratedModel>(
    _name: String = "", instance: GeneratedModelInstance<Model>, behavior: ModelBehavior = .specification,
    label: String? = nil,
    @GeneratedModelStateMappingBuilder<Model.RefinementState> _ mappings: () -> [GeneratedModelStateMapping<Model.RefinementState>]
) -> GeneratedModelRefinement<Model> {
    .init(name: _name, label: label, instance: instance, behavior: behavior, mappings: mappings())
}

/// Rebuild a refinement field in the receiving model's nominal types. The compiler
/// checks the conversion against the destination while emitting the mapping.
public func formalProjection<Source, Target>(_ value: Source) -> Target { // swiftlint:disable:this unavailable_function
    preconditionFailure("formalProjection(_:) is only meaningful in a model refinement.")
}
