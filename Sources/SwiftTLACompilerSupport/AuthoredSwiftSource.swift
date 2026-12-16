import Dispatch
import Foundation
import SwiftParser
import SwiftSyntax
#if canImport(Darwin)
import Darwin
#endif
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

    package static func parseType(_ source: String) throws -> TypeSyntax {
        // SwiftParser tries both inline-array and collection syntax at each nested bracket.
        // Extend the primitive fast path only for exact, balanced array spellings.
        var leaf = source[...]
        var depth = 0
        while leaf.first == "[", leaf.last == "]" {
            depth += 1
            guard depth <= maximumNestingLevel else { throw Error.nestingLimit }
            leaf = leaf.dropFirst().dropLast()
        }
        switch leaf {
        case "Bool", "Int", "String":
            var type = TypeSyntax(IdentifierTypeSyntax(name: .identifier(String(leaf))))
            for _ in 0..<depth { type = TypeSyntax(ArrayTypeSyntax(element: type)) }
            return type
        default: break
        }
        let type = parseOnDedicatedStack(source, as: .type).cast(TypeSyntax.self)
        try requireComplete(type)
        guard type.description.utf8.elementsEqual(source.utf8) else { throw Error.malformed }
        return type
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

    private enum Grammar: Sendable, Equatable { case file, expression, declaration, type }

    private static func parseOnDedicatedStack(_ source: String, as grammar: Grammar) -> Syntax {
        let required = grammar == .type && source.utf8.count <= 64 ? 4 << 20 : 12 << 20
        return onDedicatedStack(required: required) { parseSyntax(source, grammar) }
    }

    /// The Debug source reader and renderer also walk recursive syntax after the
    /// parser returns. Keep that work off a small cooperative executor stack.
    package static func withCompilerStack<Value: Sendable>(
        _ body: @escaping @Sendable () throws -> Value
    ) throws -> Value {
        try onDedicatedStack(required: 4 << 20) { Result { try body() } }.get()
    }

    private static func onDedicatedStack<Value: Sendable>(
        required: Int, _ body: @escaping @Sendable () -> Value
    ) -> Value {
        #if canImport(Darwin)
        let caller = pthread_self()
        let bottom = UInt(bitPattern: pthread_get_stackaddr_np(caller)) - UInt(pthread_get_stacksize_np(caller))
        var local = UInt8(0)
        if withUnsafePointer(to: &local, { UInt(bitPattern: $0) >= bottom + UInt(required) }) {
            return body()
        }
        #endif

        let result = StackResult<Value>()
        let thread = Thread { result.complete(with: body()) }
        // SwiftParser's nesting bound limits recursion depth. Its Debug frames can still exceed
        // the stack of a cooperative executor worker before reaching that bound.
        thread.stackSize = 16 << 20
        #if canImport(Darwin)
        // The caller waits synchronously for this parse, including on user-initiated tasks.
        thread.qualityOfService = Thread.current.qualityOfService
        #endif
        thread.start()
        return result.wait()
    }

    private static func parseSyntax(_ source: String, _ grammar: Grammar) -> Syntax {
        var parser = Parser(source, maximumNestingLevel: maximumNestingLevel)
        return switch grammar {
        case .file: Syntax(SourceFileSyntax.parse(from: &parser))
        case .expression: Syntax(ExprSyntax.parse(from: &parser))
        case .declaration: Syntax(DeclSyntax.parse(from: &parser))
        case .type: Syntax(TypeSyntax.parse(from: &parser))
        }
    }

    private final class StackResult<Value: Sendable>: Sendable {
        private let ready = DispatchSemaphore(value: 0)
        #if canImport(os)
        private let storage = OSAllocatedUnfairLock<Value?>(initialState: nil)
        #else
        private let storage = Mutex<Value?>(nil)
        #endif

        func complete(with result: Value) {
            storage.withLock { $0 = result }
            ready.signal()
        }

        func wait() -> Value {
            ready.wait()
            return storage.withLock { $0! }
        }
    }
}
