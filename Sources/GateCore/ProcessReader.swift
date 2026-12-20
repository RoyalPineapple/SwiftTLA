import SwiftSyntax
import SwiftTLACheckedModel

/// A model's `@Process` and the `@Step` methods it awaits, to a position field and one action
/// per step.
///
/// Each `try await step()` in the process is a place where the process waits. The position
/// field says which one. A step's action is possible only while the process waits for it, and
/// moves the position to where the process waits next, as the process body says.
struct ProcessReader {
    let expressions: ExprReader

    /// Where the process waits after a step.
    enum Next: Hashable {
        case site(Int)
        case finished
        /// The head of a `while true` loop, known once its body is read.
        case loop(Int)
    }

    enum Exit: Hashable {
        case plain(Next)
        /// The step gives a `Bool` that picks the way on.
        case decision(onTrue: Next, onFalse: Next)
    }

    /// What a step returns, which says how it moves the position.
    enum Result {
        case void
        case value(ModelType)
        /// `Progress<T>`: `.pending` waits at the same step. `nil` for `Progress<Void>`.
        case progress(ModelType?)

        var given: ModelType? {
            switch self {
            case .void: nil
            case .value(let type): type
            case .progress(let type): type
            }
        }
    }

    /// A value the process keeps from a step for later steps: `let name = try await step()`,
    /// or `while let name = try await step()`, which goes round while the step gives a value.
    struct Kept {
        let name: String, looping: Bool, node: Syntax
    }

    /// One `try await step(...)` in the process.
    struct Site {
        let step: FunctionDeclSyntax, call: FunctionCallExprSyntax, result: Result, kept: Kept?
        /// Inside a procedure: what each of its parameters was passed, as the process wrote it.
        let aliases: [String: ExprSyntax]
        var exit: Exit = .plain(.finished)
        /// Which of the process's kept values this site sets.
        var local: Int?

        /// The arguments the step is passed, with a procedure's parameters replaced by what the
        /// procedure was passed.
        var arguments: [(label: String?, value: ExprSyntax, node: LabeledExprSyntax)] {
            call.arguments.map { argument in
                let name = argument.expression.as(DeclReferenceExprSyntax.self)?.baseName.text
                return (argument.label?.text, name.flatMap { aliases[$0] } ?? argument.expression, argument)
            }
        }
    }

    /// A value the process keeps between steps. It is a field of the state, `nil` until the step
    /// that gives it runs; a later step reads it only where Swift lets the process name it.
    struct Local {
        /// The value's type; the field holds it as an optional.
        let name: String, wrapped: ModelType, span: SourceSpan
    }

    /// The process read: its steps in reading order, each with where it goes next, and where
    /// the process starts.
    struct Shape {
        let process: FunctionDeclSyntax
        let name: Name
        let family: Model.Parameter?
        let fairness: Model.Fairness
        let sites: [Site]
        let entry: Int?
        let positions: ModelType.Enumeration
        /// Kept in the fields right after `position`, in this order.
        let locals: [Local]
    }

