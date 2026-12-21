import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension StructModelSyntax {
    static func fairMark(in attributes: AttributeListSyntax) throws(SourceParseDiagnostic) -> Gate.FairMark? {
        do { return try Gate.fairMark(in: attributes) } catch {
            throw SourceParseDiagnostic(message: error.message, source: error.source)
        }
    }

    /// `fairness:` and `on:` as arguments of `@Action` are the old spelling.
    static func oldActionFairness(in attribute: AttributeSyntax) -> SourceParseDiagnostic {
        let arguments = Array(attribute.arguments?.as(LabeledExprListSyntax.self) ?? [])
        let written = arguments.first(where: { $0.label?.text == "fairness" })?.expression
            .as(MemberAccessExprSyntax.self)?.declName.baseName.text ?? ""
        var options: [String] = []
        if written.hasPrefix("strong") { options.append(".strong") }
        if written.hasSuffix("ForEach") { options.append(".each") }
        if let projection = arguments.first(where: { $0.label?.text == "on" }) {
            options.append("on: " + projection.expression.trimmedDescription)
        }
        let mark = "@Fair" + (options.isEmpty ? "" : "(" + options.joined(separator: ", ") + ")")
        return SourceParseDiagnostic(message: "Write fairness as a mark on the action, not as an argument: `\(mark) @Action`.",
            source: attribute)
    }
}
