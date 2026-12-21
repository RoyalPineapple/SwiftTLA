import SwiftSyntax
import SwiftTLACheckedModel
import TLAPlusParser

extension Gate {
    /// Native control locations and exported steps both need unique names for
    /// labels reused in different procedures. Reserve authored names first.
    package static func formalLocations(_ labels: [String]) -> [String] {
        let counts = Dictionary(grouping: labels, by: { $0 }).mapValues(\.count)
        var used = Set(labels)
        return labels.enumerated().map { index, source in
            guard counts[source, default: 0] > 1 || !source.isValidTLAPlusIdentifier(for: .variableName) else { return source }
            var name = "__pcal_location_\(index)"
            while !used.insert(name).inserted { name += "_" }
            return name
        }
    }
}

/// A model's `@Process` and the `@Step` methods it awaits, to a position field and one action
/// per step.
///
/// Each `try await step()` in the process is a place where the process waits. The position
/// field says which one. A step's action is possible only while the process waits for it, and
/// moves the position to where the process waits next, as the process body says.
struct ProcessReader {
    let expressions: ExprReader
    let constants: [Model.Constant]
    let declaration: StructDeclSyntax

    typealias Next = Gate.ProcessNext
    typealias Exit = Gate.ProcessExit
    typealias Kept = Gate.ProcessBinding

    struct Iteration {
        let name: String, lower: Int, last: Int, span: SourceSpan, visible: Range<Int>
        var body: Next, after: Next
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

    struct Argument {
        let name: String
        let type: ModelType
        let parameter: FunctionParameterSyntax
        let actual: LabeledExprSyntax
        let references: [TokenSyntax]
    }

    /// The arguments of each enclosing procedure call, outermost first,
    /// followed by those of this step. Each list has a separate Swift scope.
    struct Site {
        let step: FunctionDeclSyntax, result: Result, kept: Kept?
        let calls: [[Argument]]
        var frame: (procedure: String, next: Next)?
        var exit: Exit
        var absent: Next?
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
        let labels: [Name]
        let entry: Int?
        let positions: ModelType.Enumeration
        /// Kept in the fields right after `position`, in this order.
        let locals: [Local]
        let ranges: [Iteration]
    }