    /// Reads the order of the steps. `family` is the process's parameter, read by the caller.
    func shape(
        _ process: FunctionDeclSyntax, family: Model.Parameter?, steps: [String: FunctionDeclSyntax],
        procedures: [String: FunctionDeclSyntax], name: Name
    ) throws(Refusal) -> Shape {
        let form = "A process is `@Process static func name() async throws`, with at most one `@In` parameter for a family."
        guard process.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }),
            process.signature.effectSpecifiers?.asyncSpecifier != nil, process.signature.returnClause == nil,
            process.genericParameterClause == nil, let body = process.body
        else { throw expressions.refuse(process.name, form) }
        if let mark = process.attributes.unknown(besides: [Vocabulary.process, Vocabulary.fair, Vocabulary.rename]).first {
            throw expressions.refuse(mark, "`@\(mark.attributeName.trimmedDescription)` on a process is not accepted by the new reader yet.")
        }
        // The runtime keeps running a process, so it is weakly fair with no mark.
        var strong = false
        if let mark = process.attributes.attribute(Vocabulary.fair) {
            guard mark.argumentList?.count == 1, mark.argumentList?.first?.expression.trimmedDescription == ".strong" else {
                throw expressions.refuse(mark, "A process is fair already; `@Fair(.strong)` asks for strong fairness.")
            }
            strong = true
        }
        let fairness: Model.Fairness = family == nil ? (strong ? .strong : .weak) : (strong ? .strongEach : .weakEach)

        var flow = Flow(reader: self, steps: steps, procedures: procedures)
        let entry = flow.resolve(try flow.sequence(Array(body.statements), then: .finished, breakTo: nil))
        let idle = (Array(steps.values) + Array(procedures.values)).filter { !flow.awaited.contains($0.name.text) }
        if let first = idle.min(by: { $0.positionAfterSkippingLeadingTrivia < $1.positionAfterSkippingLeadingTrivia }) {
            throw expressions.refuse(first.name, "The process never awaits `\(first.name.text)`, so it never runs.")
        }
        // Reading order: the order a run meets the steps, with a procedure's steps where it is
        // awaited, and the way a test takes when true first.
        var order: [Int] = []
        var waiting = [entry]
        while let next = waiting.popLast() {
            guard case .site(let index) = flow.resolve(next), !order.contains(index) else { continue }
            order.append(index)
            switch flow.sites[index].exit {
            case .plain(let after): waiting.append(after)
            case .decision(let yes, let no): waiting += [no, yes]
            }
        }
        order += flow.sites.indices.filter { !order.contains($0) }
        var renumbered: [Int: Int] = [:]
        for (new, old) in order.enumerated() { renumbered[old] = new }
        func moved(_ next: Next) -> Next {
            switch flow.resolve(next) {
            case .site(let index): .site(renumbered[index]!)
            case .finished, .loop: .finished
            }
        }
        var sites: [Site] = []
        var locals: [Local] = []
        for old in order {
            var site = flow.sites[old]
            if let kept = site.kept, var wrapped = site.result.given {
                if kept.looping, case .optional(let inner) = wrapped { wrapped = inner }
                guard !locals.contains(where: { $0.name == kept.name }) else {
                    throw expressions.refuse(kept.node, "`\(kept.name)` is kept once in a process; give the other value another name.")
                }
                site.local = locals.count
                locals.append(.init(name: kept.name, wrapped: wrapped, span: expressions.span(kept.node)))
            }
            switch site.exit {
            case .plain(let next): site.exit = .plain(moved(next))
            case .decision(let yes, let no): site.exit = .decision(onTrue: moved(yes), onFalse: moved(no))
            }
            sites.append(site)
        }
        guard case .site(let first) = moved(entry) else {
            throw expressions.refuse(process.name, "A process awaits at least one `@Step`.")
        }
        var cases: [ModelType.Enumeration.Case] = []
        for site in sites {
            let swift = site.step.name.text
            guard swift != "finished" else {
                throw expressions.refuse(site.step.name, "`finished` is the position after the last step; name the step something else.")
            }
            cases.append(.init(name: swift, text: try ModelReader.rename(site.step.attributes, expressions) ?? swift))
        }
        cases.append(.init(name: "finished", text: "finished"))
        return Shape(process: process, name: name, family: family, fairness: fairness, sites: sites, entry: first,
            positions: .init(name: "Position", cases: cases), locals: locals)
    }

    /// The position each copy starts at, and the set of copies for a family.
    func start(_ shape: Shape, _ scope: inout Scope) throws(Refusal) -> Model.Start {
        let at = expressions.span(shape.process.name)
        let all = try shape.family.map { family throws(Refusal) in try copies(family, at: at) }
        // The member is named only inside this expression.
        let member = scope.block { inner in shape.family.map { inner.bind($0.name.swift, $0.type, at: at) } }
        return try built(at) { () throws(Expr.Malformed) -> Model.Start in
            let entry = try Expr.enumCase(shape.positions, shape.entry ?? shape.sites.count, at: at)
            guard let all, let member else { return .value(entry) }
            return .value(try .dictionaryFrom(member, over: all, value: entry, at: at))
        }
    }

    /// The type of the field that keeps a value, one for each copy in a family.
    func fieldType(_ shape: Shape, local: Int) -> ModelType {
        let held = ModelType.optional(shape.locals[local].wrapped)
        return shape.family.map { .dictionary($0.type, held) } ?? held
    }

    /// A kept value starts as `nil`: no step has given it yet.
    func start(_ shape: Shape, local: Int, _ scope: inout Scope) throws(Refusal) -> Model.Start {
        let at = shape.locals[local].span
        let all = try shape.family.map { family throws(Refusal) in try copies(family, at: at) }
        let member = scope.block { inner in shape.family.map { inner.bind($0.name.swift, $0.type, at: at) } }
        return try built(at) { () throws(Expr.Malformed) -> Model.Start in
            let empty = try Expr.none(shape.locals[local].wrapped, at: at)
            guard let all, let member else { return .value(empty) }
            return .value(try .dictionaryFrom(member, over: all, value: empty, at: at))
        }
    }

    /// True once every copy has returned.
    func finished(_ shape: Shape, position: FieldID, _ scope: inout Scope) throws(Refusal) -> Expr {
        let at = expressions.span(shape.process.name)
        let all = try shape.family.map { family throws(Refusal) in try copies(family, at: at) }
        let member = scope.block { inner in shape.family.map { inner.bind($0.name.swift, $0.type, at: at) } }
        return try built(at) { () throws(Expr.Malformed) -> Expr in
            let held = Expr.field(position, fieldType(shape), at: at)
            let end = try Expr.enumCase(shape.positions, shape.sites.count, at: at)
            guard let family = shape.family, let all, let member else { return try .apply(.equal, [held, end], at: at) }
            let one = try Expr.apply(.dictValue, [held, .local(member, family.type, at: at)], at: at)
            return try .quantified(.allSatisfy, member, over: all, body: try .apply(.equal, [one, end], at: at), at: at)
        }
    }

    func fieldType(_ shape: Shape) -> ModelType {
        shape.family.map { .dictionary($0.type, .enumeration(shape.positions)) } ?? .enumeration(shape.positions)
    }

    /// The values a family's parameter takes, as a set.
    private func copies(_ family: Model.Parameter, at: SourceSpan) throws(Refusal) -> Expr {
        try built(at) { () throws(Expr.Malformed) -> Expr in
            switch (family.domain, family.type) {
            case (.members(let members), _): members
            case (.wholeType, .enumeration(let declared)): try .apply(.arrayElements, [.allCases(declared, at: at)], at: at)
            case (.wholeType, _): try .setLiteral([.bool(false, at: at), .bool(true, at: at)], of: .bool, at: at)
            }
        }
    }

    /// One action for each step: possible where the process waits for it, it runs the step's
    /// body with its parameters bound to the arguments the process passed, then moves on. The
    /// kept values are the fields right after `position`.
    func actions(
        _ shape: Shape, position: FieldID, statements: StmtReader, reset: [Stmt], _ scope: inout Scope
    ) throws(Refusal) -> [Model.Action] {
        var actions: [Model.Action] = []
        let family = shape.family.map { [$0] } ?? []
        for (index, site) in shape.sites.enumerated() {
            let step = site.step
            let at = expressions.span(step)
            guard let code = step.body else { throw expressions.refuse(step.name, "A step has a body.") }
            scope.parameters = family.map { ($0.name.swift, $0.type) }
            let held = Expr.field(position, fieldType(shape), at: at)
            let here = Expr.parameter(ParameterID(0), shape.family?.type ?? .bool, at: at)
            func placed(_ case: Int) throws(Expr.Malformed) -> Expr {
                let value = try Expr.enumCase(shape.positions, `case`, at: at)
                return shape.family == nil ? value : try .apply(.dictSetting, [held, here, value], at: at)
            }
            /// The field that keeps value `local`, and the same for this copy of a family.
            func kept(_ local: Int) -> (field: FieldID, value: Expr) {
                let field = FieldID(position.index + 1 + local)
                return (field, Expr.field(field, fieldType(shape, local: local), at: at))
            }
            func store(_ value: Expr) throws(Refusal) -> [Stmt] {
                guard let local = site.local, let looping = site.kept?.looping else { return [] }
                let (field, whole) = kept(local)
                return [.assign(field, try built(at) { () throws(Expr.Malformed) -> Expr in
                    let held = looping ? value : try .apply(.optionalSome, [value], at: at)
                    return shape.family == nil ? held : try .apply(.dictSetting, [whole, here, held], at: at)
                }, at)]
            }
            func move(_ next: Next) throws(Refusal) -> [Stmt] {
                guard case .site(let target) = next else {
                    return [.assign(position, try built(at) { () throws(Expr.Malformed) in try placed(shape.sites.count) }, at)]
                }
                return [.assign(position, try built(at) { () throws(Expr.Malformed) in try placed(target) }, at)]
            }
            /// What one way out of the step does to the kept values and the position.
            func leave(_ outcome: Outcome) throws(Refusal) -> [Stmt] {
                guard case .advance(let value) = outcome else { return [] }
                let stored = try value.map { value throws(Refusal) in try store(value) } ?? []
                switch (site.exit, value) {
                case (.plain(let next), _): return stored + (try move(next))
                case (.decision(let yes, let no), let value?):
                    if site.kept?.looping == true {
                        // `while let`: round again while the step gives a value.
                        if case .none = value.kind { return stored + (try move(no)) }
                        let given = try built(at) { () throws(Expr.Malformed) -> Expr in
                            try .apply(.not, [try .apply(.optionalIsNil, [value], at: at)], at: at)
                        }
                        return stored + [.branch(given, then: try move(yes), else: try move(no), value.span)]
                    }
                    // `return true` and `return false` say where to go without a test.
                    if case .bool(let known) = value.kind { return try move(known ? yes : no) }
                    return [.branch(value, then: try move(yes), else: try move(no), value.span)]
                case (.decision, nil):
                    throw expressions.refuse(step.name, "The process tests what this step returns, so it returns a value.")
                }
            }
            let body = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                let waiting = try built(at) { () throws(Expr.Malformed) -> Expr in
                    let now = shape.family == nil ? held : try .apply(.dictValue, [held, here], at: at)
                    return try .apply(.equal, [now, .enumCase(shape.positions, index, at: at)], at: at)
                }
                var result: [Stmt] = [.when(waiting, at)]
                // The kept values this call passes on, by the names the process gave them.
                let named = Set(site.arguments.flatMap { $0.value.tokens(viewMode: .sourceAccurate).map(\.text) })
                for (local, value) in shape.locals.enumerated() where named.contains(value.name) {
                    let whole = kept(local).value
                    let read = try built(at) { () throws(Expr.Malformed) -> Expr in
                        let held = shape.family == nil ? whole : try .apply(.dictValue, [whole, here], at: at)
                        return try .apply(.optionalUnwrap, [held], at: at)
                    }
                    result.append(.local(inner.bind(value.name, value.wrapped, at: value.span), read, at))
                }
                result += try bind(site, &inner)
                result += try stepBody(Array(code.statements), result: site.result, statements, &inner, leave)
                return result
            }
            if let late = StmtReader.lateWhen(in: body) { throw late }
            let fairness = step.attributes.has(Vocabulary.unfair) ? .none : shape.fairness
            actions.append(.init(name: Name(step.name.text, tla: try ModelReader.rename(step.attributes, expressions)),
                parameters: family, fairness: fairness, body: reset + body, span: at))
        }
        return actions
    }

    /// The step's parameters, each a local holding what the process passed.
    private func bind(_ site: Site, _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        let parameters = Array(site.step.signature.parameterClause.parameters)
        let arguments = site.arguments
        guard parameters.count == arguments.count else {
            throw expressions.refuse(site.call, "Pass one value for each parameter of `\(site.step.name.text)`.")
        }
        var bound: [Stmt] = []
        for (parameter, argument) in zip(parameters, arguments) {
            let label = parameter.firstName.text == "_" ? nil : parameter.firstName.text
            guard argument.label == label else { throw expressions.refuse(argument.node, "The label here is `\(label ?? "_")`.") }
            let type = try TypeReader(expressions: expressions).read(parameter.type)
            // The argument is read before the parameter is named, so `step(id)` means the family's `id`.
            let value = try expressions.read(argument.value, &scope, expecting: type)
            guard value.type == type else { throw expressions.refuse(argument.node, "This is \(value.type), not \(type).") }
            let name = (parameter.secondName ?? parameter.firstName).text
            bound.append(.local(scope.bind(name, type, at: expressions.span(parameter)), value, expressions.span(argument.node)))
        }
        return bound
    }

    /// How a step ends: it moves on, maybe with the `Bool` the process tests, or it waits.
    enum Outcome {
        case advance(Expr?)
        case stay
    }

    /// The statements of a step. A `return` ends the step there; an `if` or `guard` that holds a
    /// `return` takes the statements after it into the arm that goes on.
    private func stepBody(
        _ items: [CodeBlockItemSyntax], result: Result, _ statements: StmtReader, _ scope: inout Scope,
        _ leave: (Outcome) throws(Refusal) -> [Stmt]
    ) throws(Refusal) -> [Stmt] {
        // `{ value }`: a step that gives a value with one expression returns it, as in Swift.
        if result.given != nil, items.count == 1, let only = items.first?.item.as(ExprSyntax.self),
            !only.is(IfExprSyntax.self), !only.is(SwitchExprSyntax.self) {
            return try leave(try outcome(only, at: only, result, &scope))
        }
        var read: [Stmt] = []
        for (index, item) in items.enumerated() {
            let rest = Array(items[(index + 1)...])
            if let returned = item.item.as(ReturnStmtSyntax.self) {
                return read + (try leave(try outcome(returned.expression, at: returned, result, &scope)))
            }
            if let guarded = item.item.as(GuardStmtSyntax.self) {
                let test = try condition(guarded.conditions, &scope)
                let otherwise = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                    try stepBody(Array(guarded.body.statements), result: result, statements, &inner, leave)
                }
                let then = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                    try stepBody(rest, result: result, statements, &inner, leave)
                }
                return read + [.branch(test, then: then, else: otherwise, expressions.span(guarded))]
            }
            var expression = item.item.as(ExprSyntax.self)
            if let wrapped = item.item.as(ExpressionStmtSyntax.self) { expression = wrapped.expression }
            if let branch = expression?.as(IfExprSyntax.self),
                branch.tokens(viewMode: .sourceAccurate).contains(where: { $0.tokenKind == .keyword(.return) }) {
                let test = try condition(branch.conditions, &scope)
                let then = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                    try stepBody(Array(branch.body.statements) + rest, result: result, statements, &inner, leave)
                }
                var otherwise = rest
                switch branch.elseBody {
                case .none: break
                case .codeBlock(let block): otherwise = Array(block.statements) + rest
                case .ifExpr(let chained): otherwise = [CodeBlockItemSyntax(item: .expr(ExprSyntax(chained)))] + rest
                }
                let other = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                    try stepBody(otherwise, result: result, statements, &inner, leave)
                }
                return read + [.branch(test, then: then, else: other, expressions.span(branch))]
            }
            read += try statements.statement(item, &scope)
        }
        // The end of a step that returns nothing goes on, as `return` would.
        if case .void = result {} else if let last = items.last {
            throw expressions.refuse(last, "This way through the step returns nothing.")
        }
        return read + (try leave(.advance(nil)))
    }

    private func condition(_ conditions: ConditionElementListSyntax, _ scope: inout Scope) throws(Refusal) -> Expr {
        guard conditions.count == 1, let only = conditions.first, case .expression(let test) = only.condition else {
            throw expressions.refuse(conditions, "Before a `return` in a step, a condition is one Bool; join several with `&&`.")
        }
        let read = try expressions.read(test, &scope, expecting: .bool)
        guard read.type == .bool else { throw expressions.refuse(test, "This is \(read.type), not a Bool.") }
        return read
    }

    /// What `return value` gives; `node` is the `return`, or the lone expression of a step that
    /// returns it without the word.
    private func outcome(_ value: ExprSyntax?, at node: some SyntaxProtocol, _ result: Result, _ scope: inout Scope) throws(Refusal) -> Outcome {
        func given(_ value: ExprSyntax, _ type: ModelType) throws(Refusal) -> Expr {
            let read = try expressions.read(value, &scope, expecting: type)
            guard read.type == type else { throw expressions.refuse(value, "This is \(read.type), not \(type).") }
            return read
        }
        switch result {
        case .void:
            guard value == nil else { throw expressions.refuse(node, "This step returns nothing.") }
            return .advance(nil)
        case .value(let type):
            guard let value else { throw expressions.refuse(node, "This step returns \(type).") }
            return .advance(try given(value, type))
        case .progress(let type):
            let form = type == nil ? "Return `.pending` or `.completed()`." : "Return `.pending` or `.completed(value)`."
            guard let value else { throw expressions.refuse(node, form) }
            if let access = value.as(MemberAccessExprSyntax.self), access.base == nil, access.declName.baseName.text == "pending" {
                return .stay
            }
            guard let call = value.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                let access = call.calledExpression.as(MemberAccessExprSyntax.self), access.base == nil,
                access.declName.baseName.text == "completed", call.arguments.count == (type == nil ? 0 : 1),
                call.arguments.allSatisfy({ $0.label == nil })
            else { throw expressions.refuse(value, form) }
            guard let type, let argument = call.arguments.first else { return .advance(nil) }
            return .advance(try given(argument.expression, type))
        }
    }

    /// What a step returns, from its signature.
    func result(of step: FunctionDeclSyntax) throws(Refusal) -> Result {
        guard let type = step.signature.returnClause?.type else { return .void }
        guard let named = type.as(IdentifierTypeSyntax.self), named.name.text == "Progress" else {
            return .value(try TypeReader(expressions: expressions).read(type))
        }
        guard let arguments = named.genericArgumentClause?.arguments, arguments.count == 1,
            case .type(let given) = arguments.first?.argument
        else { throw expressions.refuse(type, "Write `Progress<Value>`, or `Progress<Void>`.") }
        if ["Void", "()"].contains(given.trimmedDescription) { return .progress(nil) }
        return .progress(try TypeReader(expressions: expressions).read(given))
    }

    private func built<T>(_ at: SourceSpan, _ make: () throws(Expr.Malformed) -> T) throws(Refusal) -> T {
        do { return try make() } catch { throw Refusal(message: "The reader built a malformed process step: \(error.description).", span: at) }
    }
}

