/// One authored invocation and the label recorded for it by the formal execution.
public struct RenderedAction: Sendable, Equatable {
    public let sourceName: String
    public let emittedBaseName: String
    public let arguments: [TLAValue]
    public let renderedName: String

    public init(sourceName: String, emittedBaseName: String? = nil,
                arguments: [TLAValue], renderedName: String) {
        self.sourceName = sourceName
        self.emittedBaseName = emittedBaseName ?? sourceName
        self.arguments = arguments
        self.renderedName = renderedName
    }

    public var sourceInvocationName: String {
        FormalActionCall(name: sourceName, arguments: arguments).description
    }

    public var emittedInvocationName: String {
        FormalActionCall(name: emittedBaseName, arguments: arguments).description
    }
}
