import SwiftSyntax

extension Gate {
    package struct HeaderError: Error {
        package let message: String
        package let source: Syntax

        init(message: String, source: some SyntaxProtocol) {
            self.message = message
            self.source = Syntax(source)
        }
    }

    /// `@Fair` as written: nothing, `.strong`, `.each` or `.strong, .each`, then optionally `on: \Self.value`.
    package struct FairMark {
        package let attribute: AttributeSyntax
        package let strong: Bool
        package let each: Bool
        package let projection: ExprSyntax?
    }

    /// The one `@Fair` among these attributes. The overloads of the macro already rule out a repeated or reordered
    /// argument; the reader still checks the spelling, because it reads source that Swift may not have type-checked yet.
    package static func fairMark(in attributes: AttributeListSyntax) throws(HeaderError) -> FairMark? {
        let marks = attributes.compactMap { $0.as(AttributeSyntax.self) }.filter { attributeName($0) == Vocabulary.fair }
        guard let mark = marks.first else { return nil }
        guard marks.count == 1 else {
            throw HeaderError(message: "Write @Fair once on a declaration.", source: marks[1])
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
                throw HeaderError(message: Self.fairArguments, source: argument)
            }
            options.append(option.declName.baseName.text)
        }
        let accepted: [[String]] = [[], ["strong"], ["each"], ["strong", "each"]]
        guard accepted.contains(options) else {
            throw HeaderError(message: Self.fairArguments, source: mark)
        }
        return FairMark(attribute: mark, strong: options.contains("strong"), each: options.contains("each"),
            projection: projection)
    }

    private static let fairArguments = "@Fair takes nothing, `.strong`, `.each` or `.strong, .each`, "
        + "then optionally `on: \\Self.value`."

    /// Both readers see the same header. A macro may already have stripped plain `throws`.
    package static func processHeader(_ method: FunctionDeclSyntax) throws(HeaderError) -> (body: CodeBlockSyntax, strong: Bool) {
        let effects = method.signature.effectSpecifiers
        guard let body = method.body, effects?.asyncSpecifier != nil,
              effects?.throwsClause.map({ $0.type == nil && $0.throwsSpecifier.tokenKind == .keyword(.throws) }) ?? true,
              method.signature.returnClause == nil, method.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }),
              method.genericParameterClause == nil, method.genericWhereClause == nil else {
            throw HeaderError(message: "Declare one @Process on a static async method with no result.", source: method.signature)
        }
        let marker = method.attributes.attribute(Vocabulary.process)
        let arguments = marker?.arguments?.as(LabeledExprListSyntax.self)
        if let argument = arguments?.first(where: { $0.label?.text == "fairness" }) {
            let strong = argument.expression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "strong"
            let spelling = strong ? "@Fair(.strong) @Process" : "@Process"
            throw HeaderError(message: "Use `\(spelling)` without a fairness argument.", source: argument)
        }
        // The process is named by its function, as an action is named by its method.
        if let argument = arguments?.first {
            throw HeaderError(message: "@Process takes no arguments. The process is named by its function; "
                + "write `@TLAName(\"Name\") @Process` to give it another TLA+ name.", source: argument)
        }
        let mark = try fairMark(in: method.attributes)
        if let mark {
            guard !mark.each, mark.projection == nil else {
                throw HeaderError(message: "A process is fair to each member. Use `@Fair(.strong)` for strong fairness. "
                    + "`.each` and `on:` belong to actions.", source: mark.attribute)
            }
            guard mark.strong else {
                throw HeaderError(message: "A process is fair already. Remove `@Fair` or use `@Fair(.strong)`.", source: mark.attribute)
            }
        }
        return (body, mark != nil)
    }
}
