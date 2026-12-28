import SwiftSyntax
import SwiftTLACheckedModel

/// Reads bind to a physical FIFO before the enclosing action is complete.
/// Once the checked effects are available, both projections consume its row.
struct BatchRead {
    let path: [String]
    let destination: MessageDestination
    let id: LocalID
    let span: SourceSpan
}

struct PublicationCount: Hashable, Sendable {
    let operation: String
    let path: [String]
    let count: Int
}

extension ExprReader {
    /// This is a projection of the current bound operation, never permission to
    /// ask for a different operation's smaller batch or a runtime-selected role.
    func publicationCount(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr? {
        guard let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Self",
              method.declName.baseName.text == "_swiftTLAWrites" else { return nil }
        guard let operation = scope.batchOperation, call.arguments.count == 2,
              let selected = call.arguments.first, selected.label == nil,
              let site = selected.expression.as(MemberAccessExprSyntax.self), site.base == nil,
              site.declName.baseName.text == operation, site.declName.argumentNames == nil,
              let target = call.arguments.last, target.label?.text == "to",
              let key = target.expression.as(KeyPathExprSyntax.self),
              key.root?.trimmedDescription == "Self", call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
            throw refuse(call, "Request this operation's publication count for a fixed destination.")
        }
        let parts = key.components.compactMap { component in
            component.component.as(KeyPathPropertyComponentSyntax.self)?.declName.baseName.text
        }
        guard let role = parts.first, parts.count == key.components.count,
              let (field, stored) = scope.field(role) else {
            throw refuse(key, "Select a physical queue by its stored property path.")
        }
        var type = stored
        var route: [Int] = []
        for name in parts.dropFirst() {
            guard case .record(let shape) = type, let slot = shape.fields.firstIndex(where: { $0.name == name }) else {
                throw refuse(key, "A publication path must identify a fixed role through stored records.")
            }
            route.append(slot)
            type = shape.fields[slot].type
        }
        guard case .array = type else { throw refuse(key, "The publication destination must be a queue.") }
        let targetID = MessageDestination.queue(field, path: route)
        let at = span(call)
        if let prior = scope.batchReads.first(where: { $0.destination == targetID }) {
            return .local(prior.id, .int, at: at)
        }
        let id = scope.block { $0.bind("publicationCount", .int, at: at) }
        scope.batchReads.append(.init(path: parts, destination: targetID, id: id, span: at))
        return .local(id, .int, at: at)
    }
}

extension Gate.Result {
    /// The build plugin writes one typed projection for the destinations read
    /// by this holder. Swift checks the operation case and the concrete field path.
    package func publicationDeclarations() -> String {
        memberRecords.compactMap { record -> String? in
            guard record.canNameMachine, let counts = publicationCounts[record.key], !counts.isEmpty else { return nil }
            let rows = counts.map { batch -> String in
                let role = batch.path.map { ".`\($0)`" }.joined()
                return "if case .`\(batch.operation)` = input, queue == \\Self\(role) { return \(batch.count) }"
            }
            return """
                extension \(record.name) {
                    static func _swiftTLAWrites(_ input: _SwiftTLASystem.OwnAction, to queue: Swift.PartialKeyPath<Self>) -> Swift.Int {
                        \(rows.joined(separator: "\n"))
                        Swift.preconditionFailure("A write projection must name the checked operation and its physical destination.")
                    }
                }

                """
        }.joined()
    }
}
