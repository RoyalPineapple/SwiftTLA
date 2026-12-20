import SwiftSyntax
import SwiftTLAGateCore
import SwiftTLAOutputGraph

/// The `static var _swiftTLAOutputGraph` of a model: what its methods say and call, as `SwiftTLA.OwnedOutputGraph` reads
/// it when a model holding `@Owned` members is checked or run. The reading is `OutputGraphReader`'s, shared with the
/// gate, so the build plugin and the checker see the same graph; this only writes it out.
package enum OwnedOutputGraphSyntax {
    /// The `static let _swiftTLAOutputGraph` of `declaration`. `line` gives the file and line of a handler's case.
    package static func declaration(
        of declaration: StructDeclSyntax, line: (Syntax) -> (file: String, line: Int)?
    ) -> String {
        let system = WiredSystemSyntax.recognizes(declaration) ? try? WiredSystemSyntax.read(declaration) : nil
        let owned = Dictionary((system?.members ?? []).filter { !$0.isLinked }.map { ($0.handle, $0.typeName) },
                               uniquingKeysWith: { first, _ in first })
        let reading = OutputGraphReader.read(
            declaration, owned: owned, handlers: (system?.handlers ?? []).map { ($0.memberHandle, $0.declaration) },
            isAction: { StructModelSyntax.attribute(named: "Action", in: $0.attributes) != nil }, line: line)
        func text(_ names: [String]) -> String { names.map { String(reflecting: $0) }.joined(separator: ", ") }
        func source(_ reach: OwnedOutputGraph.Reach) -> String {
            let calls = reach.calls.map { ".init(member: \(String(reflecting: $0.member)), action: \(String(reflecting: $0.action)))" }
            return ".init(emits: [\(text(reach.emits))], calls: [\(calls.joined(separator: ", "))])"
        }
        let actions = reading.actions.sorted { $0.key < $1.key }.map { "\(String(reflecting: $0.key)): \(source($0.value))" }
        let handlers = reading.handlers.map { handler in
            let arms = handler.arms.map { arm in
                ".init(cases: \(arm.cases.map { "[\(text($0))]" } ?? "nil"), reach: \(source(arm.reach)), "
                    + "file: \(String(reflecting: arm.file)), line: \(arm.line))"
            }
            return ".init(member: \(String(reflecting: handler.member)), method: \(String(reflecting: handler.method)), "
                + "arms: [\(arms.joined(separator: ", "))])"
        }
        let members = reading.memberTypes.sorted { $0.key < $1.key }
            .map { "\(String(reflecting: $0.key)): { \($0.value)._swiftTLAOutputGraph }" }
        return """
        /// What the model's actions and output methods say and call: a model holding this one finds owned members whose
        /// outputs answer each other without end.
        static var _swiftTLAOutputGraph: SwiftTLA.OwnedOutputGraph {
            SwiftTLA.OwnedOutputGraph(
                model: \(String(reflecting: reading.model)),
                outputs: [\(text(reading.outputs))],
                actions: [\(actions.isEmpty ? ":" : actions.joined(separator: ", "))],
                handlers: [\(handlers.joined(separator: ", "))],
                members: [\(members.isEmpty ? ":" : members.joined(separator: ", "))]
            )
        }
        """
    }
}
