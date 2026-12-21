import SwiftSyntax

extension Gate {
    package struct FairError: Error {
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
    package static func fairMark(in attributes: AttributeListSyntax) throws(FairError) -> FairMark? {
        let marks = attributes.compactMap { $0.as(AttributeSyntax.self) }.filter { attributeName($0) == Vocabulary.fair }
        guard let mark = marks.first else { return nil }
        guard marks.count == 1 else {
            throw FairError(message: "Write @Fair once on a declaration.", source: marks[1])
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
                throw FairError(message: Self.fairArguments, source: argument)
            }
            options.append(option.declName.baseName.text)
        }
        let accepted: [[String]] = [[], ["strong"], ["each"], ["strong", "each"]]
        guard accepted.contains(options) else {
            throw FairError(message: Self.fairArguments, source: mark)
        }
        return FairMark(attribute: mark, strong: options.contains("strong"), each: options.contains("each"),
            projection: projection)
    }

    private static let fairArguments = "@Fair takes nothing, `.strong`, `.each` or `.strong, .each`, "
        + "then optionally `on: \\Self.value`."

}
