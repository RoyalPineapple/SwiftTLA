import SwiftTLA

/// One authored invocation and the label recorded for it by the formal execution.
package struct RenderedAction: Sendable, Equatable {
    package let sourceName: String
    package let emittedBaseName: String
    package let arguments: [TLAValue]
    package let renderedName: String

    package init(sourceName: String, emittedBaseName: String? = nil,
                 arguments: [TLAValue], renderedName: String) {
        self.sourceName = sourceName
        self.emittedBaseName = emittedBaseName ?? sourceName
        self.arguments = arguments
        self.renderedName = renderedName
    }

    package var sourceInvocationName: String {
        FormalActionCall(name: sourceName, arguments: arguments).description
    }

    package var emittedInvocationName: String {
        FormalActionCall(name: emittedBaseName, arguments: arguments).description
    }
}
