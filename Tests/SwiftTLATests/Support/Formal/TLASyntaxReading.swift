import SwiftTLA
import TLAPlusSyntax

extension DeclSyntax {
    /// A unit written with `LOCAL`.
    package var isLocal: Bool {
        firstToken(viewMode: .sourceAccurate)?.tokenKind == .keyword(.LOCAL)
    }
}

extension OperatorDeclSyntax {
    /// The name an identifier-shaped definition declares, such as `Next` in `Next == ...` or `F(x) == ...`.
    package var definedName: String? {
        guard case .identifier(let signature) = signature else { return nil }
        return signature.name.text
    }
}

extension GeneralIdentifierExprSyntax {
    /// The unqualified name this expression refers to, or nil for an instance-qualified name.
    package var referenceName: String? {
        prefixElements.isEmpty ? name?.text : nil
    }
}

extension ExprSyntax {
    /// The unqualified name this expression refers to.
    package var referenceName: String? {
        self.as(GeneralIdentifierExprSyntax.self)?.referenceName
    }
}
