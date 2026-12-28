import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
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

    package struct ProcessHeader: Sendable {
        package let function: FunctionDeclSyntax
        let strong: Bool
        /// The steps and procedures this process awaits, directly or through its procedures. Each belongs to one process.
        package var awaited: Set<String> = []
    }

    /// The methods of this model that `function` awaits, directly or through the procedures it awaits, each with the
    /// first `await` of it in reading order.
    static func awaitedCalls(_ function: FunctionDeclSyntax, in model: StructDeclSyntax) -> [String: Syntax] {
        var calls: [String: Syntax] = [:]
        var pending = [function]
        while let next = pending.popLast() {
            for (name, node) in AwaitedNames.in(next) where calls[name] == nil {
                calls[name] = node
                if let procedure = procedures(in: model)[name] { pending.append(procedure) }
            }
        }
        return calls
    }

    /// The `async` methods of the model that are not processes: its procedures, by name.
    package static func procedures(in model: StructDeclSyntax) -> [String: FunctionDeclSyntax] {
        Dictionary(model.memberBlock.members.compactMap { member -> (String, FunctionDeclSyntax)? in
            guard let method = member.decl.as(FunctionDeclSyntax.self), method.signature.effectSpecifiers?.asyncSpecifier != nil,
                  !method.attributes.has(Vocabulary.process) else { return nil }
            return (method.name.text, method)
        }, uniquingKeysWith: { first, _ in first })
    }

    private final class AwaitedNames: SyntaxVisitor {
        var calls: [(String, Syntax)] = []
        static func `in`(_ function: FunctionDeclSyntax) -> [(String, Syntax)] {
            let visitor = AwaitedNames(viewMode: .sourceAccurate)
            if let body = function.body { visitor.walk(body) }
            return visitor.calls
        }
        override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
            if let call = AwaitedCall(ExprSyntax(node)), call.receiver == nil { calls.append((call.name, Syntax(node))) }
            return .visitChildren
        }
    }

    static func modelFairness(_ model: StructDeclSyntax) throws(HeaderError) -> Model.Fairness {
        if let unfair = model.attributes.attribute(Vocabulary.unfair) {
            throw HeaderError(message: unfairPlacement, source: unfair)
        }
        guard let mark = try fairMark(in: model.attributes) else { return .none }
        guard !mark.each, mark.projection == nil else {
            throw HeaderError(message: "On the model struct, @Fair takes nothing or `.strong`: "
                + "`.each` and `on:` belong to an action.", source: mark.attribute)
        }
        return mark.strong ? .strong : .weak
    }

    private static let unfairPlacement = "Put @Unfair on a @Step method awaited by the process or one of its procedures."

    /// Process marks are checked even when an unknown sibling keeps the body unresolved.
    /// The authoring pass requires a process or procedure to await every `@Step`.
    static func processHeaders(in model: StructDeclSyntax, inputs: inout Inputs) throws(HeaderError) -> [ProcessHeader] {
        var headers: [ProcessHeader] = []
        for member in model.memberBlock.members {
            guard let attributes = member.decl.asProtocol(WithAttributesSyntax.self)?.attributes else { continue }
            let step = attributes.has(Vocabulary.step)
            if let unfair = attributes.attribute(Vocabulary.unfair), !step {
                throw HeaderError(message: unfairPlacement, source: unfair)
            }
            if let fair = attributes.attribute(Vocabulary.fair) {
                if step {
                    throw HeaderError(message: "Only @Unfair is accepted on a step. Use @Fair(.strong) on the process "
                        + "for strong fairness.", source: fair)
                }
                guard attributes.has(Vocabulary.action) || attributes.has(Vocabulary.process)
                        || attributes.has(Vocabulary.service) else {
                    throw HeaderError(message: "Put @Fair on an @Action method, the @Process function, a @Service property "
                        + "or the @TLAModel struct.", source: fair)
                }
            }
            guard let method = member.decl.as(FunctionDeclSyntax.self) else { continue }
            try inputs.record(method, in: model)
            guard attributes.has(Vocabulary.process) else { continue }
            var process = try processHeader(method)
            let calls = awaitedCalls(method, in: model)
            process.awaited = Set(calls.keys)
            let name = method.name.text
            for other in headers {
                let first = other.function.name.text
                if first == name {
                    throw HeaderError(message: "Two processes are named `\(name)`. Give each its own name: claims read "
                        + "`position.\(name)`.", source: method.name)
                }
                // Name what this process awaits first, in reading order: a shared procedure rather than a step inside it.
                guard let (shared, node) = other.awaited.intersection(process.awaited).compactMap({ name in calls[name].map { (name, $0) } })
                    .min(by: { $0.1.positionAfterSkippingLeadingTrivia < $1.1.positionAfterSkippingLeadingTrivia }) else { continue }
                let message = procedures(in: model)[shared] == nil
                    ? "`\(shared)` is awaited by both `\(first)` and `\(name)`. A step belongs to one process: declare a "
                        + "separate step for `\(name)`, and share the code through a private helper."
                    : "The procedure `\(shared)` is awaited by both `\(first)` and `\(name)`. A procedure belongs to one "
                        + "process: give `\(name)` its own procedure, and share the code through a private helper."
                throw HeaderError(message: message, source: node)
            }
            inputs.assign(steps: process.awaited, to: method, in: model)
            headers.append(process)
        }
        if headers.count > 1 { try checkPositionTypes(headers, in: model) }
        return headers
    }

    /// With several processes each has a generated position type named after it, and `position` is a generated
    /// `Positions`. Neither may meet another process's type or a type of the author's.
    private static func checkPositionTypes(_ headers: [ProcessHeader], in model: StructDeclSyntax) throws(HeaderError) {
        var owners: [String: String] = [:]
        for header in headers {
            let name = header.function.name.text
            let type = ProcessReader.positionType(of: Name(name))
            if let other = owners[type] {
                throw HeaderError(message: "`\(other)` and `\(name)` would both have a position type named `\(type)`. "
                    + "Rename one of the processes.", source: header.function.name)
            }
            owners[type] = name
        }
        for member in model.memberBlock.members {
            guard let declared = member.decl.asProtocol(NamedDeclSyntax.self), !member.decl.is(FunctionDeclSyntax.self),
                  !member.decl.is(VariableDeclSyntax.self) else { continue }
            let type = declared.name.text
            if type == "Positions" {
                throw HeaderError(message: "`Positions` is the type of `position` in a model with several processes. "
                    + "Rename this type.", source: declared.name)
            }
            if let process = owners[type] {
                throw HeaderError(message: "`\(type)` is the type of `position.\(process)`. Rename this type.",
                    source: declared.name)
            }
        }
    }

    private static func processHeader(_ method: FunctionDeclSyntax) throws(HeaderError) -> ProcessHeader {
        let effects = method.signature.effectSpecifiers
        guard method.body != nil, effects?.asyncSpecifier != nil,
              hasPlainThrows(method),
              method.signature.returnClause == nil,
              method.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.mutating) }),
              method.genericParameterClause == nil, method.genericWhereClause == nil else {
            throw HeaderError(message: "Declare a @Process on a static or mutating async method with no result.", source: method.signature)
        }
        guard method.signature.parameterClause.parameters.count <= 1 else {
            throw HeaderError(message: "A process has at most one parameter: the member of its family.", source: method.signature)
        }
        if let mark = method.attributes.unknown(besides: [Vocabulary.process, Vocabulary.fair, Vocabulary.rename]).first {
            throw HeaderError(message: "`@\(mark.attributeName.trimmedDescription)` on a process is not accepted by the new reader yet.",
                source: mark)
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
        return ProcessHeader(function: method, strong: mark != nil)
    }
}