/// The process body read backwards: each statement is read knowing where the process goes
/// after it, so every await knows where it leads.
private struct Flow {
    let reader: ProcessReader
    let steps: [String: FunctionDeclSyntax]
    /// `async` methods that await steps. Each is awaited in one place, so its body is read
    /// there, as if written in the process.
    let procedures: [String: FunctionDeclSyntax]
    var sites: [ProcessReader.Site] = []
    var loops: [ProcessReader.Next?] = []
    var awaited: Set<String> = []
    /// Where `return` goes: the end of the process, or after the procedure being read.
    var returnTo: ProcessReader.Next = .finished
    /// The procedure being read: what each of its parameters was passed.
    var aliases: [String: ExprSyntax] = [:]

    init(reader: ProcessReader, steps: [String: FunctionDeclSyntax], procedures: [String: FunctionDeclSyntax]) {
        self.reader = reader
        self.steps = steps
        self.procedures = procedures
    }

    var expressions: ExprReader { reader.expressions }

    func resolve(_ next: ProcessReader.Next) -> ProcessReader.Next {
        var next = next
        var seen: Set<Int> = []
        while case .loop(let index) = next, seen.insert(index).inserted, let target = loops[index] { next = target }
        return next
    }

    mutating func sequence(
        _ items: [CodeBlockItemSyntax], then next: ProcessReader.Next, breakTo: ProcessReader.Next?
    ) throws(Refusal) -> ProcessReader.Next {
        var next = next
        for item in items.reversed() { next = try statement(item, then: next, breakTo: breakTo) }
        return next
    }

