import SwiftParser
import SwiftSyntax

/// Swift source accepted by model compilation, independent of how SwiftParser was built.
package enum AuthoredSwiftSource {
    package static let maximumNestingLevel = 256

    package enum Error: Swift.Error, CustomStringConvertible {
        case nestingLimit
        case malformed

        package var description: String {
            switch self {
            case .nestingLimit: "Swift source nesting limit of \(AuthoredSwiftSource.maximumNestingLevel) exceeded."
            case .malformed: "Cannot compile malformed Swift source."
            }
        }
    }

    package static func parse(_ source: String) throws -> SourceFileSyntax {
        var parser = Parser(source, maximumNestingLevel: maximumNestingLevel)
        let file = SourceFileSyntax.parse(from: &parser)
        try requireComplete(file)
        return file
    }

    package static func requireComplete(_ syntax: some SyntaxProtocol) throws {
        if syntax.hasMaximumNestingLevelOverflow { throw Error.nestingLimit }
        if syntax.hasError { throw Error.malformed }
    }

    /// The plugin host can return an overflow recovery tree with the complete original bytes in
    /// its unexpected tokens. Recover only that case, and validate the entire reparse.
    package static func complete<Node: SyntaxProtocol>(_ node: Node) throws -> Node {
        guard node.hasMaximumNestingLevelOverflow else {
            try requireComplete(node)
            return node
        }
        let source = node.description
        var parser = Parser(source, maximumNestingLevel: maximumNestingLevel)
        let parsed = Syntax(node).is(ExprSyntax.self)
            ? Syntax(ExprSyntax.parse(from: &parser)) : Syntax(DeclSyntax.parse(from: &parser))
        try requireComplete(parsed)
        guard let reparsed = parsed.as(Node.self),
              reparsed.description.utf8.elementsEqual(source.utf8) else { throw Error.malformed }
        return reparsed
    }
}
