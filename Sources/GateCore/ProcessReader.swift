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
    let constants: [Model.Constant]

    /// Where the process waits after a step.
    enum Next: Hashable {
        case site(Int)
        case finished
        /// The head of a `while true` loop, known once its body is read.
        case loop(Int)
        /// Entering a range resets its counter. A completed iteration advances it.
        indirect case enter(Int, Next)
        case advance(Int)
        indirect case test(String, SourceSpan, Next, Next)

        var first: Next {
            if case .enter(_, let body) = self { return body.first }
            return self
        }
    }

    struct Iteration {
        let name: String, lower: Int, last: Int, span: SourceSpan, visible: Range<Int>
        var body: Next, after: Next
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
    /// or an optional binding in a condition.
    struct Kept {
        let name: String, conditional: Bool, node: Syntax
    }

    struct Argument {
        let name: String
        let type: ModelType
        let parameter: FunctionParameterSyntax
        let actual: LabeledExprSyntax
    }

    /// The arguments of each enclosing procedure call, outermost first,
    /// followed by those of this step. Each list has a separate Swift scope.
    struct Site {
        let step: FunctionDeclSyntax, result: Result, kept: Kept?
        let calls: [[Argument]]
        var exit: Exit
        /// Which of the process's kept values this site sets.
        var local: Int?
    }

    /// A value the process keeps between steps. It is a field of the state, `nil` until the step
    /// that gives it runs; a later step reads it only where Swift lets the process name it.
    struct Local {
        /// Step results are optional until given. A loop counter starts at its lower bound.
        let name: String, wrapped: ModelType, span: SourceSpan, visible: Range<Int>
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
        let ranges: [Iteration]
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
        let entry = try flow.sequence(Array(body.statements), then: .finished, breakTo: nil)
        let idle = (Array(steps.values) + Array(procedures.values)).filter { !flow.awaited.contains($0.name.text) }
        if let first = idle.min(by: { $0.positionAfterSkippingLeadingTrivia < $1.positionAfterSkippingLeadingTrivia }) {
            throw expressions.refuse(first.name, "The process never awaits `\(first.name.text)`, so it never runs.")
        }
        // Reading order: the order a run meets the steps, with a procedure's steps where it is
        // awaited, and the way a test takes when true first.
        var order: [Int] = []
        var waiting = [entry]
        while let next = waiting.popLast() {
            let target = flow.resolve(next).first
            if case .test(_, _, let yes, let no) = target {
                waiting += [no, yes]
                continue
            }
            if case .advance(let range) = target {
                waiting.append(flow.ranges[range].after)
                continue
            }
            guard case .site(let index) = target, !order.contains(index) else { continue }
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
            case .test(let name, let at, let yes, let no): .test(name, at, moved(yes), moved(no))
            case .site(let index): .site(renumbered[index]!)
            case .enter(let range, let body): .enter(range, moved(body))
            case .advance(let range): .advance(range)
            case .finished, .loop: .finished
            }
        }
        var sites: [Site] = []
        let ranges = flow.ranges.map { range in
            Iteration(name: range.name, lower: range.lower, last: range.last, span: range.span, visible: range.visible,
                body: moved(range.body), after: moved(range.after))
        }
        var locals = ranges.map { Local(name: $0.name, wrapped: .int, span: $0.span, visible: $0.visible) }
        var bindings: [SyntaxIdentifier: Int] = [:]
        for old in order {
            var site = flow.sites[old]
            if let kept = site.kept, let index = bindings[kept.node.id] {
                // All returns from a procedure write the caller's single binding.
                site.local = index
            } else if let kept = site.kept, var wrapped = site.result.given {
                if kept.conditional, case .optional(let inner) = wrapped { wrapped = inner }
                guard !locals.contains(where: { $0.name == kept.name }) else {
                    throw expressions.refuse(kept.node, "`\(kept.name)` is kept once in a process; give the other value another name.")
                }
                bindings[kept.node.id] = locals.count
                site.local = locals.count
                locals.append(.init(name: kept.name, wrapped: wrapped, span: expressions.span(kept.node),
                    visible: visibility(of: kept)))
            }
            switch site.exit {
            case .plain(let next): site.exit = .plain(moved(next))
            case .decision(let yes, let no): site.exit = .decision(onTrue: moved(yes), onFalse: moved(no))
            }
            sites.append(site)
        }
        let first: Int?
        switch moved(entry).first {
        case .site(let index): first = index
        case .finished where !ranges.isEmpty && !sites.isEmpty: first = nil
        default: throw expressions.refuse(process.name, "A process awaits at least one `@Step`.")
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
            positions: .init(name: "Position", cases: cases), locals: locals, ranges: ranges)
    }

    /// A binding may outlive its Swift scope in the checked state. Only the body that
    /// introduced the binding may read it. A guard introduces its name after the else block.
    private func visibility(of kept: Kept) -> Range<Int> {
        var node = kept.node
        var start = node.endPosition.utf8Offset
        while let parent = node.parent {
            if let branch = parent.as(IfExprSyntax.self) { return expressions.span(branch.body).utf8 }
            if let loop = parent.as(WhileStmtSyntax.self) { return expressions.span(loop.body).utf8 }
            if parent.is(GuardStmtSyntax.self) || parent.is(VariableDeclSyntax.self) { start = parent.endPosition.utf8Offset }
            if parent.is(CodeBlockSyntax.self) { return start..<parent.endPosition.utf8Offset }
            node = parent
        }
        return start..<start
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
        let held = shape.ranges.indices.contains(local) ? ModelType.int : .optional(shape.locals[local].wrapped)
        return shape.family.map { .dictionary($0.type, held) } ?? held
    }

    /// A loop starts at its lower bound. A value from a step starts as `nil`.
    func start(_ shape: Shape, local: Int, _ scope: inout Scope) throws(Refusal) -> Model.Start {
        let at = shape.locals[local].span
        let all = try shape.family.map { family throws(Refusal) in try copies(family, at: at) }
        let member = scope.block { inner in shape.family.map { inner.bind($0.name.swift, $0.type, at: at) } }
        return try built(at) { () throws(Expr.Malformed) -> Model.Start in
            let initial = shape.ranges.indices.contains(local)
                ? Expr.int(shape.ranges[local].lower, at: at) : try Expr.none(shape.locals[local].wrapped, at: at)
            guard let all, let member else { return .value(initial) }
            return .value(try .dictionaryFrom(member, over: all, value: initial, at: at))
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

    /// The parent can take an input once none of its owned members has an enabled process turn.
    /// Ask about the complete turn, including guards, handlers, and queue admission.
    func quiet(_ process: Model.Process, _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        guard !process.path.isEmpty, !process.linked else { return [] }
        let at = process.span
        var domains: [(LocalID, Expr)] = []
        var arguments: [Expr] = []
        if let copy = process.copy {
            var members = Expr.field(process.position, scope.fields[process.position.index].type, at: at)
            for part in process.path {
                if case .dictionary = members.type { break }
                let record = members
                members = try built(at) { () throws(Expr.Malformed) in try .recordField(record, part, at: at) }
            }
            let id = scope.block { $0.bind("worker", copy.type, at: at) }
            let keys = try built(at) { () throws(Expr.Malformed) in try Expr.apply(.dictKeys, [members], at: at) }
            domains.append((id, keys))
            arguments.append(.local(id, copy.type, at: at))
        }
        if let parameter = process.family {
            let item = scope.block { $0.bind("instance", parameter.type, at: at) }
            domains.append((item, try copies(parameter, at: at)))
            arguments.append(.local(item, parameter.type, at: at))
        }
        return try built(at) { () throws(Expr.Malformed) -> [Stmt] in
            var checks: [Stmt] = []
            for step in process.steps {
                let enabled = Expr.enabled(ActionID(step), arguments, at: at)
                var blocked = try Expr.apply(.not, [enabled], at: at)
                for (item, values) in domains.reversed() {
                    blocked = try .quantified(.allSatisfy, item, over: values, body: blocked, at: at)
                }
                checks.append(.when(blocked, at))
            }
            return checks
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
            func read(_ local: Int) throws(Refusal) -> Expr {
                let whole = kept(local).value
                return try built(at) { () throws(Expr.Malformed) -> Expr in
                    let held = shape.family == nil ? whole : try .apply(.dictValue, [whole, here], at: at)
                    return shape.ranges.indices.contains(local) ? held : try .apply(.optionalUnwrap, [held], at: at)
                }
            }
            func write(_ local: Int, _ value: Expr) throws(Refusal) -> Stmt {
                let (field, whole) = kept(local)
                return .assign(field, try built(at) { () throws(Expr.Malformed) -> Expr in
                    shape.family == nil ? value : try .apply(.dictSetting, [whole, here, value], at: at)
                }, at)
            }
            func store(_ value: Expr) throws(Refusal) -> [Stmt] {
                guard let local = site.local, let conditional = site.kept?.conditional else { return [] }
                let held = try built(at) { () throws(Expr.Malformed) -> Expr in
                    conditional ? value : try .apply(.optionalSome, [value], at: at)
                }
                return [try write(local, held)]
            }
            func move(_ next: Next) throws(Refusal) -> [Stmt] {
                switch next {
                case .test(let name, let source, let yes, let no):
                    guard let index = shape.locals.firstIndex(where: { $0.name == name && $0.visible.contains(source.utf8.lowerBound) }),
                        shape.locals[index].wrapped == .bool else {
                        throw Refusal(message: "Test a Bool kept by this process.", span: source)
                    }
                    return try [.branch(read(index), then: move(yes), else: move(no), source)]
                case .enter(let index, let body):
                    return try [write(index, .int(shape.ranges[index].lower, at: at))] + move(body)
                case .advance(let index):
                    let range = shape.ranges[index]
                    let current = try read(index)
                    let more = try built(at) { () throws(Expr.Malformed) in
                        try Expr.apply(.intLess, [current, .int(range.last, at: at)], at: at)
                    }
                    let increment = try built(at) { () throws(Expr.Malformed) in
                        try Expr.apply(.intAdd, [current, .int(1, at: at)], at: at)
                    }
                    return try [.branch(more, then: [write(index, increment)] + move(range.body), else: move(range.after), at)]
                case .site(let target):
                    return [.assign(position, try built(at) { () throws(Expr.Malformed) in try placed(target) }, at)]
                case .finished, .loop:
                    return [.assign(position, try built(at) { () throws(Expr.Malformed) in try placed(shape.sites.count) }, at)]
                }
            }
            /// What one way out of the step does to the kept values and the position.
            func leave(_ outcome: Outcome) throws(Refusal) -> [Stmt] {
                guard case .advance(let value) = outcome else { return [] }
                let stored = try value.map { value throws(Refusal) in try store(value) } ?? []
                switch (site.exit, value) {
                case (.plain(let next), _): return stored + (try move(next))
                case (.decision(let yes, let no), let value?):
                    if site.kept?.conditional == true {
                        // Optional binding succeeds exactly when the step gives a value.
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
                result += try bind(site, shape.locals, read, statements.helpers, &inner)
                result += try inner.called(with: [:]) { (stepScope: inout Scope) throws(Refusal) -> [Stmt] in
                    try stepBody(Array(code.statements), result: site.result, statements, &stepScope, leave)
                }
                return result
            }
            if let late = StmtReader.lateWhen(in: body) { throw late }
            let fairness = step.attributes.has(Vocabulary.unfair) ? .none : shape.fairness
            actions.append(.init(name: Name(step.name.text, tla: try ModelReader.rename(step.attributes, expressions)),
                parameters: family, fairness: fairness, body: reset + body, span: at))
        }
        return actions
    }

    /// All the arguments of a call are read in the caller's scope, before
    /// any parameter of the callee can shadow a name in a later argument.
    private func bind(
        _ site: Site, _ locals: [Local], _ read: (Int) throws(Refusal) -> Expr,
        _ helpers: [HelperFacts], _ scope: inout Scope
    ) throws(Refusal) -> [Stmt] {
        var bound: [Stmt] = []
        var passed: [String: Expr]?
        for (index, arguments) in site.calls.enumerated() {
            let isStep = index == site.calls.count - 1
            let values = try scope.called(with: passed) { (caller: inout Scope) throws(Refusal) -> [Expr] in
                let references = arguments.flatMap { $0.actual.expression.tokens(viewMode: .sourceAccurate) }.filter { token in
                    guard let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return false }
                    return reference.parent?.as(MemberAccessExprSyntax.self)?.declName.id != reference.id
                }
                for (id, local) in locals.enumerated() {
                    guard references.contains(where: {
                        $0.text == local.name && local.visible.contains($0.positionAfterSkippingLeadingTrivia.utf8Offset)
                    }) else { continue }
                    bound.append(.local(caller.bind(local.name, local.wrapped, at: local.span), try read(id), local.span))
                }
                var values: [Expr] = []
                for argument in arguments {
                    let value = try expressions.read(argument.actual.expression, &caller, expecting: argument.type)
                    guard value.type == argument.type else {
                        throw expressions.refuse(argument.actual, "This is \(value.type), not \(argument.type).")
                    }
                    // A procedure may span several steps. Re-reading a changing
                    // field or delaying a trap would change what the caller passed.
                    if !isStep && !stable(value, helpers) {
                        throw expressions.refuse(argument.actual, "Pass a value kept by the process to a procedure. "
                            + "Read changing state or check a value that can fail in a step first.")
                    }
                    values.append(value)
                }
                return values
            }
            passed = [:]
            for (argument, value) in zip(arguments, values) {
                if isStep {
                    let id = scope.bind(argument.name, argument.type, at: expressions.span(argument.parameter))
                    bound.append(.local(id, value, expressions.span(argument.actual)))
                } else {
                    passed?[argument.name] = value
                }
            }
        }
        return bound
    }

    private func stable(_ value: Expr, _ helpers: [HelperFacts]) -> Bool {
        !value.canTrapItself && value.readFields.isEmpty && value.calledHelpers.allSatisfy { index in
            helpers.indices.contains(index) && helpers[index].reads.isEmpty && !helpers[index].canTrap
        }
    }

    func arguments(_ function: FunctionDeclSyntax, _ call: FunctionCallExprSyntax) throws(Refusal) -> [Argument] {
        let parameters = function.signature.parameterClause.parameters
        guard parameters.count == call.arguments.count else {
            throw expressions.refuse(call, "Pass one value for each parameter of `\(function.name.text)`.")
        }
        var result: [Argument] = []
        for (parameter, argument) in zip(parameters, call.arguments) {
            let label = parameter.firstName.text == "_" ? nil : parameter.firstName.text
            guard argument.label?.text == label else { throw expressions.refuse(argument, "The label here is `\(label ?? "_")`.") }
            let name = (parameter.secondName ?? parameter.firstName).text
            let type = try TypeReader(expressions: expressions).read(parameter.type)
            result.append(Argument(name: name, type: type, parameter: parameter, actual: argument))
        }
        return result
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
        _ leave: (Outcome) throws(Refusal) -> [Stmt], continuing continuation: [Stmt]? = nil
    ) throws(Refusal) -> [Stmt] {
        // `{ value }`: a step that gives a value with one expression returns it, as in Swift.
        if continuation == nil, result.given != nil, items.count == 1, let only = items.first?.item.as(ExprSyntax.self),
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
                    try stepBody(rest, result: result, statements, &inner, leave, continuing: continuation)
                }
                return read + [.branch(test, then: then, else: otherwise, expressions.span(guarded))]
            }
            var expression = item.item.as(ExprSyntax.self)
            if let wrapped = item.item.as(ExpressionStmtSyntax.self) { expression = wrapped.expression }
            if let branch = expression?.as(IfExprSyntax.self),
                branch.tokens(viewMode: .sourceAccurate).contains(where: { $0.tokenKind == .keyword(.return) }) {
                let test = try condition(branch.conditions, &scope)
                // Resolve the continuation outside either arm. A let in one arm may
                // shadow a field, but its name ends at the closing brace.
                let after = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt]? in
                    if rest.isEmpty { return continuation }
                    return try stepBody(rest, result: result, statements, &inner, leave, continuing: continuation)
                }
                let then = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                    try stepBody(Array(branch.body.statements), result: result, statements, &inner, leave, continuing: after)
                }
                let otherwise: [CodeBlockItemSyntax]
                switch branch.elseBody {
                case .none: otherwise = []
                case .codeBlock(let block): otherwise = Array(block.statements)
                case .ifExpr(let chained): otherwise = [CodeBlockItemSyntax(item: .expr(ExprSyntax(chained)))]
                }
                let other = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                    try stepBody(otherwise, result: result, statements, &inner, leave, continuing: after)
                }
                return read + [.branch(test, then: then, else: other, expressions.span(branch))]
            }
            read += try statements.statement(item, &scope)
        }
        if let continuation { return read + continuation }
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
    var ranges: [ProcessReader.Iteration] = []
    var awaited: Set<String> = []
    /// Where `return` goes: the end of the process, or after the procedure being read.
    var returnTo: ProcessReader.Next? = .finished
    var returning: (kept: ProcessReader.Kept?, exit: ProcessReader.Exit, type: ModelType)?
    /// Each active procedure introduces a fresh set of parameters.
    var calls: [[ProcessReader.Argument]] = []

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

    /// A test of a kept value takes no turn. A path back to a loop through tests
    /// alone would spin forever before either the checker or Swift could run a step.
    private func reachesLoop(_ index: Int, from next: ProcessReader.Next) -> Bool {
        switch resolve(next) {
        case .loop(let target): target == index
        case .test(_, _, let yes, let no): reachesLoop(index, from: yes) || reachesLoop(index, from: no)
        case .advance(let range): reachesLoop(index, from: ranges[range].after)
        case .enter(_, let body): reachesLoop(index, from: body)
        case .site, .finished: false
        }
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
            if let returning, let value = returned.expression {
                return try wait(value, kept: returning.kept, exit: returning.exit, expecting: returning.type)
            }
            guard let returnTo, returned.expression == nil else {
                throw expressions.refuse(returned, "Return a value only in a procedure that gives a value.")
            }
            return returnTo
        }
        if let loop = item.item.as(ForStmtSyntax.self) {
            var scope = Scope()
            for constant in reader.constants { scope.declare(constant: constant.name.swift, constant.type) }
            let bounds = try expressions.read(loop.sequence, &scope)
            func integer(_ value: Expr) -> Int? {
                switch value.kind {
                case .int(let literal): return literal
                case .constant(let id): return integer(reader.constants[id.index].value)
                case .apply(.intNegate, let args):
                    guard let n = integer(args[0]), n != Int.min else { return nil }
                    return -n
                default: return nil
                }
            }
            guard loop.tryKeyword == nil, loop.awaitKeyword == nil, loop.caseKeyword == nil, loop.whereClause == nil,
                let name = loop.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                case .apply(let op, let limits) = bounds.kind, op == .closedRange || op == .halfOpenRange,
                let lower = integer(limits[0]), let upper = integer(limits[1])
            else { throw expressions.refuse(loop, "Use an ordered range with constant integer bounds such as `for i in 0..<3`.") }
            guard lower <= upper else { throw expressions.refuse(loop.sequence, "A range starts at or below its upper bound.") }
            guard !ranges.contains(where: { $0.name == name.text }) else {
                throw expressions.refuse(name, "Give each loop variable in a process its own name.")
            }
            let index = ranges.count
            let empty = op == .halfOpenRange && lower == upper
            ranges.append(.init(name: name.text, lower: lower, last: op == .closedRange || empty ? upper : upper - 1,
                span: expressions.span(name), visible: expressions.span(loop.body).utf8, body: .finished, after: next))
            let body = try sequence(Array(loop.body.statements), then: .advance(index), breakTo: next)
            guard case .site = body.first else {
                throw expressions.refuse(loop.forKeyword, "Each iteration of a process loop must await a step.")
            }
            ranges[index].body = body
            return empty ? next : .enter(index, body)
        }
        if let loop = item.item.as(WhileStmtSyntax.self) {
            let index = loops.count
            loops.append(nil)
            let body = try sequence(Array(loop.body.statements), then: .loop(index), breakTo: next)
            let entry: ProcessReader.Next
            if loop.conditions.count == 1, case .expression(let test)? = loop.conditions.first?.condition,
                test.as(BooleanLiteralExprSyntax.self)?.literal.tokenKind == .keyword(.true) {
                guard case .site = resolve(body).first else {
                    throw expressions.refuse(loop.whileKeyword, "A loop in a process awaits a `@Step`; otherwise it never gives way.")
                }
                entry = body
            } else {
                entry = try condition(loop.conditions, yes: body, no: next)
            }
            if reachesLoop(index, from: entry) {
                throw expressions.refuse(loop.whileKeyword, "Each path back to a process loop must await a step.")
            }
            loops[index] = entry
            return entry
        }
        if let guarded = item.item.as(GuardStmtSyntax.self) {
            let otherwise = try sequence(Array(guarded.body.statements), then: next, breakTo: breakTo)
            return try condition(guarded.conditions, yes: next, no: otherwise)
        }
        if let declaration = item.item.as(VariableDeclSyntax.self) {
            guard declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.bindings.count == 1,
                let binding = declaration.bindings.first, let name = binding.pattern.as(IdentifierPatternSyntax.self),
                let source = binding.initializer?.value
            else { throw expressions.refuse(declaration, "A process keeps a value from a step: `let name = try await step()`.") }
            let kept = ProcessReader.Kept(name: name.identifier.text, conditional: false, node: Syntax(name))
            return try wait(source, kept: kept, exit: .plain(next))
        }
        var expression = item.item.as(ExprSyntax.self)
        if let wrapped = item.item.as(ExpressionStmtSyntax.self) { expression = wrapped.expression }
        guard let expression else { throw expressions.refuse(item, "This kind of statement is not in a process yet.") }
        if let branch = expression.as(IfExprSyntax.self) { return try self.branch(branch, then: next, breakTo: breakTo) }
        return try wait(expression, exit: .plain(next))
    }

    private mutating func condition(
        _ conditions: ConditionElementListSyntax, yes: ProcessReader.Next, no: ProcessReader.Next
    ) throws(Refusal) -> ProcessReader.Next {
        let exit = ProcessReader.Exit.decision(onTrue: yes, onFalse: no)
        if conditions.count == 1, let only = conditions.first {
            switch only.condition {
            case .expression(let test):
                if let name = test.as(DeclReferenceExprSyntax.self)?.baseName {
                    return .test(name.text, expressions.span(name), yes, no)
                }
                return try wait(test, exit: exit)
            case .optionalBinding(let binding):
                if binding.bindingSpecifier.tokenKind == .keyword(.let), let name = binding.pattern.as(IdentifierPatternSyntax.self),
                    let source = binding.initializer?.value {
                    let kept = ProcessReader.Kept(name: name.identifier.text, conditional: true, node: Syntax(binding))
                    return try wait(source, kept: kept, exit: exit)
                }
            default: break
            }
        }
        throw expressions.refuse(conditions, "Test one awaited Bool or bind one optional with `let value = try await step()`.")
    }

    private mutating func branch(
        _ node: IfExprSyntax, then next: ProcessReader.Next, breakTo: ProcessReader.Next?
    ) throws(Refusal) -> ProcessReader.Next {
        let yes = try sequence(Array(node.body.statements), then: next, breakTo: breakTo)
        var no = next
        switch node.elseBody {
        case .none: break
        case .codeBlock(let block): no = try sequence(Array(block.statements), then: next, breakTo: breakTo)
        case .ifExpr(let chained): no = try branch(chained, then: next, breakTo: breakTo)
        }
        return try condition(node.conditions, yes: yes, no: no)
    }

    /// The last await of a returning procedure gives its value directly to the caller. It
    /// makes no extra turn. Earlier awaits run before it, including on each loop iteration.
    private mutating func procedure(
        _ procedure: FunctionDeclSyntax, _ call: FunctionCallExprSyntax, kept: ProcessReader.Kept?, exit: ProcessReader.Exit
    ) throws(Refusal) -> ProcessReader.Next {
        let name = procedure.name.text
        guard let body = procedure.body else { throw expressions.refuse(procedure.name, "A procedure has a body.") }
        let saved = (returnTo, returning)
        calls.append(try reader.arguments(procedure, call))
        defer {
            (returnTo, returning) = saved
            calls.removeLast()
        }
        returning = nil
        if let type = procedure.signature.returnClause?.type {
            returnTo = nil
            returning = (kept, exit, try TypeReader(expressions: expressions).read(type))
            return try returningBody(body)
        }
        guard kept == nil, case .plain(let next) = exit else {
            throw expressions.refuse(call, "The procedure `\(name)` returns nothing. Await it on its own line.")
        }
        returnTo = next
        return try sequence(Array(body.statements), then: next, breakTo: nil)
    }

    /// Every path must end in an await. No path may fall through to the caller with a stale value.
    private mutating func returningBody(_ body: CodeBlockSyntax) throws(Refusal) -> ProcessReader.Next {
        var items = Array(body.statements)
        let last = items.popLast()
        let expression = last?.item.as(ExpressionStmtSyntax.self)?.expression ?? last?.item.as(ExprSyntax.self)
        let end: ProcessReader.Next
        if let branch = expression?.as(IfExprSyntax.self), case .codeBlock(let other)? = branch.elseBody {
            let yes = try returningBody(branch.body)
            let no = try returningBody(other)
            end = try condition(branch.conditions, yes: yes, no: no)
        } else if let returning, let value = last?.item.as(ReturnStmtSyntax.self)?.expression ?? (items.isEmpty ? expression : nil),
                  awaitedCall(value) != nil {
            end = try wait(value, kept: returning.kept, exit: returning.exit, expecting: returning.type)
        } else {
            throw expressions.refuse(body, "End a procedure that gives a value with `return try await step()`.")
        }
        return try sequence(items, then: end, breakTo: nil)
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

    private mutating func wait(
        _ expression: ExprSyntax, kept: ProcessReader.Kept? = nil, exit: ProcessReader.Exit, expecting expected: ModelType? = nil
    ) throws(Refusal) -> ProcessReader.Next {
        guard let call = awaitedCall(expression), let callee = call.calledExpression.as(DeclReferenceExprSyntax.self)
        else { throw expressions.refuse(expression, "A process awaits its steps: `try await step()`. Other statements are not in a process yet.") }
        let name = callee.baseName.text
        guard awaited.insert(name).inserted else {
            throw expressions.refuse(call, "`\(name)` is awaited in one place in the process.")
        }
        if let procedure = procedures[name] {
            if let expected {
                guard let type = procedure.signature.returnClause?.type, try TypeReader(expressions: expressions).read(type) == expected else {
                    throw expressions.refuse(call, "This procedure must give \(expected).")
                }
            }
            return try self.procedure(procedure, call, kept: kept, exit: exit)
        }
        guard let step = steps[name] else {
            throw expressions.refuse(callee, "`\(name)` is not a `@Step` of this model; a process awaits only its steps.")
        }
        let result = try reader.result(of: step)
        if let expected, result.given != expected {
            throw expressions.refuse(call, "This procedure must give \(expected).")
        }
        if let kept {
            guard let given = result.given, kept.conditional == given.isOptional else {
                throw expressions.refuse(call, kept.conditional
                    ? "The process binds `\(name)` in a condition, so it returns an optional."
                    : "The process keeps what `\(name)` returns, so it returns a value that is not optional.")
            }
        } else if case .decision = exit {
            guard result.given == .bool else {
                throw expressions.refuse(call, "The process tests what `\(name)` returns, so it returns `Bool` or `Progress<Bool>`.")
            }
        } else if result.given != nil {
            throw expressions.refuse(call, "`\(name)` returns a value: keep it with `let`, or test a Bool with `if`, `while` or `guard`.")
        }
        let arguments = try reader.arguments(step, call)
        sites.append(.init(step: step, result: result, kept: kept, calls: calls + [arguments], exit: exit))
        return .site(sites.count - 1)
    }
}