    private mutating func statement(
        _ item: CodeBlockItemSyntax, then next: ProcessReader.Next, breakTo: ProcessReader.Next?
    ) throws(Refusal) -> ProcessReader.Next {
        if item.item.is(BreakStmtSyntax.self) {
            guard let breakTo else { throw expressions.refuse(item, "`break` leaves a loop; there is none here.") }
            return breakTo
        }
        if let returned = item.item.as(ReturnStmtSyntax.self) {
            guard returned.expression == nil else { throw expressions.refuse(returned, "A process or procedure returns nothing.") }
            return returnTo
        }
        if let loop = item.item.as(WhileStmtSyntax.self) {
            let form = "A process loops with `while true`, `while try await step()` or `while let value = try await step()`."
            guard loop.conditions.count == 1, let only = loop.conditions.first else { throw expressions.refuse(loop.conditions, form) }
            if case .optionalBinding(let binding) = only.condition {
                guard binding.bindingSpecifier.tokenKind == .keyword(.let), let name = binding.pattern.as(IdentifierPatternSyntax.self),
                    let source = binding.initializer?.value
                else { throw expressions.refuse(binding, form) }
                let kept = ProcessReader.Kept(name: name.identifier.text, looping: true, node: Syntax(binding))
                let site = try waitingSite(source, use: .keep(kept))
                let body = try sequence(Array(loop.body.statements), then: .site(site), breakTo: next)
                sites[site].exit = .decision(onTrue: body, onFalse: next)
                return .site(site)
            }
            guard case .expression(let test) = only.condition else { throw expressions.refuse(loop.conditions, form) }
            if test.as(BooleanLiteralExprSyntax.self)?.literal.tokenKind == .keyword(.true) {
                let index = loops.count
                loops.append(nil)
                let entry = try sequence(Array(loop.body.statements), then: .loop(index), breakTo: next)
                guard resolve(entry) != .loop(index) else {
                    throw expressions.refuse(loop.whileKeyword, "A loop in a process awaits a `@Step`; otherwise it never gives way.")
                }
                loops[index] = entry
                return entry
            }
            let site = try waitingSite(test, use: .decide)
            let body = try sequence(Array(loop.body.statements), then: .site(site), breakTo: next)
            sites[site].exit = .decision(onTrue: body, onFalse: next)
            return .site(site)
        }
        if let guarded = item.item.as(GuardStmtSyntax.self) {
            guard guarded.conditions.count == 1, let only = guarded.conditions.first, case .expression(let test) = only.condition else {
                throw expressions.refuse(guarded.conditions, "A process tests a step with `guard try await step() else { ... }`.")
            }
            let site = try waitingSite(test, use: .decide)
            let otherwise = try sequence(Array(guarded.body.statements), then: next, breakTo: breakTo)
            sites[site].exit = .decision(onTrue: next, onFalse: otherwise)
            return .site(site)
        }
        if let declaration = item.item.as(VariableDeclSyntax.self) {
            guard declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.bindings.count == 1,
                let binding = declaration.bindings.first, let name = binding.pattern.as(IdentifierPatternSyntax.self),
                let source = binding.initializer?.value
            else { throw expressions.refuse(declaration, "A process keeps a value from a step: `let name = try await step()`.") }
            let kept = ProcessReader.Kept(name: name.identifier.text, looping: false, node: Syntax(name))
            let site = try waitingSite(source, use: .keep(kept))
            sites[site].exit = .plain(next)
            return .site(site)
        }
        var expression = item.item.as(ExprSyntax.self)
        if let wrapped = item.item.as(ExpressionStmtSyntax.self) { expression = wrapped.expression }
        guard let expression else { throw expressions.refuse(item, "This kind of statement is not in a process yet.") }
        if let branch = expression.as(IfExprSyntax.self) { return try self.branch(branch, then: next, breakTo: breakTo) }
        if let entry = try procedure(expression, then: next) { return entry }
        let site = try waitingSite(expression, use: .plain)
        sites[site].exit = .plain(next)
        return .site(site)
    }

