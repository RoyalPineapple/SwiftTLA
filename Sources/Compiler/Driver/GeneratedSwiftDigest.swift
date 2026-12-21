import Crypto
import Foundation
import SwiftSyntax

/// Identity of one authored type and the Swift emitted for it, with its supplied dependencies.
package enum GeneratedSwiftDigest {
    package static func hash(type: String, declaration: some DeclSyntaxProtocol, members: [DeclSyntax], dependencies: [String: String]) -> String {
        var encoding = ""
        append("swifttla.generated-swift", to: &encoding)
        append("1", to: &encoding)
        append(type, to: &encoding)
        encode(declaration, into: &encoding)
        append(String(members.count), to: &encoding)
        for member in members { encode(member, generated: true, into: &encoding) }
        append(String(dependencies.count), to: &encoding)
        for (name, digest) in dependencies.sorted(by: { $0.key < $1.key }) {
            append(name, to: &encoding)
            append(digest, to: &encoding)
        }
        return SHA256.hash(data: Data(encoding.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func append(_ value: String, to encoding: inout String) {
        encoding += "\(value.utf8.count):\(value)"
    }

    private static func encode(_ source: some SyntaxProtocol, generated: Bool = false, into encoding: inout String) {
        // Record the parse shape as well as tokens: otherwise identical spellings
        // with different operator fixity or statement boundaries could collide.
        var pending = [Syntax(source)]
        while let node = pending.popLast() {
            append(String(describing: node.kind), to: &encoding)
            if generated && isDiagnosticLocation(node) {
                append("diagnostic", to: &encoding)
            } else if let token = node.as(TokenSyntax.self) {
                append(token.presence == .present ? "present" : "missing", to: &encoding)
                append(String(describing: token.tokenKind), to: &encoding)
                append(token.text, to: &encoding)
            } else {
                let children = Array(node.children(viewMode: .all))
                append(String(children.count), to: &encoding)
                pending.append(contentsOf: children.reversed())
            }
        }
    }

    // Ignore only compiler-owned source coordinates. Keep the actual locations
    // in the executable for diagnostics, and every authored literal in the hash.
    private static func isDiagnosticLocation(_ node: Syntax) -> Bool {
        if let member = node.as(VariableDeclSyntax.self), member.bindings.count == 1,
           let binding = member.bindings.first,
           let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
           ["_actionLocations", "authoredBranchLocations", "authoredInvariantLocations"].contains(name),
           let type = binding.typeAnnotation?.type.as(DictionaryTypeSyntax.self) {
            return type.value.trimmedDescription == "SwiftTLA.AuthoredBranchLocation"
        }
        guard let argument = node.as(LabeledExprSyntax.self), argument.label?.text == "location",
              let call = node.parent?.parent?.as(FunctionCallExprSyntax.self) else { return false }
        return call.calledExpression.trimmedDescription == "SwiftTLA.SystemOutputSite"
    }
}
