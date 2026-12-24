import Foundation
import SwiftParser
import SwiftSyntax

/// The names of the claims, in every Swift file of `directory` and below, that read `isIdle` or
/// `pendingDeliveries`. Such a claim reads every guard, wire and member under the model (catalog S2), so it is never
/// decided by pieces. A name is the claim property's own name; a report names a member's claim `role.name`, and the
/// kit compares the last part, which may match more claims than read the wall (they go to the full check: safe).
public func claimsReadingIdleOrPending(inDirectory directory: URL) throws -> Set<String> {
    var names: Set<String> = []
    guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else { return names }
    for case let file as URL in files where file.pathExtension == "swift" {
        let tree = Parser.parse(source: try String(contentsOf: file, encoding: .utf8))
        let finder = ClaimFinder(viewMode: .sourceAccurate)
        finder.walk(tree)
        names.formUnion(finder.names)
    }
    return names
}

private let claimAttributes: Set<String> = [
    "Invariant", "Reachable", "Eventually", "AlwaysEventually", "EventuallyAlways", "LeadsTo", "Temporal",
    "Constraint", "ActionConstraint"
]

private final class ClaimFinder: SyntaxVisitor {
    var names: Set<String> = []

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        let isClaim = node.attributes.contains { element in
            element.as(AttributeSyntax.self).map { claimAttributes.contains($0.attributeName.trimmedDescription) } ?? false
        }
        guard isClaim, let binding = node.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { return .skipChildren }
        let reads = node.tokens(viewMode: .sourceAccurate).contains { token in
            token.text == "isIdle" || token.text == "pendingDeliveries"
        }
        if reads { names.insert(name) }
        return .skipChildren
    }
}
