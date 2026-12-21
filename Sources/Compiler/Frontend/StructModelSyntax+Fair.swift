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

    /// `@Fair` on the model struct is weak or strong fairness of the whole next step, `WF_vars(Next)` or `SF_vars(Next)`.
    static func modelFairness(_ model: StructDeclSyntax) throws(SourceParseDiagnostic) -> FairnessCondition? {
        guard let mark = try fairMark(in: model.attributes) else { return nil }
        guard !mark.each, mark.projection == nil else {
            throw SourceParseDiagnostic(message: "On the model struct, @Fair takes nothing or `.strong`: "
                + "`.each` and `on:` belong to an action.", source: mark.attribute)
        }
        return mark.strong ? .strongFairnessNext : .weakFairnessNext
    }

    /// Process fairness covers both direct steps and steps awaited inside procedures.
    static func validateFairnessMarks(
        in model: StructDeclSyntax, process: ProcessMethod?, procedures: [ProcedureMethod]
    ) throws(SourceParseDiagnostic) {
        let turns = (process?.names ?? []).union(procedures.flatMap { $0.turns.map(\.swiftName) })
        if let unfair = attribute(named: "Unfair", in: model.attributes) {
            throw SourceParseDiagnostic(message: unfairPlacement, source: unfair)
        }
        for member in model.memberBlock.members {
            guard let attributes = member.decl.asProtocol(WithAttributesSyntax.self)?.attributes else { continue }
            let function = member.decl.as(FunctionDeclSyntax.self)
            func marked(_ name: String) -> Bool {
                guard let function else { return false }
                return Self.attribute(named: name, in: function.attributes) != nil
            }
            let awaited = function.map { turns.contains($0.name.sourceIdentifierName) } ?? false
            let isStep = awaited && !marked("Action") && !marked("Process") && function?.signature.effectSpecifiers?.asyncSpecifier == nil
            if let fair = attribute(named: "Fair", in: attributes) {
                if isStep {
                    throw SourceParseDiagnostic(message: "Only @Unfair is accepted on a step. Use @Fair(.strong) on the process "
                        + "for strong fairness.", source: fair)
                }
                guard marked("Action") || marked("Process") else {
                    throw SourceParseDiagnostic(message: "Put @Fair on an @Action method, the @Process function or the "
                        + "@TLAModel struct.", source: fair)
                }
            }
            if let unfair = attribute(named: "Unfair", in: attributes) {
                guard isStep else { throw SourceParseDiagnostic(message: unfairPlacement, source: unfair) }
            }
        }
    }

    private static let unfairPlacement = "Put @Unfair on a @Step method awaited by the process or one of its procedures."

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
