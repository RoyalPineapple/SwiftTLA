import SwiftTLA
import SwiftTLACompilerSupport
import SwiftSyntax

extension ParserSession {
    func extractStringArg(_ call: FunctionCallExprSyntax, index: Int) -> String? {
        let args = Array(call.arguments)
        guard index < args.count else { return nil }
        return args[index].expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
    }
}
