import SwiftTLA

@attached(member, names: named(Fields), named(_parameters))
@attached(extension, conformances: _FixtureConfigurationInputs)
package macro _FixtureConfiguration() =
    #externalMacro(module: "CompilerFixturePlugin", type: "FixtureConfigurationMacro")

/// Immutable handles for one model declaration, shared by its builder and typed validations.
package struct _ConfigurationParameters<Fields: Sendable>: Sendable {
    package let fields: Fields
    private let declarations: [ModelParameterDeclaration]

    package init(_ declare: (SpecificationScope) -> Fields) {
        let scope = SpecificationScope()
        fields = declare(scope)
        declarations = scope.parameters
    }

    package func register(in scope: SpecificationScope) -> Fields {
        scope.parameters.append(contentsOf: declarations)
        return fields
    }
}

package protocol _FixtureConfigurationInputs: GeneratedModelConfiguration {
    associatedtype Fields: Sendable
    static var _parameters: _ConfigurationParameters<Fields> { get }
}
