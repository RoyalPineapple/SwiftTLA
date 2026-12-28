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
    private let byAction: [String: String]
    let fields: Set<String>

    init(_ actions: [RenderedAction]) {
        byAction = Dictionary(uniqueKeysWithValues: actions.compactMap { action in
            action.replyWitness.map { (action.renderedName, $0) }
        })
        fields = Set(byAction.values)
    }

    func agrees(action: String?, before: [String: Bool], after: [String: Bool]) -> Bool {
        let changed = action.flatMap { byAction[$0] }
        return fields.allSatisfy { name in
            guard let source = before[name], let target = after[name] else { return false }
            return (source != target) == (name == changed)
        }
    }
}
