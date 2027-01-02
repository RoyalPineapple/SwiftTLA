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
    let holding: Holding
    let declarationOnly: Bool
    /// The model has more than one process. Each then keeps its position, so none can leave it out.
    var several = false
    /// The service calls the processes await, each with the step the gate wrote for it.
    var serviceCalls: [SyntaxIdentifier: Gate.ServiceCall] = [:]

    typealias Next = Gate.ProcessNext
    typealias Exit = Gate.ProcessExit
    typealias Kept = Gate.ProcessBinding

    struct Iteration {
        let name: String, lower: Int, last: Int, span: SourceSpan, visible: Range<Int>
        var body: Next, after: Next
    }

    /// Swift needs the authored type spelling. The action reader needs the
    /// resolved payload, which is absent for Void and Progress<Void>.
    struct Result {
        let signature: Gate.StepResult
        let given: ModelType?
    }

    struct LinkedCall {
        var source: Gate.LinkedAwaitSyntax
        let action: Name
        let parameterTypes: [ModelType]?
        let returnType: ModelType
        var references: [TokenSyntax]
        var assignment: (field: FieldID, continuation: Next)?
    }

    struct Argument {
        let name: String
        let type: ModelType
        let parameter: FunctionParameterSyntax
        let actual: LabeledExprSyntax
        let references: [TokenSyntax]
    }

    struct Capture {
        let kept: Kept
        let type: ModelType
        let syntax: TypeSyntax
        let path: [Int]
        var local: Int?
    }

    /// The arguments of each enclosing procedure call, outermost first,
    /// followed by those of this step. Each list has a separate Swift scope.
    struct Site {
        var step: FunctionDeclSyntax
        var result: Result
        var kept: Kept?
        var calls: [[Argument]]
        var region: [CodeBlockItemSyntax]?
        var linked: LinkedCall?
        /// A service call: the step is the one the gate wrote for it.
        var service = false
        /// A request in a `do` whose `catch` reads the error: the step gives the pair (reply, error), and the process keeps
        /// the error here on the way into the `catch`.
        var caught: Kept?
        var caughtLocal: Int?
        /// An inferred synchronous region alone cannot yield a process loop.
        var suspends: Bool { region == nil || linked != nil }
        var captures: [Capture] = []
        var frame: (procedure: Name, next: Next)?
        var exit: Exit
        var absent: Next?
        /// Which of the process's kept values this site sets.
        var local: Int?
        /// The method the machine calls in place of the step, when the step's arguments are more than `passesAsIs` allows.
        var entry: Entry?
        /// `let path = try await paths.find(...)`, `paths` an `@Owned` member: the region is the call, and the process keeps
        /// the one output the member says, of this type.
        var answer: Answer?
    }

    struct Answer {
        let member: String
        /// `paths.find`, as errors name the call, and where the await is.
        let call: String
        let span: SourceSpan
        let type: ModelType
        let syntax: TypeSyntax
    }

    /// A value the process keeps between steps. It is a field of the state, `nil` until the step
    /// that gives it runs; a later step reads it only where Swift lets the process name it.
    struct Local {
        /// Step results are optional until given. A loop counter starts at its lower bound.
        let name: String, wrapped: ModelType, span: SourceSpan, visible: Range<Int>
        let typeSyntax: TypeSyntax
        let storage: String
    }

    /// The process read: its steps in reading order, each with where it goes next, and where
    /// the process starts.
    struct Shape {
        let process: FunctionDeclSyntax
        let name: Name
        let family: Model.Parameter?
        let population: Expr?
        let fairness: Model.Fairness
        let sites: [Site]
        let labels: [Name]
        let entry: Int?
        let positions: ModelType.Enumeration
        /// Kept in the fields right after `position`, in this order.
        let locals: [Local]
        let ranges: [Iteration]
        let waitingStorageName: String?
    }

    /// Reads the order of the steps. `family` is the process's parameter, read by the caller.
    func shape(
        _ process: FunctionDeclSyntax, body: CodeBlockSyntax, strong: Bool,
        family: Model.Parameter?, steps: [String: FunctionDeclSyntax],
        procedures: [String: FunctionDeclSyntax], name: Name, positionType: String = "Position",
        reserved: Set<String> = [], state: Scope
    ) throws(Refusal) -> Shape {
        let population = try family.map { parameter throws(Refusal) in try copies(parameter) }
        let fairness: Model.Fairness = family == nil ? (strong ? .strong : .weak) : (strong ? .strongEach : .weakEach)

        var flow = ProcessControl(reader: self, steps: steps, procedures: procedures, state: state)
        flow.taken = reserved
        flow.inFamily = family != nil
        let entry = try flow.sequence(Array(body.statements), then: .finished, breakTo: nil)
        try flow.closeRegions()
        let idle = (Array(steps.values) + Array(procedures.values)).filter { !flow.awaited.contains($0.name.text) }
        if let first = idle.min(by: { $0.positionAfterSkippingLeadingTrivia < $1.positionAfterSkippingLeadingTrivia }) {
            throw expressions.refuse(first.name, "The process never awaits `\(first.name.text)`, so it never runs.")
        }
        // The backwards read visits the else arm first, including inside a
        // procedure. Reversing it puts both arms before the step they rejoin.
        // An empty leading range can skip the first written await.
        let reachable = flow.reachable(from: entry)
        var order = flow.sites.indices.reversed().filter { reachable.contains($0) }
        if case .site(let first) = flow.resolve(entry).first, order.first != first {
            order.removeAll { $0 == first }
            order.insert(first, at: 0)
        }
        try captureLocals(in: &flow.sites, order: order, state: state)
        var renumbered: [Int: Int] = [:]
        for (new, old) in order.enumerated() { renumbered[old] = new }
        func moved(_ next: Next) throws(Refusal) -> Next {
            switch flow.resolve(next) {
            case .test(let name, let yes, let no): return .test(name, try moved(yes), try moved(no))
            case .site(let index):
                guard let new = renumbered[index] else {
                    throw expressions.refuse(process.name, "SwiftTLA lost a step of this process while reading it. Please report it.")
                }
                return .site(new)
            case .enter(let range, let body): return .enter(range, try moved(body))
            case .advance(let range): return .advance(range)
            case .finished, .loop: return .finished
            }
        }
        var sites: [Site] = []
        let ranges = try flow.ranges.map { range throws(Refusal) in
            Iteration(name: range.name, lower: range.lower, last: range.last, span: range.span, visible: range.visible,
                body: try moved(range.body), after: try moved(range.after))
        }
        var occupied = storageReservations(in: state).union(reserved)
        func allocateStorage(_ name: String) -> String {
            var storage = name
            while occupied.contains(storage) || occupied.contains("process_" + storage) || occupied.contains("process." + storage) {
                storage += "_captured"
            }
            occupied.formUnion([storage, "process_" + storage, "process." + storage])
            return storage
        }
        func requireFreeStateName(_ name: String, at span: SourceSpan) throws(Refusal) {
            if name == "position" || state.field(name) != nil {
                throw Refusal(message: "`\(name)` is a property already; give the kept value another name.", span: span)
            }
        }
        var locals = try ranges.map { range throws(Refusal) in
            try requireFreeStateName(range.name, at: range.span)
            return Local(name: range.name, wrapped: .int, span: range.span, visible: range.visible,
                typeSyntax: TypeSyntax(IdentifierTypeSyntax(name: .identifier("Int"))), storage: allocateStorage(range.name))
        }
        var bindings: [SyntaxIdentifier: Int] = [:]
        func allocate(_ kept: Kept, type: ModelType, syntax: TypeSyntax, allowsPropertyShadow: Bool = false) throws(Refusal) -> Int {
            if let index = bindings[kept.node.id] { return index }
            var wrapped = type
            if declarationOnly, case .key = type {
                wrapped = try constrainedResult(kept, sites: flow.sites, state: state) ?? type
            }
            var typeSyntax = syntax
            if kept.conditional, case .optional(let inner) = wrapped {
                wrapped = inner
                if let optional = typeSyntax.as(OptionalTypeSyntax.self) { typeSyntax = optional.wrappedType }
            }
            guard family?.name.swift != kept.name else {
                throw expressions.refuse(kept.identifier, "A process result cannot shadow its process identifier.")
            }
            guard !locals.contains(where: { $0.name == kept.name }) else {
                throw expressions.refuse(kept.node, "`\(kept.name)` is kept once in a process; give the other value another name.")
            }
            let span = expressions.span(kept.node)
            if !allowsPropertyShadow { try requireFreeStateName(kept.name, at: span) }
            let index = locals.count
            bindings[kept.node.id] = index
            locals.append(.init(name: kept.name, wrapped: wrapped, span: span,
                visible: kept.visible, typeSyntax: typeSyntax, storage: allocateStorage(kept.name)))
            return index
        }
        for old in order {
            var site = flow.sites[old]
            if let caught = site.caught {
                // (replied, reply, error), or (returned, error) for a reply of nothing.
                guard case .record(let parts)? = site.result.given, parts.fields.count == (site.kept == nil ? 2 : 3),
                      let arguments = site.result.signature.payload?.as(IdentifierTypeSyntax.self)?.genericArgumentClause?.arguments
                else {
                    throw expressions.refuse(site.step.name, "The step of a request in a `do` gives the reply and the error.")
                }
                let types = arguments.compactMap { argument -> TypeSyntax? in
                    if case .type(let type) = argument.argument { return type }
                    return nil
                }
                guard types.count == parts.fields.count, let last = types.last, let error = parts.fields.last else {
                    throw expressions.refuse(site.step.name, "The step of a request in a `do` gives the reply and the error.")
                }
                if let kept = site.kept { site.local = try allocate(kept, type: parts.fields[1].type, syntax: types[1]) }
                site.caughtLocal = try allocate(caught, type: error.type, syntax: last)
            } else if let kept = site.kept, let wrapped = site.linked?.returnType ?? site.answer?.type ?? site.result.given,
               let typeSyntax = (kept.conditional ? site.linked?.source.presentTypeSyntax : site.linked?.source.returnTypeSyntax)
                ?? site.answer?.syntax ?? site.result.signature.payload {
                site.local = try allocate(kept, type: wrapped, syntax: typeSyntax)
            }
            for index in site.captures.indices {
                let capture = site.captures[index]
                site.captures[index].local = try allocate(capture.kept, type: capture.type, syntax: capture.syntax, allowsPropertyShadow: true)
            }
            if let frame = site.frame { site.frame = (frame.procedure, try moved(frame.next)) }
            switch site.exit {
            case .plain(let next): site.exit = .plain(try moved(next))
            case .decision(let yes, let no): site.exit = .decision(onTrue: try moved(yes), onFalse: try moved(no))
            }
            sites.append(site)
        }
        for index in sites.indices where sites[index].region != nil {
            bindRegion(&sites[index], locals: locals, process: process, family: family)
        }
        consumeImmediateDecisions(&sites, locals: &locals, ranges: ranges)
        for index in sites.indices {
            try writeEntry(&sites[index], locals: locals, process: process, family: family)
        }
        let first: Int?
        switch try moved(entry).first {
        case .site(let index): first = index
        case .finished where !ranges.isEmpty && !sites.isEmpty: first = nil
        default: throw expressions.refuse(process.name, "A process performs at least one turn.")
        }
        try nameRegions(&sites, first: first, ranges: ranges, process: process, reserved: reserved)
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
        if let taken = cases.firstIndex(where: { $0.text == Model.Process.finished }) {
            throw expressions.refuse(sites[taken].step.name, Model.Process.finishedNameTaken(by: "step"))
        }
        cases.append(.init(name: "finished", text: Model.Process.finished))
        var waitingStorageName: String?
        if sites.contains(where: { $0.linked != nil }) {
            var storage = "waiting"
            while occupied.contains("process_" + storage) || occupied.contains("process." + storage) { storage += "_" }
            waitingStorageName = "process_" + storage
        }
        return Shape(process: process, name: name, family: family, population: population, fairness: fairness,
            sites: sites, labels: labels, entry: first,
            positions: .init(name: positionType, cases: cases), locals: locals, ranges: ranges, waitingStorageName: waitingStorageName)
    }

    /// What a process cannot do yet beside other processes: await a linked member, or call a procedure that
    /// returns into its caller.
    func refuseWithOthers(_ shape: Shape) throws(Refusal) {
        if let linked = shape.sites.first(where: { $0.linked != nil })?.linked {
            let call = linked.source.invocation
            throw expressions.refuse(call.call, "A model with several processes can't await a linked member yet. Keep one "
                + "@Process in this model, or move `\(shape.process.name.text)` into a member model of its own.")
        }
        if let frame = shape.sites.first(where: { $0.frame != nil })?.frame {
            throw expressions.refuse(shape.process.name, "A model with several processes can't call the procedure "
                + "`\(frame.procedure.swift)` yet, because it returns to its caller from more than one place. Write its steps "
                + "in the process, or keep one @Process.")
        }
    }

    /// With several processes each has its own position enum, named after the process: `coordinator` waits at a
    /// `CoordinatorPosition`.
    static func positionType(of process: Name) -> String {
        let swift = Name.unescaped(process.swift)
        return swift.prefix(1).uppercased() + swift.dropFirst() + "Position"
    }

    private func storageReservations(in state: Scope) -> Set<String> {
        var reserved = Set(state.fields.map(\.name) + state.settings.map(\.name) + state.constants.map(\.name) + state.helpers.map(\.name))
        reserved.insert("position")
        for member in declaration.memberBlock.members {
            if let named = member.decl.asProtocol(NamedDeclSyntax.self) { reserved.insert(named.name.text) }
            guard let attributes = member.decl.asProtocol(WithAttributesSyntax.self)?.attributes,
                  let spelling = try? Gate.spellings(attributes, acceptsLabel: true), let formal = spelling.formal else { continue }
            reserved.insert(formal)
        }
        return reserved
    }

    /// A declaration-only macro cannot see the service's result type. A
    /// direct use in an authored, typed consumer supplies a real constraint;
    /// the emitted Swift parameter still names the service's associated type.
    private func constrainedResult(_ kept: Kept, sites: [Site], state: Scope) throws(Refusal) -> ModelType? {
        var constraints: Set<ModelType> = []
        func isKept(_ expression: ExprSyntax) -> Bool {
            guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.baseName.text == kept.name else { return false }
            return kept.visible.contains(reference.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
        func isTested(_ next: Next) -> Bool {
            switch next {
            case .test(let name, let yes, let no):
                name.text == kept.name && kept.visible.contains(name.positionAfterSkippingLeadingTrivia.utf8Offset)
                    || isTested(yes) || isTested(no)
            case .enter(_, let body): isTested(body)
            case .site, .advance, .finished, .loop: false
            }
        }
        for site in sites {
            let tested = switch site.exit {
            case .plain(let next): isTested(next)
            case .decision(let yes, let no): isTested(yes) || isTested(no)
            }
            if tested { constraints.insert(.bool) }
            for argument in site.calls.flatMap({ $0 }) where isKept(argument.actual.expression) {
                constraints.insert(argument.type)
            }
            for item in site.region ?? [] {
                let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
                guard let assignment = expression?.as(InfixOperatorExprSyntax.self), assignment.operator.is(AssignmentExprSyntax.self),
                      isKept(assignment.rightOperand) else { continue }
                let target = assignment.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text
                    ?? assignment.leftOperand.as(MemberAccessExprSyntax.self)?.declName.baseName.text
                if let target, let field = state.field(target) { constraints.insert(field.1) }
            }
        }
        guard constraints.count <= 1 else {
            throw expressions.refuse(kept.node, "The linked result has incompatible typed uses.")
        }
        return constraints.first
    }

    /// Bind process locals and family identifiers read by the authored region to
    /// parameters of its synchronous executable body. Retain the original token
    /// occurrences for lexical-scope checks and diagnostics.
    private func bindRegion(
        _ site: inout Site, locals: [Local], process: FunctionDeclSyntax, family: Model.Parameter?
    ) {
        guard let region = site.region else { return }
        let references = region.flatMap { ProcessControl.references(in: $0) } + (site.linked?.references ?? [])
        var inputs: [Argument] = []
        func capture(_ name: String, _ type: ModelType, _ syntax: TypeSyntax, _ references: [TokenSyntax]) {
            guard let reference = references.first?.parent?.as(DeclReferenceExprSyntax.self) else { return }
            let parameter = FunctionParameterSyntax(firstName: .identifier(name), colon: .colonToken(trailingTrivia: .space),
                type: syntax.trimmed)
            let argument = LabeledExprSyntax(label: .identifier(name), colon: .colonToken(trailingTrivia: .space),
                expression: ExprSyntax(reference))
            inputs.append(.init(name: name, type: type, parameter: parameter, actual: argument, references: references))
        }
        let produced = Set(site.captures.compactMap(\.local))
        for (index, local) in locals.enumerated() where !produced.contains(index) {
            let uses = references.filter { $0.text == local.name && local.visible.contains($0.positionAfterSkippingLeadingTrivia.utf8Offset) }
            capture(local.name, local.wrapped, local.typeSyntax, uses)
        }
        if let family, let syntax = process.signature.parameterClause.parameters.first?.type {
            let uses = references.filter { $0.text == family.name.swift }
            if uses.isEmpty, site.linked != nil {
                let reference = DeclReferenceExprSyntax(baseName: .identifier(family.name.swift))
                capture(family.name.swift, family.type, syntax, [reference.baseName])
            } else {
                capture(family.name.swift, family.type, syntax, uses)
            }
        }
        for argument in site.calls.dropLast().last ?? [] {
            capture(argument.name, argument.type, argument.parameter.type, references.filter { $0.text == argument.name })
        }
        site.calls[site.calls.count - 1] = inputs
        let parameters = inputs.enumerated().map { index, input in
            input.parameter.with(\.trailingComma, index + 1 == inputs.count ? nil : .commaToken(trailingTrivia: .space))
        }
        site.step.signature.parameterClause.parameters = FunctionParameterListSyntax(parameters)
    }

    /// Code between two awaits is a step the author did not name. Reports, traces and the exported model show its name,
    /// so it says where the code is: `reserveOfStore` sends a request, `afterServe` follows a step, and `startTransfer`
    /// begins the process.
    private func nameRegions(
        _ sites: inout [Site], first: Int?, ranges: [Iteration], process: FunctionDeclSyntax, reserved: Set<String>
    ) throws(Refusal) {
        guard sites.contains(where: { $0.region != nil }) else { return }
        // A name in backticks can hold spaces and symbols. Keep only what an identifier can.
        func words(_ name: String) -> [Substring] {
            Name.unescaped(name).split { !($0.isLetter || $0.isNumber || $0 == "_") }
        }
        func capitalized(_ name: String) -> String {
            words(name).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        }
        func targets(_ next: Next, passing passed: Set<Int> = []) -> Set<Int> {
            switch next {
            case .site(let index): return [index]
            case .test(_, let yes, let no): return targets(yes, passing: passed).union(targets(no, passing: passed))
            case .enter(_, let body): return targets(body, passing: passed)
            case .advance(let range):
                guard !passed.contains(range) else { return [] }
                let through = passed.union([range])
                return targets(ranges[range].body, passing: through).union(targets(ranges[range].after, passing: through))
            case .finished, .loop: return []
            }
        }
        var before: [Int: [Int]] = [:]
        for index in sites.indices {
            var following: Set<Int> = sites[index].absent.map { targets($0) } ?? []
            switch sites[index].exit {
            case .plain(let next): following.formUnion(targets(next))
            case .decision(let yes, let no): following.formUnion(targets(yes).union(targets(no)))
            }
            for target in following where target != index { before[target, default: []].append(index) }
        }
        var occupied = Set(declaration.tokens(viewMode: .sourceAccurate).map { Name.unescaped($0.text) }).union(reserved)
        for member in declaration.memberBlock.members {
            guard let method = member.decl.as(FunctionDeclSyntax.self) else { continue }
            if let formal = try ModelReader.rename(method.attributes, expressions) { occupied.insert(formal) }
        }
        for index in sites.indices where sites[index].region != nil {
            let name: String
            if let linked = sites[index].linked, let receiver = linked.source.invocation.receiver {
                let request = words(linked.action.swift).joined() + "Of" + capitalized(receiver.text)
                name = request.first?.isNumber == true ? "_" + request : request
            } else if index != first, let previous = before[index]?.first(where: { $0 < index || sites[$0].region == nil }) {
                name = "after" + capitalized(sites[previous].step.name.text)
            } else {
                name = "start" + capitalized(process.name.text)
            }
            var unique = name
            var copy = 2
            while !occupied.insert(unique).inserted {
                unique = name + String(copy)
                copy += 1
            }
            sites[index].step.name = .identifier(unique)
        }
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
            guard sites[index].linked == nil, let local = sites[index].local, sites[index].kept?.conditional == true,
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
            sites[index].caughtLocal = sites[index].caughtLocal.flatMap { retained.firstIndex(of: $0) }
            for capture in sites[index].captures.indices {
                sites[index].captures[capture].local = sites[index].captures[capture].local.flatMap { retained.firstIndex(of: $0) }
            }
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
        let groups = Dictionary(grouping: sites.indices, by: { sites[$0].frame?.procedure.swift })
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

    /// The position, waiting flag and saved locals share one fixed population.
    private func start(
        _ shape: Shape, _ scope: inout Scope, at: SourceSpan, initial: () throws(Expr.Malformed) -> Expr
    ) throws(Refusal) -> Model.Start {
        let member = scope.block { inner in shape.family.map { inner.bind($0.name.swift, $0.type, at: at) } }
        return try built(at) { () throws(Expr.Malformed) -> Model.Start in
            let value = try initial()
            guard let all = shape.population, let member else { return .value(value) }
            return .value(try .dictionaryFrom(member, over: all, value: value, at: at))
        }
    }

    func start(_ shape: Shape, _ scope: inout Scope) throws(Refusal) -> Model.Start {
        let at = expressions.span(shape.process.name)
        return try start(shape, &scope, at: at) { () throws(Expr.Malformed) in
            try .enumCase(shape.positions, shape.entry ?? shape.sites.count, at: at)
        }
    }

    /// The type of the field that keeps a value, one for each copy in a family.
    func fieldType(_ shape: Shape, local: Int) -> ModelType {
        let type = shape.locals[local].wrapped
        let held: ModelType = shape.ranges.indices.contains(local) ? .int : (type.isOptional ? .array(type) : .optional(type))
        return shape.family.map { .dictionary($0.type, held) } ?? held
    }

    func waitingType(_ shape: Shape) -> ModelType {
        shape.family.map { .dictionary($0.type, .bool) } ?? .bool
    }

    func startWaiting(_ shape: Shape, _ scope: inout Scope) throws(Refusal) -> Model.Start {
        let at = expressions.span(shape.process.name)
        return try start(shape, &scope, at: at) { .bool(false, at: at) }
    }

    /// A loop starts at its lower bound. A value from a step starts as `nil`.
    func start(_ shape: Shape, local: Int, _ scope: inout Scope) throws(Refusal) -> Model.Start {
        let at = shape.locals[local].span
        return try start(shape, &scope, at: at) { () throws(Expr.Malformed) in
            let type = shape.locals[local].wrapped
            if shape.ranges.indices.contains(local) { return .int(shape.ranges[local].lower, at: at) }
            if type.isOptional { return try .arrayLiteral([], of: type, at: at) }
            return try .none(type, at: at)
        }
    }

    /// True once every copy has returned.
    func finished(_ shape: Shape, position: FieldID, _ scope: inout Scope) throws(Refusal) -> Expr {
        let at = expressions.span(shape.process.name)
        let member = scope.block { inner in shape.family.map { inner.bind($0.name.swift, $0.type, at: at) } }
        return try built(at) { () throws(Expr.Malformed) -> Expr in
            let held = Expr.field(position, fieldType(shape), at: at)
            let end = try Expr.enumCase(shape.positions, shape.sites.count, at: at)
            guard let family = shape.family, let all = shape.population, let member else { return try .apply(.equal, [held, end], at: at) }
            let one = try Expr.apply(.dictValue, [held, .local(member, family.type, at: at)], at: at)
            return try .quantified(.allSatisfy, member, over: all, body: try .apply(.equal, [one, end], at: at), at: at)
        }
    }

    func fieldType(_ shape: Shape) -> ModelType {
        shape.family.map { .dictionary($0.type, .enumeration(shape.positions)) } ?? .enumeration(shape.positions)
    }

    /// The values a family's parameter takes, as a set.
    private func copies(_ family: Model.Parameter) throws(Refusal) -> Expr {
        let at = family.span
        switch (family.domain, family.type) {
        case (.members(let members), _): return members
        case (.wholeType, .enumeration(let declared)):
            return try built(at) { () throws(Expr.Malformed) in try .apply(.arrayElements, [.allCases(declared, at: at)], at: at) }
        case (.wholeType, .bool):
            return try built(at) { () throws(Expr.Malformed) in
                try .setLiteral([.bool(false, at: at), .bool(true, at: at)], of: .bool, at: at)
            }
        case (.wholeType, _), (.sentByHolder, _):
            // A check supplies a pool for action inputs. The running machine needs
            // to create the process positions before any such input can arrive.
            throw Refusal(.processFamilyDomain, span: at)
        }
    }

    /// Each saved procedure needs its own turn and its own parameter slots.
    /// The numbered slots start at zero, even in a nested procedure.
    private func checkFrames(_ sites: [Site], procedures: [String: FunctionDeclSyntax]) throws(Refusal) {
        let owners = Set(sites.compactMap { $0.frame?.procedure })
        var seen: Set<String> = []
        var hasParameters = false
        for procedure in procedures.values.sorted(by: { $0.position < $1.position }) {
            guard let owner = owners.first(where: { $0.swift == procedure.name.text }) else {
                throw expressions.refuse(procedure.name, "A stored procedure needs a step of its own to save its return position.")
            }
            let formal = owner.tla ?? Name.unescaped(owner.swift)
            guard seen.insert(formal).inserted else {
                throw expressions.refuse(procedure.name, "Each stored procedure needs a distinct formal name.")
            }
            guard !procedure.signature.parameterClause.parameters.isEmpty else { continue }
            guard !hasParameters else {
                throw expressions.refuse(procedure.name, "Two procedures name the parameter slot 'parameter0'.")
            }
            hasParameters = true
        }
    }

    /// A call saves either the next turn in its caller or the loop head that
    /// made the call. A branch must never resume in the opposite arm.
    private func checkCall(from index: Int, to target: Int, in sites: [Site], resume: inout Next?) throws(Refusal) {
        let caller = sites[index].frame
        guard caller?.next != .site(target), let callee = sites[target].frame,
              caller?.procedure != callee.procedure else { return }
        let following = sites.indices.first { $0 > index && sites[$0].frame?.procedure == caller?.procedure }
        guard resume == nil || resume == callee.next,
              callee.next == .site(index) || callee.next == (following.map(Next.site) ?? .finished) else {
            throw expressions.refuse(sites[index].step.name, "A procedure call must return to the next awaited step in source order.")
        }
        guard caller == nil || callee.next != .finished else {
            throw expressions.refuse(sites[index].step.name,
                "A procedure needs a step after its call to '\(callee.procedure.swift)' to return to.")
        }
        resume = callee.next
    }

    /// The attached macro may not know a sibling used in a claim. Even in
    /// that case a reference to .finished needs a real terminal location.
    private func canOmitPosition(_ shape: Shape, turns: [Model.Process.Plan.Turn]) -> Bool {
        guard !several, shape.family == nil, shape.entry == 0, shape.sites.count == 1,
              shape.sites[0].exit == .plain(.site(0)), turns[0].call == nil, turns[0].bindings.isEmpty else { return false }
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
        let helpers = TurnSites.helpers(of: declaration)
        let methods = TurnSites.methods(of: declaration)
        let resetFields = Set(reset.compactMap { statement -> FieldID? in
            if case .assign(let field, _, _) = statement { return field }
            return nil
        })
        for (index, site) in shape.sites.enumerated() {
            let step = site.step
            let at = site.region?.first.map { expressions.span($0) } ?? site.linked.map { expressions.span($0.source.invocation.call) }
                ?? expressions.span(step)
            guard let code = step.body, let exits = site.result.signature.body else {
                throw expressions.refuse(step.name, "A step has a body.")
            }
            let block: Gate.StepBody.Block
            do { block = try exits.bind(site.region ?? Array(code.statements)) } catch {
                throw expressions.refuse(error.source, error.message)
            }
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
                    if shape.ranges.indices.contains(local) { return held }
                    if shape.locals[local].wrapped.isOptional { return try .apply(.arraySubscript, [held, .int(0, at: at)], at: at) }
                    return try .apply(.optionalUnwrap, [held], at: at)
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
                    if conditional { return value }
                    if shape.locals[local].wrapped.isOptional { return try .arrayLiteral([value], of: value.type, at: at) }
                    return try .apply(.optionalSome, [value], at: at)
                }
                return [try write(local, held)]
            }
            let captureID = site.result.given.flatMap { type in
                site.captures.isEmpty ? nil : scope.block { $0.bind("capturedValues", type, at: at) }
            }
            func saveCaptures(_ value: Expr) throws(Refusal) -> [Stmt] {
                guard let captureID else { return [] }
                var saved: [Stmt] = [.local(captureID, value, at)]
                for capture in site.captures {
                    guard let local = capture.local else { throw expressions.refuse(step.name, "Missing a captured process local.") }
                    let projected = try built(at) { () throws(Expr.Malformed) -> Expr in
                        var part = Expr.local(captureID, value.type, at: at)
                        for index in capture.path { part = try .recordField(part, index, at: at) }
                        if shape.locals[local].wrapped.isOptional { return try .arrayLiteral([part], of: part.type, at: at) }
                        return try .apply(.optionalSome, [part], at: at)
                    }
                    saved.append(try write(local, projected))
                }
                return saved
            }
            var resume: Next?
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
                    try checkCall(from: index, to: target, in: shape.sites, resume: &resume)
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
            let waitingField = FieldID(position.index + 1 + shape.locals.count)
            var callArguments: [Expr] = []
            // Each `return .pending` the step body reaches, marked by a refusal at its span until `pendingWaits` decides it.
            var waits: Set<SourceSpan> = []
            func leave(_ outcome: Outcome) throws(Refusal) -> [Stmt] {
                if case .stay(let at) = outcome {
                    waits.insert(at)
                    return [.when(.bool(false, at: at), at)]
                }
                guard case .advance(let value) = outcome else { return [] }
                let stored = try value.map { value throws(Refusal) in try store(value) + saveCaptures(value) } ?? []
                if let caughtLocal = site.caughtLocal, let otherwise, let value {
                    // (replied, reply, error): keep the reply and go on in the `do`, or keep the error and go into the
                    // `catch`. The value that did not come is a stand-in, never kept.
                    let count = site.local == nil ? 2 : 3
                    let parts = try built(at) { () throws(Expr.Malformed) -> [Expr] in
                        var parts: [Expr] = []
                        for index in 0..<count { parts.append(try Expr.recordField(value, index, at: at)) }
                        return parts
                    }
                    let error = try built(at) { () throws(Expr.Malformed) in try Expr.apply(.optionalSome, [parts[count - 1]], at: at) }
                    let replied = count == 3 ? try store(parts[1]) : []
                    return [.branch(parts[0], then: replied + completed, else: [try write(caughtLocal, error)] + otherwise, at)]
                }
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
            var sites = TurnSites(helpers: helpers, methods: methods, expressions: expressions)
            sites.read(site.region ?? Array(code.statements))
            scope.carriedAssertions = []
            defer { scope.carriedAssertions = nil }
            var bindings: [Stmt] = []
            var inputs: [Model.Process.Plan.Input] = []
            var frame: Model.Process.Plan.Frame?
            var keptReads: [Int: LocalID] = [:]
            let body = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt]? in
                let waiting = try built(at) { () throws(Expr.Malformed) -> Expr in
                    let now = shape.family == nil ? held : try .apply(.dictValue, [held, here], at: at)
                    return try .apply(.equal, [now, .enumCase(shape.positions, index, at: at)], at: at)
                }
                var result: [Stmt] = [.when(waiting, at)]
                if site.linked != nil {
                    let flag = Expr.field(waitingField, waitingType(shape), at: at)
                    let pending = try built(at) { () throws(Expr.Malformed) -> Expr in
                        let active = shape.family == nil ? flag : try .apply(.dictValue, [flag, here], at: at)
                        return try .apply(.not, [active], at: at)
                    }
                    result.append(.when(pending, at))
                }
                let bound = try bind(site, shape.locals, read, statements.helpers, &inner)
                (bindings, inputs, frame, keptReads) = (bound.statements, bound.inputs, bound.frame, bound.kept)
                result += bindings
                // A step may refer to a linked library unavailable to an attached
                // macro. Finish checking the call sites, but fail the whole action list.
                guard bodyIssue == nil || absent != nil else { return nil }
                do throws(Refusal) {
                    result += try inner.called(with: [:]) { (stepScope: inout Scope) throws(Refusal) -> [Stmt] in
                        if let linked = site.linked {
                            let read = try statements.statements(block.statements, &stepScope)
                            var body: [Stmt] = []
                            for (index, argument) in linked.source.invocation.call.arguments.enumerated() {
                                let expected = linked.parameterTypes?[index]
                                let actual = try expressions.read(argument.expression, &stepScope, expecting: expected)
                                if let expected, actual.type != expected {
                                    throw expressions.refuse(argument, "This is \(actual.type), not \(expected).")
                                }
                                let id = stepScope.bind("requestArgument", actual.type, at: actual.span)
                                body.append(.local(id, actual, actual.span))
                                callArguments.append(.local(id, actual.type, at: actual.span))
                            }
                            if !site.captures.isEmpty, case .advance(let payload?) = block.exit {
                                let value = try expressions.read(payload, &stepScope, expecting: site.result.given)
                                body += try saveCaptures(value)
                            }
                            let flag = Expr.field(waitingField, waitingType(shape), at: at)
                            let pending = try built(at) { () throws(Expr.Malformed) -> Expr in
                                let active = Expr.bool(true, at: at)
                                return shape.family == nil ? active : try .apply(.dictSetting, [flag, here, active], at: at)
                            }
                            return read.followed(by: body + [.assign(waitingField, pending, at)])
                        }
                        if let answer = site.answer {
                            var answering = statements
                            answering.holding.answers[answer.member] = .init(keep: { value throws(Refusal) in try store(value) },
                                call: answer.call, span: answer.span)
                            let body = try stepBody(block, result: site.result, answering, &stepScope, leave)
                            return try pendingWaits(body, at: waits, resets: resetFields, &stepScope)
                        }
                        let body = try stepBody(block, result: site.result, statements, &stepScope, leave)
                        return try pendingWaits(body, at: waits, resets: resetFields, &stepScope)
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
            let fairness: Model.Fairness
            if step.attributes.has(Vocabulary.unfair) {
                fairness = .none
            } else if site.service {
                fairness = family.isEmpty ? .weak : .weakEach
            } else {
                fairness = shape.fairness
            }
            var request: Model.Process.Plan.Call?
            if let linked = site.linked, let local = site.local, let role = linked.source.invocation.receiver {
                request = .init(role: role.text, action: linked.action, arguments: callArguments,
                    result: kept(local).field, waiting: waitingField, span: at)
            }
            let resultKind: Model.Process.TurnResult
            if let linked = site.linked {
                resultKind = linked.returnType.isOptional ? .optional : (linked.returnType == .bool ? .boolean : .value)
            } else {
                resultKind = site.result.signature.kind
            }
            let entry = try site.entry.map { entry throws(Refusal) in
                var arguments: [Expr] = []
                for local in entry.locals {
                    guard let binding = keptReads[local] else {
                        throw expressions.refuse(step.name, "The gate lost a kept value that this step's arguments read.")
                    }
                    arguments.append(.local(binding, shape.locals[local].wrapped, at: at))
                }
                if entry.family { arguments.append(here) }
                return Model.Process.Plan.Entry(name: entry.method.name.text, isStatic: entry.isStatic, arguments: arguments)
            }
            turns.append(.init(method: label, inputs: inputs, resultKind: resultKind,
                payload: site.caught == nil
                    ? (site.linked?.source.returnTypeSyntax ?? site.result.signature.payload)?.trimmedDescription
                    : caughtPayload(site),
                fairness: fairness, frame: frame, entry: entry, bindings: bindings,
                result: site.linked == nil ? site.local.map { kept($0).field } : nil,
                caught: site.caughtLocal.map { kept($0).field },
                conditional: site.kept?.conditional == true,
                completed: completed, otherwise: otherwise, absent: absent,
                isImplicit: site.region != nil || site.service, isServiceReply: site.service, call: request,
                captures: site.captures.compactMap { capture in
                    capture.local.map { .init(field: kept($0).field, path: capture.path) }
                }, capturePayload: site.captures.isEmpty ? nil : site.result.signature.payload?.trimmedDescription,
                assertions: sites.assertions.sorted { $0.utf8.lowerBound < $1.utf8.lowerBound }, choiceArms: sites.arms,
                asksEnabledness: body?.contains { statement in
                    statement.expressions.contains { value in
                        value.asksEnabledness || value.calledHelpers.contains {
                            !statements.helpers.indices.contains($0) || statements.helpers[$0].mayAskEnabledness
                        }
                    }
                } ?? true))
            guard let body else { continue }
            // A turn keeps the step rule: every refusal comes before its first write (`StmtReader.lateWhen`).
            var progress = StmtReader.Progress(helpers: statements.helpers, waits: waits)
            // A turn that reads a service's answer holds that answer as it starts: the app keeps the answer until a
            // turn takes it, so a turn that said no would say no to the same answer on every try, where the check
            // would try the other answers. Past the turn's own position test, reading the answer counts as a write.
            // A typed error the service threw and the process caught is an answer too.
            let answers = Set(shape.sites.flatMap { site in
                site.service ? [site.local, site.caughtLocal].compactMap { $0.map { kept($0).field.index } } : []
            })
            let readsAnswer = !answers.isEmpty && body.contains { statement in
                statement.expressions.contains { !$0.readFields.isDisjoint(with: answers) }
            }
            let leading = readsAnswer ? body.prefix { if case .when = $0 { true } else { false } }.count : 0
            if let late = StmtReader.lateWhen(Array(body.prefix(leading)), &progress, choices: false) { throw late }
            progress.assigned = progress.assigned || readsAnswer
            if let late = StmtReader.lateWhen(Array(body.dropFirst(leading)), &progress, choices: false) {
                throw readsAnswer ? Refusal(message: StmtReader.refusalAfterAnswer, span: late.span) : late
            }
            // The machine checks the sites read from syntax; the export checks the resolved statements. Both ask
            // `Gate.runsAsStatement` and `Gate.Assertion`. A turn the sites refuse is reported by the authoring pass.
            // The syntax walk sees the caller. A member call also carries assertions from the called action
            // and its handlers, already checked at their own declarations.
            let expected = sites.assertions.union(scope.carriedAssertions ?? [])
            guard sites.refused != nil || Set(body.flatMap(\.assertionSites)) == expected else {
                throw expressions.refuse(step.name, "SwiftTLA read this turn's assertions two ways and they disagree. Please report it.")
            }
            let position = shape.positions.cases[index].text
            actions.append(.init(name: position == source ? label : Name(label.swift, tla: position),
                parameters: family, fairness: fairness, body: reset + body, span: at, isServiceReply: site.service))
        }
        if bodyIssue == nil, actions.count == shape.sites.count {
            actions = try passThrough(shape, position: position, reset: reset, actions: actions, turns: &turns)
        }
        let locals = shape.locals.enumerated().map { index, local in
            Model.Process.Plan.Local(field: FieldID(position.index + 1 + index), name: local.storage, type: local.wrapped,
                start: shape.ranges.indices.contains(index) ? shape.ranges[index].lower : nil,
                swiftType: local.typeSyntax.trimmedDescription)
        }
        let plan = Model.Process.Plan(entry: shape.entry, canOmitPosition: canOmitPosition(shape, turns: turns),
            locals: locals, turns: turns, waitingStorageName: shape.waitingStorageName)
        if let bodyIssue { return (.failure(bodyIssue), plan) }
        return (.success(actions), plan)
    }

    /// Swift runs an actor's code from one `await` to the next `await` that code reaches as one step: no other work
    /// runs in between, whatever joins, arms or loops lie on the way. A process waits only where it starts, at an
    /// awaited step or service reply, where it resumes after a member's answer, and at a turn that can refuse
    /// (`#when`). It passes through every other turn's position inside the step that moved it there. Each such turn is
    /// marked, and its statements take the place of the move that leads to it, so the export's step runs all the way
    /// to the next wait. The machine chains the same turns (`SwiftEmitter.chainedStep`).
    ///
    /// A kept value that no later turn reads is dead, as the local is in Swift, so a step that reaches a wait also
    /// clears every kept value dead there: the state holds nothing Swift has already forgotten.
    private func passThrough(
        _ shape: Shape, position: FieldID, reset: [Stmt], actions: [Model.Action], turns: inout [Model.Process.Plan.Turn]
    ) throws(Refusal) -> [Model.Action] {
        let bodies = actions.map { Array($0.body.dropFirst(reset.count)) }
        let finished = shape.sites.count
        func refuses(_ statements: [Stmt]) -> Bool {
            statements.contains { statement in
                switch statement {
                case .when: true
                case .branch(_, let yes, let no, _): refuses(yes) || refuses(no)
                default: false
                }
            }
        }
        /// The turn a move to `value` puts the process at, or `finished`, when the move is to a turn.
        func target(_ value: Expr) -> Int? {
            switch value.kind {
            case .enumCase(let index, _): return index <= finished ? index : nil
            case .apply(.dictSetting, let operands) where operands.count == 3: return target(operands[2])
            default: return nil
            }
        }
        func targets(_ statements: [Stmt]) -> [Int] {
            statements.flatMap { statement -> [Int] in
                switch statement {
                case .assign(let field, let value, _) where field == position: target(value).map { [$0] } ?? []
                case .branch(_, let yes, let no, _): targets(yes) + targets(no)
                default: []
                }
            }
        }
        // Code after a member's answer resumes on the process's own actor, after other work may have run.
        // A linked request's moves run when its answer is delivered, so they are the turn's, not its action's.
        let resumes = Set(shape.sites.indices.flatMap { index in
            guard shape.sites[index].linked != nil || shape.sites[index].answer != nil else { return [Int]() }
            let turn = turns[index]
            return targets(bodies[index] + turn.completed + (turn.otherwise ?? []) + (turn.absent ?? []))
        })
        let passes = shape.sites.indices.map { index in
            let site = shape.sites[index]
            // The first statement is the test that the process is at this turn. The process starts at its entry and
            // waits there first, but a loop that comes back to it passes through like any other turn.
            return !resumes.contains(index) && site.region != nil && site.linked == nil
                && site.answer == nil && !site.service && !refuses(Array(bodies[index].dropFirst()))
        }
        guard passes.contains(true) else { return actions }
        // A way round a loop that reaches no wait would be one step that never ends.
        var state = [Int: Bool]()
        func visit(_ index: Int) throws(Refusal) {
            if state[index] == true { return }
            if state[index] == false {
                throw Refusal(message: "This loop can go round without reaching an `await`, so Swift would run it "
                    + "as one step that may never end. Reach an `await` on every way round the loop.", span: actions[index].span)
            }
            state[index] = false
            for next in targets(bodies[index]) where next < finished && passes[next] { try visit(next) }
            state[index] = true
        }
        for index in shape.sites.indices where passes[index] { try visit(index) }

        // Which kept values each turn may read before it sets them, and which it always sets.
        let keptFields = shape.locals.indices.map { FieldID(position.index + 1 + $0) }
        let keptIndices = Set(keptFields.map(\.index))
        func flow(_ statements: [Stmt]) -> (reads: Set<Int>, sets: Set<Int>) {
            var reads = Set<Int>(), sets = Set<Int>()
            for statement in statements {
                switch statement {
                case .assign(let field, let value, _):
                    reads.formUnion(value.readFields.subtracting(sets))
                    sets.insert(field.index)
                case .branch(let test, let yes, let no, _):
                    reads.formUnion(test.readFields.subtracting(sets))
                    let (left, right) = (flow(yes), flow(no))
                    reads.formUnion(left.reads.union(right.reads).subtracting(sets))
                    sets.formUnion(left.sets.intersection(right.sets))
                default:
                    reads.formUnion(Set(statement.expressions.flatMap(\.readFields)).subtracting(sets))
                }
            }
            return (reads.intersection(keptIndices), sets.intersection(keptIndices))
        }
        let flows = bodies.map(flow)
        var live = Array(repeating: Set<Int>(), count: finished + 1)
        var changed = true
        while changed {
            changed = false
            for index in shape.sites.indices {
                let after = targets(bodies[index]).reduce(into: Set<Int>()) { $0.formUnion(live[$1]) }
                let now = flows[index].reads.union(after.subtracting(flows[index].sets))
                if now != live[index] { live[index] = now; changed = true }
            }
        }
        let here = Expr.parameter(ParameterID(0), shape.family?.type ?? .bool, at: actions[0].span)
        func clears(at wait: Int, _ at: SourceSpan) throws(Refusal) -> [Stmt] {
            var statements: [Stmt] = []
            for (local, field) in keptFields.enumerated() where !live[wait].contains(field.index) {
                let value = try built(at) { () throws(Expr.Malformed) -> Expr in
                    let type = shape.locals[local].wrapped
                    let absent: Expr
                    if shape.ranges.indices.contains(local) {
                        absent = .int(shape.ranges[local].lower, at: at)
                    } else if type.isOptional {
                        absent = try .arrayLiteral([], of: type, at: at)
                    } else {
                        absent = try .none(type, at: at)
                    }
                    guard shape.family != nil else { return absent }
                    return try .apply(.dictSetting, [.field(field, fieldType(shape, local: local), at: at), here, absent], at: at)
                }
                statements.append(.assign(field, value, at))
            }
            return statements
        }
        /// `statements` with each move to a turn the process passes through replaced by that turn's statements, and
        /// each move to a wait followed by the clearing of what is dead there.
        func inlined(_ statements: [Stmt], passing: Bool) throws(Refusal) -> [Stmt] {
            var result: [Stmt] = []
            for statement in statements {
                switch statement {
                case .assign(let field, let value, let at) where field == position:
                    guard let next = target(value) else { result.append(statement); continue }
                    if next < finished, passes[next] {
                        result += passing ? try inlined(Array(bodies[next].dropFirst()), passing: true) : [statement]
                    } else {
                        result += [statement] + (try clears(at: next, at))
                    }
                case .branch(let test, let yes, let no, let span):
                    result.append(.branch(test, then: try inlined(yes, passing: passing), else: try inlined(no, passing: passing), span))
                default:
                    result.append(statement)
                }
            }
            return result
        }
        // The waits whose step runs each turn the process passes through, for the claims its asserts make.
        var chainedFrom = Array(repeating: [Int](), count: turns.count)
        for wait in shape.sites.indices where !passes[wait] || wait == shape.entry {
            var seen = Set<Int>(), stack = [wait]
            if passes[wait] { chainedFrom[wait].append(wait) }
            while let index = stack.popLast() {
                for next in targets(bodies[index]) where next < finished && passes[next] && seen.insert(next).inserted {
                    if next != wait { chainedFrom[next].append(wait) }
                    stack.append(next)
                }
            }
        }
        for index in turns.indices {
            turns[index].passesThrough = passes[index]
            turns[index].chainedFrom = chainedFrom[index]
            // The machine runs each turn's own moves: clear where they reach a wait, as the export's step does.
            let turn = turns[index]
            turns[index].replaceMoves(completed: try inlined(turn.completed, passing: false),
                otherwise: try turn.otherwise.map { moves throws(Refusal) in try inlined(moves, passing: false) },
                absent: try turn.absent.map { moves throws(Refusal) in try inlined(moves, passing: false) })
        }
        return try actions.indices.map { index throws(Refusal) in
            let action = actions[index]
            guard !passes[index] || index == shape.entry else { return action }
            return Model.Action(name: action.name, parameters: action.parameters, fairness: action.fairness,
                body: reset + (try inlined(bodies[index], passing: true)), span: action.span,
                fairnessProjection: action.fairnessProjection, result: action.result, isServiceReply: action.isServiceReply)
        }
    }

    /// All the arguments of a call are read in the caller's scope, before
    /// any parameter of the callee can shadow a name in a later argument.
    private func bind(
        _ site: Site, _ locals: [Local], _ read: (Int) throws(Refusal) -> Expr,
        _ helpers: [HelperFacts], _ scope: inout Scope
    ) throws(Refusal) -> Bound {
        var bound: [Stmt] = []
        var inputs: [Model.Process.Plan.Input] = []
        var passed: [String: Expr]?
        var frame: Model.Process.Plan.Frame?
        var kept: [Int: LocalID] = [:]
        for (index, arguments) in site.calls.enumerated() {
            let isStep = index == site.calls.count - 1
            let values = try scope.called(with: passed) { (caller: inout Scope) throws(Refusal) -> [Expr] in
                let references = arguments.flatMap(\.references)
                for (id, local) in locals.enumerated() {
                    guard references.contains(where: {
                        $0.text == local.name && local.visible.contains($0.positionAfterSkippingLeadingTrivia.utf8Offset)
                    }) else { continue }
                    let binding = caller.bind(local.name, local.wrapped, at: local.span)
                    // Only the process's own arguments can name a kept value: a procedure is a separate Swift scope.
                    if index == 0 { kept[id] = binding }
                    bound.append(.local(binding, try read(id), local.span))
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
                        throw expressions.refuse(argument.parameter, .procedureParameter)
                    }
                    switch value.kind {
                    case .parameter, .int, .bool, .string: break
                    default:
                        throw expressions.refuse(argument.actual,
                            "Pass procedure '\(caller.procedure.swift)' a literal, the process identifier or a parameter.")
                    }
                }
                let resume: Int? = if case .site(let target) = caller.next { target } else { nil }
                frame = .init(owner: caller.procedure, arguments: values, resume: resume)
            }
            passed = [:]
            for (argument, value) in zip(arguments, values) {
                if isStep {
                    let id = scope.bind(argument.name, argument.type, at: expressions.span(argument.parameter))
                    bound.append(.local(id, value, expressions.span(argument.actual)))
                    inputs.append(.init(binding: id, name: argument.name, label: argument.actual.label?.text, type: argument.type))
                } else {
                    passed?[argument.name] = value
                }
            }
        }
        return Bound(statements: bound, inputs: inputs, frame: frame, kept: kept)
    }

    /// What `bind` reads for a turn: the statements that read the kept values and arguments, the step's inputs, the
    /// procedure frame, and the binding each kept value the process's arguments read is read into, by its place.
    struct Bound {
        let statements: [Stmt]
        let inputs: [Model.Process.Plan.Input]
        let frame: Model.Process.Plan.Frame?
        let kept: [Int: LocalID]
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
        /// `return .pending` at this span.
        case stay(SourceSpan)
    }

    /// A pending turn is a step only if it changes the model: a field, an output or a send. One that changes nothing
    /// is no step: the process waits, as `try #when` would make it. `waits` are the refusals `leave(.stay)` puts at each
    /// `return .pending`. Each becomes `#when(false)` on a path that writes nothing, no check on a path that surely
    /// makes an output or a send or already refused, or otherwise `#when` some written field differs from its value
    /// when the step began. `resets` are the fields every turn clears first; writing one is an output. Where only one
    /// arm of a branch makes an output or a send, each arm takes its own copy of what follows, so the guard is decided
    /// path by path, as the Swift checker decides each turn.
    private func pendingWaits(
        _ body: [Stmt], at waits: Set<SourceSpan>, resets: Set<FieldID>, _ scope: inout Scope
    ) throws(Refusal) -> [Stmt] {
        guard !waits.isEmpty else { return body }
        var before: [(field: FieldID, local: LocalID, type: ModelType, at: SourceSpan)] = []
        // `written`: the fields some path wrote. `surely`: every path has made an output or a send, or a `#when(false)`
        // has already refused it. `maybe`: some path has.
        struct Path { var written: Set<FieldID> = [], surely = false, maybe = false }
        func reaches(_ list: [Stmt]) -> Bool {
            list.contains { statement in
                switch statement {
                case .when(_, let at): waits.contains(at)
                case .branch(_, let yes, let no, _): reaches(yes) || reaches(no)
                default: false
                }
            }
        }
        func walk(_ list: [Stmt], _ path: inout Path) throws(Refusal) -> [Stmt] {
            var result: [Stmt] = []
            for (offset, statement) in list.enumerated() {
                switch statement {
                case .assign(let field, _, _):
                    if resets.contains(field) { (path.surely, path.maybe) = (true, true) } else { path.written.insert(field) }
                case .send:
                    (path.surely, path.maybe) = (true, true)
                case .branch(let test, let yes, let no, let at):
                    var (yesPath, noPath) = (path, path)
                    var then = try walk(yes, &yesPath)
                    var otherwise = try walk(no, &noPath)
                    let rest = Array(list[(offset + 1)...])
                    if (yesPath.maybe || noPath.maybe) && !(yesPath.surely && noPath.surely), reaches(rest) {
                        // An output or a send on some paths only: a wait after the branch is a step on those paths
                        // alone, so each arm decides its own copy of the rest.
                        (yesPath, noPath) = (path, path)
                        then = try walk(yes + rest, &yesPath)
                        otherwise = try walk(no + rest, &noPath)
                        path = Path(written: yesPath.written.union(noPath.written), surely: yesPath.surely && noPath.surely,
                            maybe: yesPath.maybe || noPath.maybe)
                        return result + [.branch(test, then: then, else: otherwise, at)]
                    }
                    path = Path(written: yesPath.written.union(noPath.written), surely: yesPath.surely && noPath.surely,
                        maybe: yesPath.maybe || noPath.maybe)
                    result.append(.branch(test, then: then, else: otherwise, at))
                    continue
                case .when(let test, let at) where !waits.contains(at) && test.kind == .bool(false):
                    (path.surely, path.maybe) = (true, true)
                case .when(let test, let at) where waits.contains(at) && test.kind == .bool(false):
                    if path.surely { continue }
                    var changed: Expr?
                    for field in path.written.sorted(by: { $0.index < $1.index }) {
                        let type = scope.fields[field.index].type
                        let local: LocalID
                        if let known = before.first(where: { $0.field == field }) {
                            local = known.local
                        } else {
                            local = scope.bind("before", type, at: at)
                            before.append((field, local, type, at))
                        }
                        let differs = try built(at) { () throws(Expr.Malformed) -> Expr in
                            try .apply(.notEqual, [.field(field, type, at: at), .local(local, type, at: at)], at: at)
                        }
                        changed = try changed.map { earlier throws(Refusal) in
                            try built(at) { () throws(Expr.Malformed) -> Expr in try .apply(.or, [earlier, differs], at: at) }
                        } ?? differs
                    }
                    result.append(.when(changed ?? test, at))
                    continue
                default: break
                }
                result.append(statement)
            }
            return result
        }
        var path = Path()
        let checked = try walk(body, &path)
        return before.map { .local($0.local, .field($0.field, $0.type, at: $0.at), $0.at) } + checked
    }

    /// Resolve a shared continuation in the enclosing scope, before a local
    /// declared by either arm can shadow a name used after the branch.
    private func stepBody(
        _ block: Gate.StepBody.Block, result: Result, _ statements: StmtReader, _ scope: inout Scope,
        _ leave: (Outcome) throws(Refusal) -> [Stmt], continuing continuation: [Stmt]? = nil
    ) throws(Refusal) -> [Stmt] {
        let read = try statements.statements(block.statements, &scope)
        switch block.exit {
        case .continuation:
            guard let continuation else { throw expressions.refuse(declaration, "Missing a checked step continuation.") }
            return read.followed(by: continuation)
        case .pending(let syntax): return read.followed(by: try leave(.stay(expressions.span(syntax))))
        case .advance(nil): return read.followed(by: try leave(.advance(nil)))
        case .advance(let syntax?):
            guard let type = result.given else { throw expressions.refuse(syntax, "This step returns nothing.") }
            let value = try expressions.read(syntax, &scope, expecting: type)
            guard value.type == type else { throw expressions.refuse(syntax, "This is \(value.type), not \(type).") }
            return read.followed(by: try leave(.advance(value)))
        case .branch(let tests, let yes, let no, let after, let source):
            guard case .expression(let test)? = tests.first?.condition else {
                throw expressions.refuse(tests, "Missing a checked step condition.")
            }
            let condition = try expressions.read(test, &scope, expecting: .bool)
            guard condition.type == .bool else { throw expressions.refuse(test, "This is \(condition.type), not a Bool.") }
            func arm(_ block: Gate.StepBody.Block, continuing next: [Stmt]?) throws(Refusal) -> [Stmt] {
                try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                    try stepBody(block, result: result, statements, &inner, leave, continuing: next)
                }
            }
            let next: [Stmt]?
            if let after { next = try arm(after, continuing: continuation) } else { next = continuation }
            return try read.followed(by: [.branch(condition, then: arm(yes, continuing: next), else: arm(no, continuing: next),
                expressions.span(source))])
        }
    }

    func result(of step: FunctionDeclSyntax) throws(Refusal) -> Result {
        let result: Gate.StepResult
        do { result = try Gate.StepResult.read(step, in: declaration) } catch {
            throw expressions.refuse(error.source, error.message)
        }
        let type: ModelType?
        if let payload = result.payload, result.kind != .progressUnit {
            type = try TypeReader(expressions: expressions).read(payload)
        } else {
            type = nil
        }
        return Result(signature: result, given: type)
    }

    /// The Swift tuple the machine's step gives for a request in a `do`: the types of the `Pair` or `Triple` the gate read.
    private func caughtPayload(_ site: Site) -> String? {
        guard let arguments = site.result.signature.payload?.as(IdentifierTypeSyntax.self)?.genericArgumentClause?.arguments
        else { return nil }
        return "(" + arguments.map { $0.argument.trimmedDescription }.joined(separator: ", ") + ")"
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
    let state: Scope
    var sites: [ProcessReader.Site] = []
    var loops: [ProcessReader.Next?] = []
    var ranges: [ProcessReader.Iteration] = []
    var awaited: Set<String> = []
    /// Where `return` goes: the end of the process, or after the procedure being read.
    var returnTo: ProcessReader.Next? = .finished
    var returning: (kept: ProcessReader.Kept?, exit: ProcessReader.Exit, type: ModelType)?
    /// Each active procedure introduces a fresh set of parameters.
    var calls: [[ProcessReader.Argument]] = []
    var frame: (procedure: Name, next: ProcessReader.Next)?
    /// Names an earlier process of the same model already gave its regions.
    var taken: Set<String> = []
    /// The process is a family: one copy for each member of its parameter's domain.
    var inFamily = false

    init(reader: ProcessReader, steps: [String: FunctionDeclSyntax], procedures: [String: FunctionDeclSyntax], state: Scope) {
        self.reader = reader
        self.steps = steps
        self.procedures = procedures
        self.state = state
    }

    var expressions: ExprReader { reader.expressions }

    func generatedBinding(for invocation: Gate.AwaitedCall) -> ProcessReader.Kept {
        var name = "processCallValue_\(sites.count)"
        let occupied = Set(reader.declaration.tokens(viewMode: .sourceAccurate).map(\.text))
        while occupied.contains(name) { name += "_" }
        return .init(identifier: .identifier(name), conditional: false, node: Syntax(invocation.call), generated: true)
    }

    private func regionMethod(_ items: [CodeBlockItemSyntax], name: String) -> FunctionDeclSyntax {
        FunctionDeclSyntax(modifiers: DeclModifierListSyntax([
            DeclModifierSyntax(name: .keyword(.private, trailingTrivia: .space)),
            DeclModifierSyntax(name: .keyword(.mutating, trailingTrivia: .space))
        ]), funcKeyword: .keyword(.func, trailingTrivia: .space), name: .identifier(name),
            signature: FunctionSignatureSyntax(parameterClause: FunctionParameterClauseSyntax(parameters: []),
                effectSpecifiers: FunctionEffectSpecifiersSyntax(throwsClause: ThrowsClauseSyntax(throwsSpecifier: .keyword(.throws)))),
            body: CodeBlockSyntax(statements: CodeBlockItemListSyntax(items)))
    }

    private func regionResult(_ items: [CodeBlockItemSyntax]) throws(Refusal) -> ProcessReader.Result {
        do { return .init(signature: try .region(items), given: nil) } catch {
            throw expressions.refuse(error.source, error.message)
        }
    }

    private func regionName() -> String {
        var name = "processRegion_\(sites.count)"
        var occupied = Set(reader.declaration.tokens(viewMode: .sourceAccurate).map(\.text))
        for member in reader.declaration.memberBlock.members {
            if let method = member.decl.as(FunctionDeclSyntax.self), let formal = try? ModelReader.rename(method.attributes, expressions) {
                occupied.insert(formal)
            }
        }
        occupied.formUnion(taken)
        while occupied.contains(name) { name += "_" }
        return name
    }

    /// Back edges are resolved only after a loop has been read. Fuse a
    /// resumed suffix with the next synchronous prefix now, before assigning
    /// physical positions, so crossing the loop head adds no scheduler turn.
    mutating func closeRegions() throws(Refusal) {
        for index in sites.indices {
            var seen: Set<Int> = [index]
            while let prefix = sites[index].region, sites[index].linked == nil, sites[index].answer == nil,
                  case .plain(let following) = sites[index].exit,
                  case .site(let target) = resolve(following), seen.insert(target).inserted,
                  let suffix = sites[target].region, sites[index].calls.count == sites[target].calls.count,
                  sites[index].frame?.procedure == sites[target].frame?.procedure {
                let merged = prefix + suffix
                let next = sites[target]
                let method = sites[index].step.name.text
                sites[index].region = merged
                sites[index].step = regionMethod(merged, name: method)
                if next.step.signature.returnClause != nil {
                    sites[index].step.signature.returnClause = next.step.signature.returnClause
                    sites[index].result = try reader.result(of: sites[index].step)
                } else {
                    sites[index].result = try regionResult(merged)
                }
                sites[index].kept = next.kept
                sites[index].linked = next.linked
                sites[index].answer = next.answer
                sites[index].exit = next.exit
            }
        }
    }

    func reachable(from entry: ProcessReader.Next) -> Set<Int> {
        var seen: Set<ProcessReader.Next> = []
        var reachable: Set<Int> = []
        func visit(_ location: ProcessReader.Next) {
            let next = resolve(location)
            guard seen.insert(next).inserted else { return }
            switch next {
            case .site(let index):
                reachable.insert(index)
                // A procedure returns to the caller's continuation, even one whose own loop never ends.
                if let frame = sites[index].frame { visit(frame.next) }
                switch sites[index].exit {
                case .plain(let following): visit(following)
                case .decision(let yes, let no): visit(yes); visit(no)
                }
            case .test(_, let yes, let no): visit(yes); visit(no)
            case .enter(let range, let body): visit(body); visit(ranges[range].after)
            case .advance(let range): visit(ranges[range].body); visit(ranges[range].after)
            case .finished, .loop: break
            }
        }
        visit(entry)
        // Preserve authored position cases, even for an empty initial range.
        for index in sites.indices where sites[index].region == nil { visit(.site(index)) }
        for range in ranges { visit(range.body); visit(range.after) }
        return reachable
    }

    mutating func region(_ items: [CodeBlockItemSyntax], then next: ProcessReader.Next) throws(Refusal) -> ProcessReader.Next {
        guard !items.isEmpty else { return next }
        var tail: ProcessReader.Site?
        if case .site(let index) = next, sites[index].region != nil, sites[index].frame?.procedure == frame?.procedure,
           sites[index].calls.count == calls.count + 1 {
            tail = sites[index]
        }
        var merged = items + (tail?.region ?? [])
        var exit = tail?.exit ?? .plain(next)
        let ending = returnTo ?? .finished
        var method = regionMethod(merged, name: regionName())
        let result: ProcessReader.Result
        if let returnClause = tail?.step.signature.returnClause {
            // A suffix already resolved its early exits; keep their shape.
            guard !ProcessRegionReturns(in: items).found else {
                throw expressions.refuse(items[0], "This region has overlapping early returns before a suspension.")
            }
            method.signature.returnClause = returnClause
            result = try reader.result(of: method)
        } else if ProcessRegionReturns(in: merged).found, exit != .plain(ending) {
            guard case .plain(let following) = exit, tail?.linked == nil else {
                throw expressions.refuse(items[0], "An early return before a linked request needs its own completed region.")
            }
            let rewrites = ProcessRegionReturns(in: merged)
            if let value = rewrites.value {
                throw expressions.refuse(value, "A process region returns without a value.")
            }
            merged = try rewrites.booleanRegion(merged, at: items[0], expressions: expressions)
            method = regionMethod(merged, name: regionName())
            method.signature.returnClause = ReturnClauseSyntax(type: TypeSyntax(IdentifierTypeSyntax(name: .identifier("Bool"))))
            exit = .decision(onTrue: following, onFalse: ending)
            result = try reader.result(of: method)
        } else {
            result = try regionResult(merged)
        }
        // A join may have more than one predecessor. Build an executable
        // location for this path without mutating its shared successor.
        var site = ProcessReader.Site(step: method, result: result, kept: tail?.kept,
            calls: calls + [[]], region: merged, linked: tail?.linked, frame: frame, exit: exit)
        site.answer = tail?.answer
        sites.append(site)
        return .site(sites.count - 1)
    }

    static func references(in syntax: some SyntaxProtocol) -> [TokenSyntax] {
        syntax.tokens(viewMode: .sourceAccurate).filter { token in
            guard let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return false }
            return reference.parent?.as(MemberAccessExprSyntax.self)?.declName.id != reference.id
        }
    }

    /// The two arms have already resolved their suspensions. If the operation
    /// and resumed assignment have the same checked identity, branch only on
    /// their argument values inside that same request turn. A common prefix
    /// can subsequently fuse with the returned location.
    mutating func joinedRequest(
        when test: ExprSyntax, yes: ProcessReader.Next, no: ProcessReader.Next
    ) throws(Refusal) -> ProcessReader.Next? {
        guard case .site(let left) = yes, case .site(let right) = no,
              let yesCall = sites[left].linked, let noCall = sites[right].linked,
              let yesResume = yesCall.assignment, let noResume = noCall.assignment,
              yesResume.field == noResume.field, yesResume.continuation == noResume.continuation,
              yesCall.source.invocation.receiver?.text == noCall.source.invocation.receiver?.text,
              yesCall.action == noCall.action, yesCall.returnType == noCall.returnType,
              sites[left].region?.isEmpty == true, sites[right].region?.isEmpty == true else { return nil }
        let yesArguments = yesCall.source.invocation.call.arguments
        let noArguments = noCall.source.invocation.call.arguments
        guard yesArguments.count == noArguments.count, yesArguments.map({ $0.label?.text }) == noArguments.map({ $0.label?.text }) else {
            return nil
        }
        var selector = "processRequestChoice_\(sites.count)"
        let occupied = Set(reader.declaration.tokens(viewMode: .sourceAccurate).map(\.text))
        while occupied.contains(selector) { selector += "_" }
        let binding = VariableDeclSyntax(bindingSpecifier: .keyword(.let, leadingTrivia: .newline, trailingTrivia: .space),
            bindings: PatternBindingListSyntax([
                PatternBindingSyntax(pattern: PatternSyntax(IdentifierPatternSyntax(identifier: .identifier(selector))),
                    initializer: InitializerClauseSyntax(value: test))
            ]))
        let arguments = LabeledExprListSyntax(zip(yesArguments, noArguments).map { first, second in
            let condition = ExprSyntax(DeclReferenceExprSyntax(baseName: .identifier(selector)))
            let choice = TernaryExprSyntax(condition: condition,
                questionMark: .infixQuestionMarkToken(leadingTrivia: .space, trailingTrivia: .space),
                thenExpression: first.expression.trimmed, colon: .colonToken(leadingTrivia: .space, trailingTrivia: .space),
                elseExpression: second.expression.trimmed)
            return first.with(\.expression, ExprSyntax(choice))
        })
        var call = yesCall
        call.references = yesCall.references + noCall.references + Self.references(in: test)
        call.source = call.source.replacing(arguments: arguments)
        let body = [CodeBlockItemSyntax(item: .decl(DeclSyntax(binding)))]
        let method = regionMethod(body, name: regionName())
        sites.append(.init(step: method, result: try regionResult(body), kept: sites[left].kept,
            calls: calls + [[]], region: body, linked: call, frame: frame, exit: sites[left].exit))
        return .site(sites.count - 1)
    }

    private mutating func linkedWait(
        _ invocation: Gate.AwaitedCall, kept: ProcessReader.Kept?, exit: ProcessReader.Exit, expecting expected: ModelType?
    ) throws(Refusal) -> ProcessReader.Next {
        guard let receiver = invocation.receiver else { throw expressions.refuse(invocation.call, "Await a linked member's action.") }
        let source: Gate.LinkedAwaitSyntax
        do {
            source = try .init(invocation, in: reader.declaration)
        } catch {
            throw expressions.refuse(error.source, error.message)
        }
        let service = reader.holding.service(receiver.text)
        let input = service?.input(named: invocation.name)
        let action = input?.action
        let result: ModelType
        if let input, let returned = input.action.result {
            result = returned.type
            guard input.labels.count == invocation.call.arguments.count else {
                throw expressions.refuse(invocation.call, "Pass one value for each input of the linked action.")
            }
            for (label, argument) in zip(input.labels, invocation.call.arguments) {
                guard argument.label.map({ Name.unescaped($0.text) }) == label,
                      !Gate.AwaitedCalls(in: argument.expression).foundAwait else {
                    throw expressions.refuse(argument, "Pass the linked action's labeled input without another await.")
                }
            }
        } else if reader.declarationOnly, service == nil {
            // An attached macro receives no sibling declarations. Its generated
            // declaration can name the service's associated result type; only
            // a complete module check may resolve a real linked input.
            if let expected {
                result = expected
            } else if case .decision = exit, kept == nil {
                result = .bool
            } else if kept?.conditional == true {
                result = .optional(.key(source.presentTypeSyntax.trimmedDescription))
            } else {
                result = .key(source.returnTypeSyntax.trimmedDescription)
            }
        } else {
            throw expressions.refuse(invocation.call, "Await a value-returning @Action of a linked member.")
        }
        if let expected, result != expected { throw expressions.refuse(invocation.call, "This action must give \(expected).") }
        var binding = kept
        if let kept {
            guard !kept.conditional || result.isOptional else {
                throw expressions.refuse(invocation.call, "A conditional binding needs an optional result.")
            }
        } else if case .decision = exit {
            guard result == .bool else { throw expressions.refuse(invocation.call, "Test a Boolean linked result.") }
            binding = generatedBinding(for: invocation)
        } else {
            throw expressions.refuse(invocation.call, "Keep or test the linked action's result.")
        }
        let linked = ProcessReader.LinkedCall(source: source, action: action?.name ?? Name(invocation.name),
            parameterTypes: action?.parameters.map(\.type), returnType: result, references: Self.references(in: invocation.call))
        let method = regionMethod([], name: regionName())
        sites.append(.init(step: method, result: try regionResult([]), kept: binding, calls: calls + [[]],
            region: [], linked: linked, frame: frame, exit: exit))
        return .site(sites.count - 1)
    }

    /// `let path = try await paths.find(...)`, `paths` an `@Owned` member: one turn of the process calls the member's action
    /// and keeps the one output it says, in place of an `@Outputs(of:)` method. Code before the await joins that turn, as
    /// before a linked request; code after it is the next turn.
    private mutating func ownedWait(
        _ invocation: Gate.AwaitedCall, held: Held, kept: ProcessReader.Kept?, exit: ProcessReader.Exit, expecting expected: ModelType?
    ) throws(Refusal) -> ProcessReader.Next {
        let name = held.name
        guard held.member.input(named: invocation.name) != nil else {
            throw expressions.refuse(invocation.reference, "`\(invocation.name)` is not an `@Action` of `\(held.member.model.name.swift)`.")
        }
        guard let outputs = held.member.outputs, case .array(let output) = held.member.model.fields[outputs.index].type,
              case .enumeration(let family) = output else {
            throw expressions.refuse(invocation.call, "`\(name)` says no output, so there is no answer to await. Call it without `await`.")
        }
        guard let kept, !kept.conditional, case .plain = exit else {
            throw expressions.refuse(invocation.call,
                "Keep the member's answer with `let`: `let answer = try await \(name).\(invocation.name)(...)`.")
        }
        if let expected, expected != output { throw expressions.refuse(invocation.call, "This answer is \(output), not \(expected).") }
        guard reader.holding.handlers[name] == nil else {
            throw expressions.refuse(invocation.call,
                "The process awaits `\(name)`'s answers, so no `@Outputs(of: \\Self.\(name))` method takes them.")
        }
        let item = CodeBlockItemSyntax(item: .expr(ExprSyntax(TryExprSyntax(expression: ExprSyntax(invocation.call.trimmed)))))
        let region = [item]
        var site = ProcessReader.Site(step: regionMethod(region, name: regionName()), result: try regionResult(region), kept: kept,
            calls: calls + [[]], region: region, frame: frame, exit: exit)
        let typeName = family.name.contains(".") ? family.name : held.member.model.name.swift + "." + family.name
        site.answer = .init(member: name, call: name + "." + invocation.name, span: expressions.span(invocation.call), type: output,
                            syntax: TypeSyntax(IdentifierTypeSyntax(name: .identifier(typeName))))
        sites.append(site)
        return .site(sites.count - 1)
    }

    /// A service call waits like a step: the step the gate wrote for it, which gives any answer.
    mutating func serviceWait(
        _ invocation: Gate.AwaitedCall, step: FunctionDeclSyntax, kept: ProcessReader.Kept?, exit: ProcessReader.Exit,
        expecting expected: ModelType?, caught: ProcessReader.Kept? = nil
    ) throws(Refusal) -> ProcessReader.Next {
        if inFamily {
            throw expressions.refuse(invocation.call, "A process family can't make service calls yet. Give the call its own process.")
        }
        let result = try reader.result(of: step)
        if let expected, result.given != expected {
            throw expressions.refuse(invocation.call, "This procedure must give \(expected).")
        }
        if caught != nil {
            // The gate wrote the step: it gives the pair (reply, error).
        } else if let kept {
            guard let given = result.given, kept.conditional == given.isOptional else {
                throw expressions.refuse(invocation.call, "Keep the service's reply with `let`.")
            }
        } else if case .decision = exit {
            guard result.given == .bool else {
                throw expressions.refuse(invocation.call, "Test a service call that answers `Bool`, or keep its answer with `let`.")
            }
        } else if result.given != nil {
            throw expressions.refuse(invocation.call, "A service replies to this request: keep the reply with `let`.")
        }
        let arguments = try reader.arguments(step, invocation.call)
        var site = ProcessReader.Site(step: step, result: result, kept: kept, calls: calls + [arguments], frame: frame, exit: exit)
        site.service = true
        site.caught = caught
        sites.append(site)
        return .site(sites.count - 1)
    }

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
        guard Gate.AwaitedCalls(in: loop.body).foundAwait else {
            throw expressions.refuse(loop.forKeyword, "Each iteration of a process loop must await a step.")
        }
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
        let owner = Name(name, tla: try ModelReader.rename(procedure.attributes, expressions))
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
        frame = (owner, next)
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
        if let service = reader.serviceCalls[invocation.call.id] {
            if let failure = service.failure {
                throw expressions.refuse(invocation.call, "`\(invocation.name)` can fail with `\(failure.type)`. Send the request "
                    + "as the first line of a `do`, and catch the error: a process that lets the error escape is not checked yet.")
            }
            return try serviceWait(invocation, step: service.checked, kept: kept, exit: exit, expecting: expected)
        }
        if let receiver = invocation.receiver, let held = reader.holding.owned[receiver.text], held.queues == nil, held.copies == nil {
            return try ownedWait(invocation, held: held, kept: kept, exit: exit, expecting: expected)
        }
        if invocation.receiver != nil { return try linkedWait(invocation, kept: kept, exit: exit, expecting: expected) }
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