    private mutating func branch(
        _ node: IfExprSyntax, then next: ProcessReader.Next, breakTo: ProcessReader.Next?
    ) throws(Refusal) -> ProcessReader.Next {
        guard node.conditions.count == 1, let only = node.conditions.first, case .expression(let test) = only.condition else {
            throw expressions.refuse(node.conditions, "A process tests a step with `if try await step() { ... }`.")
        }
        let site = try waitingSite(test, use: .decide)
        let yes = try sequence(Array(node.body.statements), then: next, breakTo: breakTo)
        var no = next
        switch node.elseBody {
        case .none: break
        case .codeBlock(let block): no = try sequence(Array(block.statements), then: next, breakTo: breakTo)
        case .ifExpr(let chained): no = try branch(chained, then: next, breakTo: breakTo)
        }
        sites[site].exit = .decision(onTrue: yes, onFalse: no)
        return .site(site)
    }

    /// `try await procedure(...)`: its body, read where it is awaited. `nil` if this awaits no
    /// procedure.
    private mutating func procedure(_ expression: ExprSyntax, then next: ProcessReader.Next) throws(Refusal) -> ProcessReader.Next? {
        guard let call = awaitedCall(expression), let callee = call.calledExpression.as(DeclReferenceExprSyntax.self),
            let procedure = procedures[callee.baseName.text], let body = procedure.body
        else { return nil }
        let name = callee.baseName.text
        guard awaited.insert(name).inserted else {
            throw expressions.refuse(call, "`\(name)` is awaited in one place in the process.")
        }
        let parameters = Array(procedure.signature.parameterClause.parameters)
        guard parameters.count == call.arguments.count else {
            throw expressions.refuse(call, "Pass one value for each parameter of `\(name)`.")
        }
        var passed: [String: ExprSyntax] = [:]
        for (parameter, argument) in zip(parameters, call.arguments) {
            let label = parameter.firstName.text == "_" ? nil : parameter.firstName.text
            guard argument.label?.text == label else { throw expressions.refuse(argument, "The label here is `\(label ?? "_")`.") }
            var value = argument.expression
            if let outer = value.as(DeclReferenceExprSyntax.self).flatMap({ aliases[$0.baseName.text] }) { value = outer }
            passed[(parameter.secondName ?? parameter.firstName).text] = value
        }
        let saved = (returnTo, aliases)
        defer { (returnTo, aliases) = saved }
        (returnTo, aliases) = (next, passed)
        return try sequence(Array(body.statements), then: next, breakTo: nil)
    }

