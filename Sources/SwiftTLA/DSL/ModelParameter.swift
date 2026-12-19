import Foundation

/// Identity of a parameter declaration, independent of its report name.
public struct ParameterReference: Hashable, Sendable {
    private let identity: UUID
    package let name: String
    package let tlaName: String?
    package let displayLabel: String?
    package let sourceSpan: CompilerSourceSpan

    package init(name: String, tlaName: String? = nil, displayLabel: String? = nil, sourceOffset: Int? = nil, sourceLength: Int = 0) {
        identity = UUID()
        self.name = name
        self.tlaName = tlaName
        self.displayLabel = displayLabel
        sourceSpan = .init(location: sourceOffset.map(CompilerSourceSpan.Location.utf8Offset) ?? .unavailable,
            utf8Length: sourceLength)
    }
}

/// A typed, immutable input to a model, not an assignable state variable.
public struct ModelParameter<Value: TLAValueType>: TypedExpression, Sendable {
    package let reference: ParameterReference

    package init(reference: ParameterReference) {
        self.reference = reference
    }

    public var expr: Expr<Value> { Expr(.parameter(reference)) }
    public var stateExpr: StateExpr { expr.stateExpr }
}

package struct ModelParameterDeclaration: Sendable {
    package let reference: ParameterReference
    package let swiftType: String
    /// The values the parameter may be given, when the author states them. Nil when the value is only given.
    package let domain: StateExpr?
    /// The model values of the finite enums the parameter's type holds. The module names each of them (its type
    /// check names every member), so each is declared whether or not the parameter states a domain.
    package let typeModelValues: [String]

    package init(reference: ParameterReference, swiftType: String, domain: StateExpr?, typeModelValues: [String] = []) {
        self.reference = reference
        self.swiftType = swiftType
        self.domain = domain
        self.typeModelValues = typeModelValues
    }
}
