import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

struct DirectCopyParserSyntax {
    typealias Copy = (target: TokenSyntax, read: TokenSyntax)
    typealias CopyObserver = (Copy) -> Void

    enum Event {
        case shared(binding: TokenSyntax, explicit: (syntax: StringLiteralExprSyntax, value: String)?)
        case alias(binding: TokenSyntax, source: TokenSyntax)
        case step(enumName: TokenSyntax, caseName: TokenSyntax, copies: [Copy])
    }

    let binding: TokenSyntax
    let events: [Event]
}