    /// The call under `try await`, if the expression is one.
    private func awaitedCall(_ expression: ExprSyntax) -> FunctionCallExprSyntax? {
        var inner = expression
        var sawAwait = false
        while true {
            if let attempt = inner.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil {
                inner = attempt.expression
            } else if let waited = inner.as(AwaitExprSyntax.self) {
                inner = waited.expression
                sawAwait = true
            } else { break }
        }
        guard sawAwait, let call = inner.as(FunctionCallExprSyntax.self), call.trailingClosure == nil else { return nil }
        return call
    }

    /// What the process does with what a step returns.
    enum Use {
        case plain
        /// A Bool that picks the way on.
        case decide
        case keep(ProcessReader.Kept)
    }

    /// `try await step(...)`: a new place where the process waits.
    private mutating func waitingSite(_ expression: ExprSyntax, use: Use) throws(Refusal) -> Int {
        guard let call = awaitedCall(expression), let callee = call.calledExpression.as(DeclReferenceExprSyntax.self)
        else { throw expressions.refuse(expression, "A process awaits its steps: `try await step()`. Other statements are not in a process yet.") }
        let name = callee.baseName.text
        if procedures[name] != nil {
            throw expressions.refuse(call, "A procedure is awaited on its own line; it gives no value yet.")
        }
        guard let step = steps[name] else {
            throw expressions.refuse(callee, "`\(name)` is not a `@Step` of this model; a process awaits only its steps.")
        }
        guard awaited.insert(name).inserted else {
            throw expressions.refuse(call, "`\(name)` is awaited in one place in the process.")
        }
        let result = try reader.result(of: step)
        var kept: ProcessReader.Kept?
        switch (use, result.given) {
        case (.plain, nil), (.decide, .bool?): break
        case (.plain, _?):
            throw expressions.refuse(call, "`\(name)` returns a value: keep it with `let`, or test a Bool with `if`, `while` or `guard`.")
        case (.decide, _):
            throw expressions.refuse(call, "The process tests what `\(name)` returns, so it returns `Bool` or `Progress<Bool>`.")
        case (.keep(let value), let given):
            guard let given, value.looping == given.isOptional else {
                throw expressions.refuse(call, value.looping
                    ? "`while let` goes round while `\(name)` gives a value, so it returns an optional."
                    : "The process keeps what `\(name)` returns, so it returns a value that is not optional.")
            }
            kept = value
        }
        sites.append(.init(step: step, call: call, result: result, kept: kept, aliases: aliases))
        return sites.count - 1
    }
}
