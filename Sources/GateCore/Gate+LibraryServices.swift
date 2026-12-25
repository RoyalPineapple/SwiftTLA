import SwiftParser
import SwiftSyntax

extension Gate {
    /// The runtime's own service protocols, which a model names without declaring them, by name. Each is the
    /// declaration in `Sources/SwiftTLA/Runtime/Links`, word for word, so the gate and the macro read the requirements
    /// Swift compiles against.
    package static let libraryServices: [String: ProtocolDeclSyntax] = {
        let source = """
            public protocol TurnOrder: Sendable {
                func next(of ready: [Int]) -> Int
            }
            """
        let protocols = Parser.parse(source: source).statements.compactMap { $0.item.as(ProtocolDeclSyntax.self) }
        return Dictionary(uniqueKeysWithValues: protocols.map { ($0.name.text, $0) })
    }()
}
