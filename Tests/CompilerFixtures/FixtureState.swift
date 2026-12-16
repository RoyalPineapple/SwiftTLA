import SwiftTLA

package protocol _FixtureModelState: _AuthoredModelState {
    associatedtype Fields: Sendable
    associatedtype InitialDomains: Sendable
    static func _fields(in scope: SpecificationScope, initially: InitialDomains) -> Fields
}

extension _FixtureModelState {
    package static func initial<Value: TLAValueType>(_ field: KeyPath<Self, Value>) -> Expr<Value> {
        guard let identity = fieldIdentities[field] else {
            return Expr(.sourceIssue(.recordField(type: String(reflecting: Self.self))))
        }
        return Expr(.variable(identity.swiftName))
    }
}

@attached(member, names: arbitrary)
@attached(extension, conformances: _FixtureModelState)
package macro _FixtureState(shadowedInt: Bool = false) =
    #externalMacro(module: "CompilerFixturePlugin", type: "FixtureStateMacro")