    /// Reads the order of the steps. `family` is the process's parameter, read by the caller.
    func shape(
        _ process: FunctionDeclSyntax, family: Model.Parameter?, steps: [String: FunctionDeclSyntax],
        procedures: [String: FunctionDeclSyntax], name: Name, state: Scope
    ) throws(Refusal) -> Shape {
        let body: CodeBlockSyntax, strong: Bool
        do { (body, strong) = try Gate.processHeader(process) } catch {
            throw expressions.refuse(error.source, error.message)
        }
        if let mark = process.attributes.unknown(besides: [Vocabulary.process, Vocabulary.fair, Vocabulary.rename]).first {
            throw expressions.refuse(mark, "`@\(mark.attributeName.trimmedDescription)` on a process is not accepted by the new reader yet.")
        }
        let fairness: Model.Fairness = family == nil ? (strong ? .strong : .weak) : (strong ? .strongEach : .weakEach)

        var flow = ProcessControl(reader: self, steps: steps, procedures: procedures)
        let entry = try flow.sequence(Array(body.statements), then: .finished, breakTo: nil)
        let idle = (Array(steps.values) + Array(procedures.values)).filter { !flow.awaited.contains($0.name.text) }
        if let first = idle.min(by: { $0.positionAfterSkippingLeadingTrivia < $1.positionAfterSkippingLeadingTrivia }) {
            throw expressions.refuse(first.name, "The process never awaits `\(first.name.text)`, so it never runs.")
        }
        // The backwards read visits the else arm first, including inside a
        // procedure. Reversing it puts both arms before the step they rejoin.
        // An empty leading range can skip the first written await.
        var order = Array(flow.sites.indices.reversed())
        if case .site(let first) = flow.resolve(entry).first, order.first != first {
            order.removeAll { $0 == first }
            order.insert(first, at: 0)
        }
        var renumbered: [Int: Int] = [:]
        for (new, old) in order.enumerated() { renumbered[old] = new }
        func moved(_ next: Next) -> Next {
            switch flow.resolve(next) {
            case .test(let name, let yes, let no): .test(name, moved(yes), moved(no))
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
                guard family?.name.swift != kept.name else {
                    throw expressions.refuse(kept.identifier, "A process result cannot shadow its process identifier.")
                }
                guard !locals.contains(where: { $0.name == kept.name }) else {
                    throw expressions.refuse(kept.node, "`\(kept.name)` is kept once in a process; give the other value another name.")
                }
                bindings[kept.node.id] = locals.count
                site.local = locals.count
                locals.append(.init(name: kept.name, wrapped: wrapped, span: expressions.span(kept.node),
                    visible: kept.visible))
            }
            if let frame = site.frame { site.frame = (frame.procedure, moved(frame.next)) }
            switch site.exit {
            case .plain(let next): site.exit = .plain(moved(next))
            case .decision(let yes, let no): site.exit = .decision(onTrue: moved(yes), onFalse: moved(no))
            }
            sites.append(site)
        }
        for local in locals where local.name == "position" || state.field(local.name) != nil {
            throw Refusal(message: "`\(local.name)` is a property already; give the kept value another name.", span: local.span)
        }
        consumeImmediateDecisions(&sites, locals: &locals, ranges: ranges)
        let first: Int?
        switch moved(entry).first {
        case .site(let index): first = index
        case .finished where !ranges.isEmpty && !sites.isEmpty: first = nil
        default: throw expressions.refuse(process.name, "A process awaits at least one `@Step`.")
        }
        // A call at entry has no caller turn to push a frame. Ranges and
        // returning procedures already carry their own continuation storage.
        // Inline those calls consistently for the snapshot and action labels.
        if first.flatMap({ sites[$0].frame }) != nil || !ranges.isEmpty ||
            procedures.values.contains(where: { $0.signature.returnClause != nil }) {
            for index in sites.indices { sites[index].frame = nil }
        } else if !procedures.isEmpty {
            try checkFrames(sites, procedures: procedures)
        }
        let labels = try sites.map { site throws(Refusal) in
            Name(site.step.name.text, tla: try ModelReader.rename(site.step.attributes, expressions))
        }
        let casesBySite = try positionLabels(labels, sites: sites, procedures: procedures)
        var cases = zip(labels, casesBySite).map { ModelType.Enumeration.Case(name: $0.swift, text: $1) }
        cases.append(.init(name: "finished", text: Gate.finishedLabel(among: cases.map(\.text))))
        return Shape(process: process, name: name, family: family, fairness: fairness, sites: sites, labels: labels, entry: first,
            positions: .init(name: "Position", cases: cases), locals: locals, ranges: ranges)
    }

    /// `if let b = await decide() { if b ... }` has three exits from
    /// one turn. No state carries b unless another test or argument reads it.
    private func consumeImmediateDecisions(_ sites: inout [Site], locals: inout [Local], ranges: [Iteration]) {
        guard locals.contains(where: { $0.wrapped == .bool }) else { return }
        var reads: [String: Int] = [:]
        func count(_ next: Next) {
            switch next {
            case .test(let name, let yes, let no):
                reads[name.text, default: 0] += 1
                count(yes)
                count(no)
            case .enter(_, let body): count(body)
            case .site, .advance, .finished, .loop: break
            }
        }
        for range in ranges {
            count(range.body)
            count(range.after)
        }
        for site in sites {
            for name in site.calls.flatMap({ $0 }).flatMap(\.references) { reads[name.text, default: 0] += 1 }
            switch site.exit {
            case .plain(let next): count(next)
            case .decision(let yes, let no): count(yes); count(no)
            }
        }
        var immediate: Set<Int> = []
        for index in sites.indices {
            guard let local = sites[index].local, sites[index].kept?.conditional == true,
                  locals[local].wrapped == .bool,
                  case .decision(.test(let name, let yes, let no), let absent) = sites[index].exit,
                  name.text == locals[local].name, reads[name.text] == 1,
                  locals[local].visible.contains(name.positionAfterSkippingLeadingTrivia.utf8Offset) else { continue }
            sites[index].exit = .decision(onTrue: yes, onFalse: no)
            sites[index].absent = absent
            immediate.insert(local)
        }
        guard !immediate.isEmpty else { return }
        let retained = locals.indices.filter { !immediate.contains($0) }
        for index in sites.indices {
            sites[index].local = sites[index].local.flatMap { retained.firstIndex(of: $0) }
        }
        locals = retained.map { locals[$0] }
    }

