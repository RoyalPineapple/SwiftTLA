import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `#check(Model.self)` checks a model in a child process at the test that names it and returns the child's report.
///
/// Swift Testing starts a child process only from `#expect(processExitsWith:)` written in code that is not generic, so
/// the call cannot live in a library function over any model. This expansion writes the two calls at the test, where
/// the model's type is known, and hands everything else to library functions in `SwiftTLATesting`: the first child runs
/// the check, and only when it dies by a signal does the second child repeat the search, naming each step before it
/// runs. The child cannot see the test's local values, so every argument is copied into the child's code as written.
///
/// Like `@TLAModelPlugin`, this expansion only writes syntax, so it shares this plugin instead of starting another.
public struct CheckMacro: ExpressionMacro {
    public static func expansion(
        of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext
    ) throws -> ExprSyntax {
        guard let first = node.arguments.first, first.label == nil,
              let metatype = first.expression.as(MemberAccessExprSyntax.self),
              metatype.declName.baseName.text == "self", let base = metatype.base else {
            throw CheckMacroError("Name the model as `Model.self`: the child process can name a type but not a value.")
        }
        let model = base.trimmedDescription
        var configuration = ""
        var limit = ""
        for argument in node.arguments.dropFirst() {
            switch argument.label?.text {
            case "configuration": configuration = "configuration: " + argument.expression.trimmedDescription
            case "maximumStates": limit = ", maximumStates: " + argument.expression.trimmedDescription
            default: throw CheckMacroError("`#check` takes the model, then `configuration:` and `maximumStates:`.")
            }
        }
        let name = StringLiteralExprSyntax(content: model).description
        let site = "named: \(name), " + location(of: node, in: context)
        let child = "named: \(name)\(limit), { try \(model).Machine.initialMachines(\(configuration)) }"
        // `.failure` matches every nonzero exit code and every signal. The child exits nonzero even when the model
        // holds, so Swift Testing never records an issue of its own and the library records one issue for the outcome.
        // The first child writes its report on standard output; `_checkReport` makes the result discardable.
        let source = """
            SwiftTLATesting._checkReport({ () async throws -> SwiftTLATesting.CheckReport in
                #if os(macOS) || os(Linux)
                return try await SwiftTLATesting._checkModel(\(site), checking: {
                    await #expect(processExitsWith: .failure, observing: [\\.standardOutputContent, \\.standardErrorContent]) {
                        SwiftTLATesting._runCheckInChild(\(child))
                    }
                }, tracing: {
                    await #expect(processExitsWith: .failure, observing: [\\.standardErrorContent]) {
                        SwiftTLATesting._runTracedCheckInChild(\(child))
                    }
                })
                #else
                return try SwiftTLATesting._recordUnsupportedModelCheck(\(site))
                #endif
            }())
            """
        return "\(raw: source)"
    }

    /// The `#check` itself, so that an issue points at the line the author wrote and not into this expansion.
    private static func location(of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext) -> String {
        guard let id = context.location(of: node, at: .afterLeadingTrivia, filePathMode: .fileID),
              let path = context.location(of: node, at: .afterLeadingTrivia, filePathMode: .filePath) else {
            return "fileID: #fileID, filePath: #filePath, line: #line, column: #column"
        }
        return "fileID: \(id.file), filePath: \(path.file), line: \(id.line), column: \(id.column)"
    }
}

struct CheckMacroError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
