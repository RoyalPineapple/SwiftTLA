import SwiftTLA

/// One authored invocation and the label recorded for it by the formal execution.
package struct RenderedAction: Sendable, Equatable {
    package let sourceName: String
    package let emittedBaseName: String
    package let arguments: [TLAValue]
    package let renderedName: String
    package let replyWitness: String?

    package init(sourceName: String, emittedBaseName: String? = nil,
                 arguments: [TLAValue], renderedName: String, replyWitness: String? = nil) {
        self.sourceName = sourceName
        self.emittedBaseName = emittedBaseName ?? sourceName
        self.arguments = arguments
        self.renderedName = renderedName
        self.replyWitness = replyWitness
    }

    package var sourceInvocationName: String {
        FormalActionCall(name: sourceName, arguments: arguments).description
    }

    package var emittedInvocationName: String {
        FormalActionCall(name: emittedBaseName, arguments: arguments).description
    }
}

/// TLC needs an observable change for a silent response. Validate the
/// exported bit on the physical occurrence before projecting to Swift.
struct ReplyWitnesses: Sendable {
    struct Cell: Hashable, Sendable {
        let field: String
        let copies: [String]
    }

    typealias Bits = [Cell: Bool]
    private let byAction: [String: Cell]
    private let cells: Set<Cell>
    let fields: Set<String>

    init(_ actions: [RenderedAction]) {
        var mapped: [String: Cell] = [:]
        for action in actions {
            guard let name = action.replyWitness else { continue }
            mapped[action.renderedName] = Cell(field: name, copies: action.arguments.map(\.description))
        }
        byAction = mapped
        cells = Set(mapped.values)
        fields = Set(mapped.values.map(\.field))
    }

    // Only the recorded instance may change. The witness function ranges
    // over the fixed copy pool, including IDs currently absent from the model.
    func complete(_ bits: Bits) -> Bool { cells == Set(bits.keys) }

    func agrees(action: String?, before: Bits, after: Bits) -> Bool {
        let changed = action.flatMap { byAction[$0] }
        return cells.allSatisfy { cell in
            guard let source = before[cell], let target = after[cell] else { return false }
            return (source != target) == (cell == changed)
        }
    }
}
