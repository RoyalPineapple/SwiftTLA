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
        case void, bool
        /// `Progress<Void>` or `Progress<Bool>`: `.pending` waits at the same step.
        case progress(giving: Bool)

        var givesBool: Bool {
            switch self {
            case .bool, .progress(giving: true): true
            case .void, .progress(giving: false): false
            }
        }
    }

    /// One `try await step(...)` in the process.
    struct Site {
        let step: FunctionDeclSyntax, call: FunctionCallExprSyntax, result: Result
        var exit: Exit = .plain(.finished)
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
    }

    /// Reads the order of the steps. `family` is the process's parameter, read by the caller.
    func shape(
        _ process: FunctionDeclSyntax, family: Model.Parameter?, steps: [String: FunctionDeclSyntax], name: Name
    ) throws(Refusal) -> Shape {
        let form = "A process is `@Process static func name() async throws`, with at most one `@In` parameter for a family."
        guard process.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }),
            process.signature.effectSpecifiers?.asyncSpecifier != nil, process.signature.returnClause == nil,
            process.genericParameterClause == nil, let body = process.body
        else { throw expressions.refuse(process.name, form) }
        if let mark = process.attributes.unknown(besides: [Vocabulary.process, Vocabulary.fair, Vocabulary.rename]).first {
            throw expressions.refuse(mark, "`@\(mark.attributeName.trimmedDescription)` on a process is not accepted by the new reader yet.")
        }
        var fairness = Model.Fairness.none
        if let mark = process.attributes.attribute(Vocabulary.fair) {
            let strong = mark.argumentList?.first?.expression.trimmedDescription == ".strong"
            fairness = family == nil ? (strong ? .strong : .weak) : (strong ? .strongEach : .weakEach)
        }

        var flow = Flow(reader: self, steps: steps)
        let entry = flow.resolve(try flow.sequence(Array(body.statements), then: .finished, breakTo: nil))
        // Reading order is the order the steps are written in.
        let order = flow.sites.indices.sorted {
            flow.sites[$0].call.positionAfterSkippingLeadingTrivia < flow.sites[$1].call.positionAfterSkippingLeadingTrivia
        }
        var renumbered: [Int: Int] = [:]
        for (new, old) in order.enumerated() { renumbered[old] = new }
        func moved(_ next: Next) -> Next {
            switch flow.resolve(next) {
            case .site(let index): .site(renumbered[index]!)
            case .finished, .loop: .finished
            }
        }
        var sites: [Site] = []
        for old in order {
            var site = flow.sites[old]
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
            positions: .init(name: "Position", cases: cases))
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
    /// body with its parameters bound to the arguments the process passed, then moves on.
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
            func move(_ next: Next) throws(Refusal) -> [Stmt] {
                guard case .site(let target) = next else {
                    return [.assign(position, try built(at) { () throws(Expr.Malformed) in try placed(shape.sites.count) }, at)]
                }
                return [.assign(position, try built(at) { () throws(Expr.Malformed) in try placed(target) }, at)]
            }
            /// What one way out of the step does to the position.
            func leave(_ outcome: Outcome) throws(Refusal) -> [Stmt] {
                switch (outcome, site.exit) {
                case (.stay, _): return []
                case (.advance, .plain(let next)): return try move(next)
                case (.advance(let value?), .decision(let yes, let no)):
                    // `return true` and `return false` say where to go without a test.
                    if case .bool(let known) = value.kind { return try move(known ? yes : no) }
                    return [.branch(value, then: try move(yes), else: try move(no), value.span)]
                case (.advance(nil), .decision):
                    throw expressions.refuse(step.name, "The process tests what this step returns, so it returns a Bool.")
                }
            }
            let body = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                let waiting = try built(at) { () throws(Expr.Malformed) -> Expr in
                    let now = shape.family == nil ? held : try .apply(.dictValue, [held, here], at: at)
                    return try .apply(.equal, [now, .enumCase(shape.positions, index, at: at)], at: at)
                }
                var result: [Stmt] = [.when(waiting, at)]
                result += try bind(site, &inner)
                result += try stepBody(Array(code.statements), result: site.result, statements, &inner, leave)
                return result
            }
            if let late = StmtReader.lateWhen(in: body) { throw late }
            var fairness = shape.fairness
            if step.attributes.has(Vocabulary.unfair) {
                guard fairness != .none else {
                    throw expressions.refuse(step.name, Self.unfairWithoutPromise)
                }
                fairness = .none
            }
            actions.append(.init(name: Name(step.name.text, tla: try ModelReader.rename(step.attributes, expressions)),
                parameters: family, fairness: fairness, body: reset + body, span: at))
        }
        return actions
    }

    static let unfairWithoutPromise =
        "`@Unfair` leaves a step out of a fair process's promise; this process makes none. Mark the process `@Fair`, or drop `@Unfair`."

    /// The step's parameters, each a local holding what the process passed.
    private func bind(_ site: Site, _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        let parameters = Array(site.step.signature.parameterClause.parameters)
        let arguments = Array(site.call.arguments)
        guard parameters.count == arguments.count else {
            throw expressions.refuse(site.call, "Pass one value for each parameter of `\(site.step.name.text)`.")
        }
        var bound: [Stmt] = []
        for (parameter, argument) in zip(parameters, arguments) {
            let label = parameter.firstName.text == "_" ? nil : parameter.firstName.text
            guard argument.label?.text == label else { throw expressions.refuse(argument, "The label here is `\(label ?? "_")`.") }
            let type = try TypeReader(expressions: expressions).read(parameter.type)
            // The argument is read before the parameter is named, so `step(id)` means the family's `id`.
            let value = try expressions.read(argument.expression, &scope, expecting: type)
            guard value.type == type else { throw expressions.refuse(argument, "This is \(value.type), not \(type).") }
            let name = (parameter.secondName ?? parameter.firstName).text
            bound.append(.local(scope.bind(name, type, at: expressions.span(parameter)), value, expressions.span(argument)))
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
        var read: [Stmt] = []
        for (index, item) in items.enumerated() {
            let rest = Array(items[(index + 1)...])
            if let returned = item.item.as(ReturnStmtSyntax.self) {
                return read + (try leave(try outcome(returned, result, &scope)))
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

    private func outcome(_ returned: ReturnStmtSyntax, _ result: Result, _ scope: inout Scope) throws(Refusal) -> Outcome {
        func bool(_ value: ExprSyntax) throws(Refusal) -> Expr {
            let read = try expressions.read(value, &scope, expecting: .bool)
            guard read.type == .bool else { throw expressions.refuse(value, "This is \(read.type), not a Bool.") }
            return read
        }
        switch result {
        case .void:
            guard returned.expression == nil else { throw expressions.refuse(returned, "This step returns nothing.") }
            return .advance(nil)
        case .bool:
            guard let value = returned.expression else { throw expressions.refuse(returned, "This step returns a Bool.") }
            return .advance(try bool(value))
        case .progress(let givesBool):
            let form = givesBool ? "Return `.pending` or `.completed(flag)`." : "Return `.pending` or `.completed()`."
            guard let value = returned.expression else { throw expressions.refuse(returned, form) }
            if let access = value.as(MemberAccessExprSyntax.self), access.base == nil, access.declName.baseName.text == "pending" {
                return .stay
            }
            guard let call = value.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                let access = call.calledExpression.as(MemberAccessExprSyntax.self), access.base == nil,
                access.declName.baseName.text == "completed", call.arguments.count == (givesBool ? 1 : 0),
                call.arguments.allSatisfy({ $0.label == nil })
            else { throw expressions.refuse(value, form) }
            return .advance(try call.arguments.first.map { argument throws(Refusal) in try bool(argument.expression) })
        }
    }

    /// What a step returns, from its signature.
    func result(of step: FunctionDeclSyntax) throws(Refusal) -> Result {
        guard let type = step.signature.returnClause?.type else { return .void }
        switch type.trimmedDescription {
        case "Bool": return .bool
        case "Progress<Void>", "Progress<()>": return .progress(giving: false)
        case "Progress<Bool>": return .progress(giving: true)
        default: throw expressions.refuse(type, "A step returns nothing, a Bool, `Progress<Void>` or `Progress<Bool>`.")
        }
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
    var sites: [ProcessReader.Site] = []
    var loops: [ProcessReader.Next?] = []
    var awaited: Set<String> = []

    init(reader: ProcessReader, steps: [String: FunctionDeclSyntax]) {
        self.reader = reader
        self.steps = steps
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
            guard returned.expression == nil else { throw expressions.refuse(returned, "A process returns nothing.") }
            return .finished
        }
        if let loop = item.item.as(WhileStmtSyntax.self) {
            guard loop.conditions.count == 1, let only = loop.conditions.first, case .expression(let test) = only.condition else {
                throw expressions.refuse(loop.conditions, "A process loops with `while true` or `while try await step()`.")
            }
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
            let site = try waitingSite(test, decides: true)
            let body = try sequence(Array(loop.body.statements), then: .site(site), breakTo: next)
            sites[site].exit = .decision(onTrue: body, onFalse: next)
            return .site(site)
        }
        if let guarded = item.item.as(GuardStmtSyntax.self) {
            guard guarded.conditions.count == 1, let only = guarded.conditions.first, case .expression(let test) = only.condition else {
                throw expressions.refuse(guarded.conditions, "A process tests a step with `guard try await step() else { ... }`.")
            }
            let site = try waitingSite(test, decides: true)
            let otherwise = try sequence(Array(guarded.body.statements), then: next, breakTo: breakTo)
            sites[site].exit = .decision(onTrue: next, onFalse: otherwise)
            return .site(site)
        }
        if item.item.is(VariableDeclSyntax.self) {
            throw expressions.refuse(item.item, "A value kept between steps is not in the gate yet.")
        }
        var expression = item.item.as(ExprSyntax.self)
        if let wrapped = item.item.as(ExpressionStmtSyntax.self) { expression = wrapped.expression }
        guard let expression else { throw expressions.refuse(item, "This kind of statement is not in a process yet.") }
        if let branch = expression.as(IfExprSyntax.self) { return try self.branch(branch, then: next, breakTo: breakTo) }
        let site = try waitingSite(expression, decides: false)
        sites[site].exit = .plain(next)
        return .site(site)
    }

    private mutating func branch(
        _ node: IfExprSyntax, then next: ProcessReader.Next, breakTo: ProcessReader.Next?
    ) throws(Refusal) -> ProcessReader.Next {
        guard node.conditions.count == 1, let only = node.conditions.first, case .expression(let test) = only.condition else {
            throw expressions.refuse(node.conditions, "A process tests a step with `if try await step() { ... }`.")
        }
        let site = try waitingSite(test, decides: true)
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

    /// `try await step(...)`: a new place where the process waits.
    private mutating func waitingSite(_ expression: ExprSyntax, decides: Bool) throws(Refusal) -> Int {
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
        guard sawAwait, let call = inner.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
            let callee = call.calledExpression.as(DeclReferenceExprSyntax.self)
        else { throw expressions.refuse(expression, "A process awaits its steps: `try await step()`. Other statements are not in a process yet.") }
        let name = callee.baseName.text
        guard let step = steps[name] else {
            throw expressions.refuse(callee, "`\(name)` is not a `@Step` of this model; a process awaits only its steps.")
        }
        guard awaited.insert(name).inserted else {
            throw expressions.refuse(call, "`\(name)` is awaited in one place in the process.")
        }
        let result = try reader.result(of: step)
        if decides, !result.givesBool {
            throw expressions.refuse(call, "The process tests what `\(name)` returns, so it returns `Bool` or `Progress<Bool>`.")
        }
        if !decides, result.givesBool {
            throw expressions.refuse(call, "`\(name)` returns a Bool: test it with `if`, `while` or `guard`.")
        }
        sites.append(.init(step: step, call: call, result: result))
        return sites.count - 1
    }
}
