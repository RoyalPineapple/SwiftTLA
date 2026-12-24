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

/// The output cases the harness `Split/<member>Harness.swift` in `directory` drops: the arms of its `@Outputs(of:)`
/// handler that are only `break`, name the case with no payload test and have no `where` (the gate's rule: such an
/// output disappears before it enters the outbox). They never reach the wall, at the harness or at the holder, so P1
/// leaves them out of the stand-in's outputs. Read from the harness's own code, not from split-gen's header. P3
/// catches a harness that drops a case its holder takes: the holder's drain of it has no environment step.
public func outputsTheHarnessDrops(inDirectory directory: URL, member: String) throws -> Set<String> {
    let file = directory.appendingPathComponent("Split").appendingPathComponent(member + "Harness.swift")
    guard FileManager.default.fileExists(atPath: file.path) else { return [] }
    let tree = Parser.parse(source: try String(contentsOf: file, encoding: .utf8))
    let finder = DroppedArmFinder(viewMode: .sourceAccurate)
    finder.walk(tree)
    return finder.names
}

private final class DroppedArmFinder: SyntaxVisitor {
    var names: Set<String> = []

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        let isHandler = node.attributes.contains { element in
            element.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "Outputs"
        }
        guard isHandler, let body = node.body, body.statements.count == 1,
              let switched = body.statements.first?.item.as(ExpressionStmtSyntax.self)?.expression.as(SwitchExprSyntax.self)
                ?? body.statements.first?.item.as(SwitchExprSyntax.self) else { return .skipChildren }
        for element in switched.cases {
            guard let arm = element.as(SwitchCaseSyntax.self), case .case(let label) = arm.label,
                  arm.statements.count == 1, arm.statements.first?.item.is(BreakStmtSyntax.self) == true else { continue }
            for item in label.caseItems where item.whereClause == nil {
                guard let expression = item.pattern.as(ExpressionPatternSyntax.self)?.expression,
                      let access = expression.as(MemberAccessExprSyntax.self), access.base == nil else { continue }
                names.insert(access.declName.baseName.text)
            }
        }
        return .skipChildren
    }
}
