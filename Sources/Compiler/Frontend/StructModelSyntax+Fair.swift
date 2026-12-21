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
            let isStep = awaited && !marked("Action") && !marked("Process") && !(function.map(isProcedure) ?? false)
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