    /// Native layouts number the process's own steps first, then each procedure in
    /// declaration order. The plan interleaves them in the order they execute.
    private func positionLabels(
        _ labels: [Name], sites: [Site], procedures: [String: FunctionDeclSyntax]
    ) throws(Refusal) -> [String] {
        var result = labels.map { $0.tla ?? $0.swift }
        let owners = procedures.values.sorted { $0.position < $1.position }.map { $0.name.text }
        let groups = Dictionary(grouping: sites.indices, by: { sites[$0].frame?.procedure })
        let order = (groups[nil] ?? []) + owners.flatMap { groups[$0] ?? [] }
        for indices in groups.values {
            var used: Set<String> = []
            for index in indices where !used.insert(result[index]).inserted {
                throw expressions.refuse(sites[index].step.name, "Each step in the same procedure needs a distinct formal label.")
            }
        }
        let names = Gate.formalLocations(order.map { result[$0] })
        for (index, label) in zip(order, names) { result[index] = label }
        return result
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

    /// Each saved procedure needs its own turn and its own parameter slots.
    /// The numbered slots start at zero, even in a nested procedure.
    private func checkFrames(_ sites: [Site], procedures: [String: FunctionDeclSyntax]) throws(Refusal) {
        let owners = Set(sites.compactMap { $0.frame?.procedure })
        var hasParameters = false
        for procedure in procedures.values.sorted(by: { $0.position < $1.position }) {
            guard owners.contains(procedure.name.text) else {
                throw expressions.refuse(procedure.name, "A stored procedure needs a step of its own to save its return position.")
            }
            guard !procedure.signature.parameterClause.parameters.isEmpty else { continue }
            guard !hasParameters else {
                throw expressions.refuse(procedure.name, "Two procedures name the parameter slot 'parameter0'.")
            }
            hasParameters = true
        }
    }

    /// A frame saves the next physical turn in the caller. A join after
    /// another branch must not silently return into that branch instead.
    private func checkCall(from index: Int, to target: Int, in sites: [Site]) throws(Refusal) {
        let caller = sites[index].frame
        guard caller?.next != .site(target), let callee = sites[target].frame,
              caller?.procedure != callee.procedure else { return }
        let resume = sites.indices.first { $0 > index && sites[$0].frame?.procedure == caller?.procedure }
        guard callee.next == (resume.map(Next.site) ?? .finished) else {
            throw expressions.refuse(sites[index].step.name, "A procedure call must return to the next awaited step in source order.")
        }
        guard caller == nil || resume != nil else {
            throw expressions.refuse(sites[index].step.name,
                "A procedure needs a step after its call to '\(callee.procedure)' to return to.")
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

    /// The attached macro may not know a sibling used in a claim. Even in
    /// that case a reference to .finished needs a real terminal location.
    private func canOmitPosition(_ shape: Shape, turns: [Model.Process.Plan.Turn]) -> Bool {
        guard shape.family == nil, shape.entry == 0, shape.sites.count == 1,
              shape.sites[0].exit == .plain(.site(0)), turns[0].bindings.isEmpty else { return false }
        return !declaration.tokens(viewMode: .sourceAccurate).contains { token in
            guard token.text == "finished", let member = token.parent?.parent?.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.id == token.id else { return false }
            return member.base == nil || member.base?.trimmedDescription == "Position"
        }
    }

    /// One action for each step: possible where the process waits for it, it runs the step's
    /// body with its parameters bound to the arguments the process passed, then moves on. The
    /// kept values are the fields right after `position`.
    func actions(
        _ shape: Shape, position: FieldID, statements: StmtReader, reset: [Stmt], _ scope: inout Scope
    ) throws(Refusal) -> (Swift.Result<[Model.Action], Refusal>, Model.Process.Plan) {
        var actions: [Model.Action] = []
        var bodyIssue: Refusal?
        var turns: [Model.Process.Plan.Turn] = []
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
                case .test(let name, let yes, let no):
                    let source = expressions.span(name)
                    guard let index = shape.locals.firstIndex(where: { $0.name == name.text && $0.visible.contains(source.utf8.lowerBound) }),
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
                    try checkCall(from: index, to: target, in: shape.sites)
                    return [.assign(position, try built(at) { () throws(Expr.Malformed) in try placed(target) }, at)]
                case .finished, .loop:
                    return [.assign(position, try built(at) { () throws(Expr.Malformed) in try placed(shape.sites.count) }, at)]
                }
            }
            let completed: [Stmt], otherwise: [Stmt]?
            switch site.exit {
            case .plain(let next):
                completed = try move(next)
                otherwise = nil
            case .decision(let yes, let no):
                completed = try move(yes)
                otherwise = try move(no)
            }
            let absent = try site.absent.map { next throws(Refusal) in try move(next) }
            var invalidDecision: SourceSpan?
            func leave(_ outcome: Outcome) throws(Refusal) -> [Stmt] {
                guard case .advance(let value) = outcome else { return [] }
                let stored = try value.map { value throws(Refusal) in try store(value) } ?? []
                guard let otherwise else { return stored + completed }
                guard let value else {
                    throw expressions.refuse(step.name, "The process tests what this step returns, so it returns a value.")
                }
                if let absent {
                    if case .none = value.kind { return absent }
                    if case .apply(.optionalSome, let payload) = value.kind {
                        return [.branch(payload[0], then: completed, else: otherwise, value.span)]
                    }
                    if case .conditional(let test, let yes, let no) = value.kind {
                        return try [.branch(test, then: leave(.advance(yes)), else: leave(.advance(no)), value.span)]
                    }
                    // Swift promotes a Bool to some(Bool). A lookup already
                    // returning Bool? must not acquire that promotion.
                    invalidDecision = value.span
                    return []
                }
                if site.kept?.conditional == true {
                    if case .none = value.kind { return stored + otherwise }
                    let given = try built(at) { () throws(Expr.Malformed) -> Expr in
                        try .apply(.not, [try .apply(.optionalIsNil, [value], at: at)], at: at)
                    }
                    return stored + [.branch(given, then: completed, else: otherwise, value.span)]
                }
                if case .bool(let known) = value.kind { return known ? completed : otherwise }
                return [.branch(value, then: completed, else: otherwise, value.span)]
            }
            var bindings: [Stmt] = []
            var frame: Model.Process.Plan.Frame?
            let body = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt]? in
                let waiting = try built(at) { () throws(Expr.Malformed) -> Expr in
                    let now = shape.family == nil ? held : try .apply(.dictValue, [held, here], at: at)
                    return try .apply(.equal, [now, .enumCase(shape.positions, index, at: at)], at: at)
                }
                var result: [Stmt] = [.when(waiting, at)]
                (bindings, frame) = try bind(site, shape.locals, read, statements.helpers, &inner)
                result += bindings
                // A step may refer to a linked library unavailable to an attached
                // macro. Finish checking the call sites, but fail the whole action list.
                guard bodyIssue == nil || absent != nil else { return nil }
                do throws(Refusal) {
                    result += try inner.called(with: [:]) { (stepScope: inout Scope) throws(Refusal) -> [Stmt] in
                        try stepBody(Array(code.statements), result: site.result, statements, &stepScope, leave)
                    }
                } catch {
                    if bodyIssue == nil { bodyIssue = error }
                    return nil
                }
                return result
            }
            // A missing library can leave a body unresolved. A known invalid
            // result instead invalidates the plan in both compilation contexts.
            if let invalidDecision {
                throw Refusal(message: "Return `nil`, a Boolean expression, or `.some(value)` from this process step.",
                    span: invalidDecision)
            }
            let label = shape.labels[index]
            let source = label.tla ?? label.swift
            let fairness = step.attributes.has(Vocabulary.unfair) ? .none : shape.fairness
            turns.append(.init(sourceLabel: source, fairness: fairness, frame: frame, bindings: bindings,
                result: site.local.map { kept($0).field }, conditional: site.kept?.conditional == true,
                completed: completed, otherwise: otherwise, absent: absent))
            guard let body else { continue }
            let position = shape.positions.cases[index].text
            actions.append(.init(name: position == source ? label : Name(label.swift, tla: position),
                parameters: family, fairness: fairness, body: reset + body, span: at))
        }
        let locals = shape.locals.enumerated().map { index, local in
            Model.Process.Plan.Local(field: FieldID(position.index + 1 + index), name: local.name, type: local.wrapped,
                start: shape.ranges.indices.contains(index) ? shape.ranges[index].lower : nil)
        }
        let plan = Model.Process.Plan(entry: shape.entry, canOmitPosition: canOmitPosition(shape, turns: turns),
            locals: locals, turns: turns)
        if let bodyIssue { return (.failure(bodyIssue), plan) }
        return (.success(actions), plan)
    }

    /// All the arguments of a call are read in the caller's scope, before
    /// any parameter of the callee can shadow a name in a later argument.
    private func bind(
        _ site: Site, _ locals: [Local], _ read: (Int) throws(Refusal) -> Expr,
        _ helpers: [HelperFacts], _ scope: inout Scope
    ) throws(Refusal) -> ([Stmt], Model.Process.Plan.Frame?) {
        var bound: [Stmt] = []
        var passed: [String: Expr]?
        var frame: Model.Process.Plan.Frame?
        for (index, arguments) in site.calls.enumerated() {
            let isStep = index == site.calls.count - 1
            let values = try scope.called(with: passed) { (caller: inout Scope) throws(Refusal) -> [Expr] in
                let references = arguments.flatMap(\.references)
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
            if index == site.calls.count - 2, let caller = site.frame {
                // A suspended call is recovered from the current turn and the
                // member taking it. Its arguments must be fixed by those facts.
                for (argument, value) in zip(arguments, values) {
                    guard [.bool, .int, .string].contains(value.type) else {
                        throw expressions.refuse(argument.parameter, "Use an Int, Bool or String procedure parameter without a domain.")
                    }
                    switch value.kind {
                    case .parameter, .int, .bool, .string: break
                    default:
                        throw expressions.refuse(argument.actual,
                            "Pass procedure '\(caller.procedure)' a literal, the process identifier or a parameter.")
                    }
                }
                let resume: Int? = if case .site(let target) = caller.next { target } else { nil }
                frame = .init(procedure: caller.procedure, arguments: values, resume: resume)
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
        return (bound, frame)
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
            if Gate.AwaitedCalls(in: argument.expression).foundAwait {
                throw expressions.refuse(argument, "Bind the awaited result before passing it to another step.")
            }
            let label = parameter.firstName.text == "_" ? nil : parameter.firstName.text
            guard argument.label?.text == label else { throw expressions.refuse(argument, "The label here is `\(label ?? "_")`.") }
            let name = (parameter.secondName ?? parameter.firstName).text
            let type = try TypeReader(expressions: expressions).read(parameter.type)
            let references = argument.expression.tokens(viewMode: .sourceAccurate).filter { token in
                guard let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return false }
                return reference.parent?.as(MemberAccessExprSyntax.self)?.declName.id != reference.id
            }
            result.append(Argument(name: name, type: type, parameter: parameter, actual: argument, references: references))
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
        if continuation == nil, result.given != nil, items.count == 1, let item = items.first?.item,
            let only = item.as(ExprSyntax.self) ?? item.as(ExpressionStmtSyntax.self)?.expression,
            !only.tokens(viewMode: .sourceAccurate).contains(where: { $0.tokenKind == .keyword(.return) }) {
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
            guard let result = Gate.ProgressReturn(value) else { throw expressions.refuse(value, form) }
            switch result {
            case .pending: return .stay
            case .completed(let payload):
                guard let type, let payload else {
                    guard type == nil, payload == nil else { throw expressions.refuse(value, form) }
                    return .advance(nil)
                }
                return .advance(try given(payload, type))
            }
        }
    }

    /// What a step returns, from its signature.
    func result(of step: FunctionDeclSyntax) throws(Refusal) -> Result {
        let result: Gate.StepResult
        do { result = try Gate.StepResult.read(step, in: declaration) } catch {
            throw expressions.refuse(error.source, error.message)
        }
        guard let payload = result.payload else { return .void }
        if result.kind == .progressUnit { return .progress(nil) }
        let type = try TypeReader(expressions: expressions).read(payload)
        return result.kind.mayPend ? .progress(type) : .value(type)
    }

    private func built<T>(_ at: SourceSpan, _ make: () throws(Expr.Malformed) -> T) throws(Refusal) -> T {
        do { return try make() } catch { throw Refusal(message: "The reader built a malformed process step: \(error.description).", span: at) }
    }
}

/// The process body read backwards: each statement is read knowing where the process goes
/// after it, so every await knows where it leads.
struct ProcessControl {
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
    var frame: (procedure: String, next: ProcessReader.Next)?

    init(reader: ProcessReader, steps: [String: FunctionDeclSyntax], procedures: [String: FunctionDeclSyntax]) {
        self.reader = reader
        self.steps = steps
        self.procedures = procedures
    }

    var expressions: ExprReader { reader.expressions }

    mutating func returnedPosition(_ returned: ReturnStmtSyntax) throws(Refusal) -> ProcessReader.Next {
        if let returning, let value = returned.expression {
            return try wait(value, kept: returning.kept, exit: returning.exit, expecting: returning.type)
        }
        guard let returnTo, returned.expression == nil else {
            throw expressions.refuse(returned, "Return a value only in a procedure that gives a value.")
        }
        return returnTo
    }

    mutating func orderedLoop(_ loop: ForStmtSyntax, then next: ProcessReader.Next) throws(Refusal) -> ProcessReader.Next {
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

    /// The last await of a returning procedure gives its value directly to the caller. It
    /// makes no extra turn. Earlier awaits run before it, including on each loop iteration.
    private mutating func procedure(
        _ procedure: FunctionDeclSyntax, _ call: FunctionCallExprSyntax, kept: ProcessReader.Kept?, exit: ProcessReader.Exit
    ) throws(Refusal) -> ProcessReader.Next {
        let name = procedure.name.text
        let body: CodeBlockSyntax
        do { body = try Gate.awaitedBody(procedure, as: .procedure) } catch {
            throw expressions.refuse(error.source, error.message)
        }
        let saved = (returnTo, returning, frame)
        calls.append(try reader.arguments(procedure, call))
        defer {
            (returnTo, returning, frame) = saved
            calls.removeLast()
        }
        returning = nil
        frame = nil
        if let type = procedure.signature.returnClause?.type {
            returnTo = nil
            returning = (kept, exit, try TypeReader(expressions: expressions).read(type))
            return try returningBody(body)
        }
        guard kept == nil, case .plain(let next) = exit else {
            throw expressions.refuse(call, "The procedure `\(name)` returns nothing. Await it on its own line.")
        }
        returnTo = next
        frame = (name, next)
        return try sequence(Array(body.statements), then: next, breakTo: nil)
    }

    /// Every path must end in an await. No path may fall through to the caller with a stale value.
    private mutating func returningBody(_ body: CodeBlockSyntax) throws(Refusal) -> ProcessReader.Next {
        var items = Array(body.statements)
        let last = items.popLast()
        let expression = last?.item.as(ExpressionStmtSyntax.self)?.expression ?? last?.item.as(ExprSyntax.self)
        let end: ProcessReader.Next
        if let branch = expression?.as(IfExprSyntax.self), case .codeBlock(let other)? = branch.elseBody {
            let no = try returningBody(other)
            let yes = try returningBody(branch.body)
            end = try condition(branch.conditions, yes: yes, no: no)
        } else if let returning, let value = last?.item.as(ReturnStmtSyntax.self)?.expression ?? (items.isEmpty ? expression : nil),
                  Gate.AwaitedCall(value) != nil {
            end = try wait(value, kept: returning.kept, exit: returning.exit, expecting: returning.type)
        } else {
            throw expressions.refuse(body, "End a procedure that gives a value with `return try await step()`.")
        }
        return try sequence(items, then: end, breakTo: nil)
    }

    mutating func wait(
        _ expression: ExprSyntax, kept: ProcessReader.Kept? = nil, exit: ProcessReader.Exit, expecting expected: ModelType? = nil
    ) throws(Refusal) -> ProcessReader.Next {
        guard let invocation = Gate.AwaitedCall(expression)
        else { throw expressions.refuse(expression, "A process awaits its steps: `try await step()`. Other statements are not in a process yet.") }
        let call = invocation.call
        let callee = invocation.reference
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
        sites.append(.init(step: step, result: result, kept: kept, calls: calls + [arguments], frame: frame, exit: exit))
        return .site(sites.count - 1)
    }
}
