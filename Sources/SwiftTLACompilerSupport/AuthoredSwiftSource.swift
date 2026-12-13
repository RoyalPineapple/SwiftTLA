import Dispatch
import Foundation
import SwiftParser
import SwiftSyntax
#if canImport(os)
import os
#else
import Synchronization
#endif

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
        let file = parseOnDedicatedStack(source, as: .file).cast(SourceFileSyntax.self)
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
        let parsed = parseOnDedicatedStack(source, as: Syntax(node).is(ExprSyntax.self) ? .expression : .declaration)
        try requireComplete(parsed)
        guard let reparsed = parsed.as(Node.self),
              reparsed.description.utf8.elementsEqual(source.utf8) else { throw Error.malformed }
        return reparsed
    }

    private enum Grammar: Sendable { case file, expression, declaration }

    private static func parseOnDedicatedStack(_ source: String, as grammar: Grammar) -> Syntax {
        let result = ParseResult()
        let thread = Thread {
            var parser = Parser(source, maximumNestingLevel: maximumNestingLevel)
            let syntax: Syntax = switch grammar {
            case .file: Syntax(SourceFileSyntax.parse(from: &parser))
            case .expression: Syntax(ExprSyntax.parse(from: &parser))
            case .declaration: Syntax(DeclSyntax.parse(from: &parser))
            }
            result.complete(with: syntax)
        }
        // SwiftParser's nesting bound limits recursion depth. Its Debug frames can still exceed
        // the stack of a cooperative executor worker before reaching that bound.
        thread.stackSize = 16 << 20
        thread.start()
        return result.wait()
    }

    private final class ParseResult: Sendable {
        private let ready = DispatchSemaphore(value: 0)
        #if canImport(os)
        private let syntax = OSAllocatedUnfairLock<Syntax?>(initialState: nil)
        #else
        private let syntax = Mutex<Syntax?>(nil)
        #endif

        func complete(with result: Syntax) {
            syntax.withLock { $0 = result }
            ready.signal()
        }

        func wait() -> Syntax {
            ready.wait()
            return syntax.withLock { $0! }
        }
    }
}
