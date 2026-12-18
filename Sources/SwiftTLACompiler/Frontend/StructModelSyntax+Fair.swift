import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension StructModelSyntax {
    /// `@Fair` as written: nothing, `.strong`, `.each` or `.strong, .each`, then optionally `on: \Self.value`.
    struct FairMark {
        let attribute: AttributeSyntax
        let strong: Bool
        let each: Bool
        let projection: ExprSyntax?
    }

    /// The one `@Fair` among these attributes. The overloads of the macro already rule out a repeated or reordered
    /// argument; the reader still checks the spelling, because it reads source that Swift may not have type-checked yet.
    static func fairMark(in attributes: AttributeListSyntax) throws(SourceParseDiagnostic) -> FairMark? {
        let marks = attributes.compactMap { $0.as(AttributeSyntax.self) }.filter { SourceDeclarationTypes.attributeName($0) == "Fair" }
        guard let mark = marks.first else { return nil }
        guard marks.count == 1 else {
            throw SourceParseDiagnostic(message: "Write @Fair once on a declaration.", source: marks[1])
        }
        var options: [String] = []
        var projection: ExprSyntax?
        for argument in mark.arguments?.as(LabeledExprListSyntax.self) ?? [] {
            if argument.label?.text == "on", projection == nil {
                projection = argument.expression
                continue
            }
            guard projection == nil, argument.label == nil, let option = argument.expression.as(MemberAccessExprSyntax.self),
                  option.base == nil, option.declName.argumentNames == nil else {
                throw SourceParseDiagnostic(message: Self.fairArguments, source: argument)
            }
            options.append(option.declName.baseName.text)
        }
        let accepted: [[String]] = [[], ["strong"], ["each"], ["strong", "each"]]
        guard accepted.contains(options) else {
            throw SourceParseDiagnostic(message: Self.fairArguments, source: mark)
        }
        return FairMark(attribute: mark, strong: options.contains("strong"), each: options.contains("each"),
            projection: projection)
    }

    private static let fairArguments = "@Fair takes nothing, `.strong`, `.each` or `.strong, .each`, "
        + "then optionally `on: \\Self.value`."

    /// `@Fair` on the model struct is weak or strong fairness of the whole next step, `WF_vars(Next)` or `SF_vars(Next)`.
    static func modelFairness(_ model: StructDeclSyntax) throws(SourceParseDiagnostic) -> FairnessCondition? {
        guard let mark = try fairMark(in: model.attributes) else { return nil }
        guard !mark.each, mark.projection == nil else {
            throw SourceParseDiagnostic(message: "On the model struct, @Fair takes nothing or `.strong`: "
                + "`.each` and `on:` belong to an action.", source: mark.attribute)
        }
        return mark.strong ? .strongFairnessNext : .weakFairnessNext
    }

    /// `@Fair` marks an `@Action` method, the `@Process` function or the model struct, and `@Unfair` marks a step of a fair
    /// process family. Anywhere else nothing would read the mark, so it is rejected instead of ignored.
    static func validateFairnessMarks(in model: StructDeclSyntax, process: ProcessMethod?) throws(SourceParseDiagnostic) {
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
            let awaited = function.map { process?.names.contains($0.name.sourceIdentifierName) == true } ?? false
            let isStep = awaited && !marked("Action") && !marked("Process") && !(function.map(isProcedure) ?? false)
            if let fair = attribute(named: "Fair", in: attributes) {
                // A fair step inside a fair process (PlusCal `l:+`) is not supported yet.
                if isStep {
                    throw SourceParseDiagnostic(message: "Only @Unfair is accepted on a step. To make the steps of each member "
                        + "fair, put @Fair on the @Process function.", source: fair)
                }
                guard marked("Action") || marked("Process") else {
                    throw SourceParseDiagnostic(message: "Put @Fair on an @Action method, the @Process function or the "
                        + "@TLAModel struct.", source: fair)
                }
            }
            if let unfair = attribute(named: "Unfair", in: attributes) {
                guard isStep else { throw SourceParseDiagnostic(message: unfairPlacement, source: unfair) }
                guard process?.fairness != nil else {
                    throw SourceParseDiagnostic(message: "@Unfair leaves a step out of its process's fairness, and this process "
                        + "is not fair. Put @Fair on the @Process function of the family, or remove the mark.", source: unfair)
                }
            }
        }
    }

    private static let unfairPlacement = "Put @Unfair on a step of a @Fair process family: a @Step method its @Process "
        + "function awaits, where a member may stop forever."

    /// `fairness:` (and `on:`) as an argument of `@Action` or `@Process` is the old spelling. The message shows the mark
    /// that says the same, beside the attribute without those arguments.
    static func oldFairnessArgument(in attribute: AttributeSyntax, kind: String, what: String) -> SourceParseDiagnostic {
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
        let kept = arguments.filter { !["fairness", "on"].contains($0.label?.text) }
            .map { $0.with(\.trailingComma, nil).trimmedDescription }
        let marker = "@\(kind)" + (kept.isEmpty ? "" : "(" + kept.joined(separator: ", ") + ")")
        return SourceParseDiagnostic(message: "Write fairness as a mark on \(what), not as an argument: `\(mark) \(marker)`.",
            source: attribute)
    }
}
