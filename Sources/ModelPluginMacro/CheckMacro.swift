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
/// A claim named by `claims:` is copied as its name: the macro sees `\.noDoubleSale` as syntax and writes
/// `"noDoubleSale"`.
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
        var configuration: String?
        var copies: String?
        var claims: [String] = []
        var failing: [String] = []
        var fairness = "nil"
        // `defaultCheckStateLimit`, the default of the macro declarations: the report names the limit the check ran with.
        // The plugin does not link SwiftTLA, so CheckMacroExpansionTests keeps this literal equal to it.
        var limit = "1_000_000"
        var label: String?
        for argument in node.arguments.dropFirst() {
            // The arguments after `claims:` without a label are more claims.
            label = argument.label?.text ?? label
            switch label {
            case "configuration": configuration = "configuration: " + argument.expression.trimmedDescription
            case "claims": claims.append(try claimName(argument.expression, model: model))
            case "failing": failing.append(try claimName(argument.expression, model: model))
            case "fairness":
                fairness = StringLiteralExprSyntax(content: try propertyName(argument.expression, of: "fairness")).description
            case "maximumStates": limit = argument.expression.trimmedDescription
            case "copies": copies = "copies: " + (try copyBounds(argument.expression))
            default:
                throw CheckMacroError("`#check` takes the model, then `configuration:`, `claims:`, `failing:`, `fairness:`, "
                    + "`maximumStates:` and `copies:`.")
            }
        }
        func literals(_ names: [String]) -> String {
            "[" + names.map { StringLiteralExprSyntax(content: $0).description }.joined(separator: ", ") + "]"
        }
        let setup = [configuration, copies].compactMap { $0 }.joined(separator: ", ")
        let name = StringLiteralExprSyntax(content: model).description
        let unsupportedSite = "named: \(name), " + location(of: node, in: context)
        let site = "named: \(name), failing: \(literals(failing)), maximumStates: \(limit), location: .init(\(location(of: node, in: context)))"
        let child = "named: \(name), claims: \(literals(claims)), failing: \(literals(failing)), "
            + "fairness: \(fairness), maximumStates: \(limit), "
            + "{ try \(model).Machine.initialMachines(\(setup)) }"
        // `.failure` matches every nonzero exit code and every signal. The child exits nonzero even when the model
        // holds, so Swift Testing never records an issue of its own and the library records one issue for the outcome.
        // The first child writes its report on standard output; `_checkReport` makes the result discardable.
        let records = "gateRecorded: \(model)._swiftTLAGateRecorded, sentByHolder: \(model)._swiftTLASentByHolder"
        let source = """
            SwiftTLATesting._checkReport({ () async throws(SwiftTLATesting.CheckReportUnavailable) -> SwiftTLATesting.CheckReport in
                #if os(macOS) || os(Linux)
                return try await SwiftTLATesting._checkModel(\(site), \(records), checking: {
                    await #expect(processExitsWith: .failure, observing: [\\.standardOutputContent, \\.standardErrorContent]) {
                        SwiftTLATesting._runCheckInChild(\(child))
                    }
                }, recovering: {
                    await #expect(processExitsWith: .failure, observing: [\\.standardOutputContent, \\.standardErrorContent]) {
                        SwiftTLATesting._runCheckInChild(recovering: true, \(child))
                    }
                }, tracing: {
                    await #expect(processExitsWith: .failure, observing: [\\.standardErrorContent]) {
                        SwiftTLATesting._runTracedCheckInChild(\(child))
                    }
                })
                #else
                return try SwiftTLATesting._recordUnsupportedModelCheck(\(unsupportedSite))
                #endif
            }())
            """
        return "\(raw: source)"
    }

    /// The Swift name of the claim `expression` names: `\.noDoubleSale` is `noDoubleSale`, `\.phone.paired` is
    /// `phone.paired` (a claim of the member `phone`), and `TicketOffice.respondsToEveryone` is `respondsToEveryone`
    /// (a `@Temporal func`, which a key path cannot name). Swift has already checked that the model has the member; the
    /// child process reports a member that is not a claim.
    private static func claimName(_ expression: ExprSyntax, model: String) throws -> String {
        if let keyPath = expression.as(KeyPathExprSyntax.self) {
            let names = keyPath.components.compactMap { $0.component.as(KeyPathPropertyComponentSyntax.self)?.declName }
            guard !names.isEmpty, names.count == keyPath.components.count,
                  names.allSatisfy({ $0.argumentNames == nil }) else {
                throw CheckMacroError("Name a claim by a key path to its property, as in `\\.noDoubleSale`.")
            }
            return names.map(\.baseName.text).joined(separator: ".")
        }
        if let method = expression.as(MemberAccessExprSyntax.self), method.base != nil {
            return method.declName.baseName.text
        }
        throw CheckMacroError("Name a claim as `\\.property`, or a `@Temporal func` as `\(model).method`.")
    }

    /// `[\.devices: 3]` as `["devices": 3]`: the child process names the property by its path from the model, without
    /// the `$` of a linked member's door, so `[\.$kitchen.cooks: 2]` is `["kitchen.cooks": 2]`. Swift has already
    /// checked the key path, so a wrong one is a compile error; the child reports a property that holds no copies.
    private static func copyBounds(_ expression: ExprSyntax) throws -> String {
        guard let dictionary = expression.as(DictionaryExprSyntax.self),
              let elements = dictionary.content.as(DictionaryElementListSyntax.self) else {
            throw CheckMacroError("Bound each copies property by a key path, as in `copies: [\\.devices: 3]`.")
        }
        let bounds = try elements.map { element in
            let path = try propertyPath(element.key).map { $0.hasPrefix("$") ? String($0.dropFirst()) : $0 }
            return StringLiteralExprSyntax(content: path.joined(separator: ".")).description + ": " + element.value.trimmedDescription
        }
        return "[" + bounds.joined(separator: ", ") + "]"
    }

    /// The property names of a key path through members, `\.kitchen.cooks` as `["kitchen", "cooks"]`.
    private static func propertyPath(_ expression: ExprSyntax) throws -> [String] {
        let names = expression.as(KeyPathExprSyntax.self)?.components.map {
            $0.component.as(KeyPathPropertyComponentSyntax.self)?.declName
        } ?? []
        guard !names.isEmpty, names.allSatisfy({ $0 != nil && $0?.argumentNames == nil }) else {
            throw CheckMacroError("Name the copies by a key path through the members, as in `\\.devices` or `\\.kitchen.cooks`.")
        }
        return names.compactMap { $0?.baseName.text }
    }

    /// The Swift name of the `@Fairness` property `expression` names: `\.byParity` is `byParity`.
    private static func propertyName(_ expression: ExprSyntax, of argument: String) throws -> String {
        guard let keyPath = expression.as(KeyPathExprSyntax.self), keyPath.components.count == 1,
              let name = keyPath.components.first?.component.as(KeyPathPropertyComponentSyntax.self)?.declName,
              name.argumentNames == nil else {
            throw CheckMacroError("Name the `\(argument):` property of the model by a key path, as in `\\.byParity`.")
        }
        return name.baseName.text
    }

    /// The `#check` itself, so that an issue points at the line the author wrote and not into this expansion.
    static func location(of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext) -> String {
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

/// `#check(Model.self)` for an assumption-only model: the child process runs the author's `@Assumption` getters and
/// writes their report. When it dies by a signal, a second child runs them again and names each before it runs, so the
/// crash report says which assumption trapped.
public struct AssumptionCheckMacro: ExpressionMacro {
    public static func expansion(
        of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext
    ) throws -> ExprSyntax {
        guard let first = node.arguments.first, first.label == nil,
              let metatype = first.expression.as(MemberAccessExprSyntax.self),
              metatype.declName.baseName.text == "self", let base = metatype.base else {
            throw CheckMacroError("Name the model as `Model.self`: the child process can name a type but not a value.")
        }
        let model = base.trimmedDescription
        let configuration = node.arguments.dropFirst().first.map { "configuration: " + $0.expression.trimmedDescription } ?? ""
        let name = StringLiteralExprSyntax(content: model).description
        let place = CheckMacro.location(of: node, in: context)
        let child = "SwiftTLATesting._runAssumptionsInChild(named: \(name), assumptions: \(model)._assumptionNames) "
            + "{ try \(model).evaluateAssumptions(\(configuration)) }"
        let source = """
            SwiftTLATesting._checkReport({ () async throws(SwiftTLATesting.CheckReportUnavailable) -> SwiftTLATesting.CheckReport in
                #if os(macOS) || os(Linux)
                return try await SwiftTLATesting._checkModel(named: \(name), failing: [], maximumStates: 0, location: .init(\(place)),
                    gateRecorded: \(model)._swiftTLAGateRecorded, sentByHolder: nil, checking: {
                    await #expect(processExitsWith: .failure, observing: [\\.standardOutputContent, \\.standardErrorContent]) {
                        \(child)
                    }
                }, recovering: { nil }, tracing: {
                    await #expect(processExitsWith: .failure, observing: [\\.standardErrorContent]) {
                        \(child)
                    }
                })
                #else
                return try SwiftTLATesting._recordUnsupportedModelCheck(named: \(name), \(place))
                #endif
            }())
            """
        return "\(raw: source)"
    }
}
