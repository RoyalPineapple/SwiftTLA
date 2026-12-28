import SwiftSyntax
import SwiftTLAGateCore
import SwiftTLAOutputGraph

/// The `static var _swiftTLAOutputGraph` of a model: what its methods say and call, as `SwiftTLA.OwnedOutputGraph` reads
/// it when a model holding `@Owned` members is checked or run. The reading is `OutputGraphReader`'s, shared with the
/// gate, so the build plugin and the checker see the same graph; this only writes it out.
package enum OwnedOutputGraphSyntax {
    /// The `static let _swiftTLAOutputGraph` of `model`. `line` gives the file and line of a handler's case.
    package static func declaration(
        of model: StructDeclSyntax, header: Gate.ModelHeader, system: WiredSystemSyntax.System?,
        line: (Syntax) -> (file: String, line: Int)?
    ) -> String {
        let owned = Dictionary((system?.members ?? []).filter { !$0.isLinked }.map { ($0.handle, $0.typeName) },
                               uniquingKeysWith: { first, _ in first })
        let reading = OutputGraphReader.read(model, header: header, owned: owned, line: line)
        let members = reading.memberTypes.mapValues { "\($0)._swiftTLAOutputGraph" }
        return OutputGraphReader.declaration(model: reading.model, outputs: reading.outputs,
            actions: reading.actions, handlers: reading.handlers, members: members)
    }
}
