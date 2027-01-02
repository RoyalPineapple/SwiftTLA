import SwiftParser
import SwiftSyntax
import SwiftTLACheckedModel

/// Step bodies to checked statements.
struct StmtReader {
    let expressions: ExprReader
    /// The owned members a body can call, and the methods that take their outputs.
    var holding = Holding()
    /// For each helper of the model, by position: the fields it reads and whether it can stop the
    /// program, through the helpers it calls too. Set once every helper is read.
    var helpers: [HelperFacts] = []
    var mutations: [String: MutatingHelper] = [:]
    var expanding: Set<String> = []

    /// A step's statements keep the order they are written in, member calls and their output handlers included.
    func read(_ block: CodeBlockItemListSyntax, _ scope: inout Scope, skipping: Int = 0) throws(Refusal) -> [Stmt] {
        try readBody(block, &scope, skipping: skipping, returning: nil).statements
    }

    /// Read each source statement once. A dispatch binds its reply in each arm,
    /// so the checked suffix (including the process exit) belongs inside each arm.
    struct Block {
        var prefix: [Stmt] = []
        var assigned = false
        var calls: [(prefix: [Stmt], call: ReplyDispatch)] = []

        func followed(by suffix: [Stmt]) -> [Stmt] {
            var result = prefix + suffix
            for (before, call) in calls.reversed() {
                result = before + call.followed(by: result)
            }
            return result
        }
    }

    func statements<Items: Sequence>(_ items: Items, _ scope: inout Scope, step: Bool = false) throws(Refusal) -> Block
    where Items.Element == CodeBlockItemSyntax {
        var block = Block()
        var progress = Progress(helpers: helpers)
        let items = Array(items)
        for (offset, item) in items.enumerated() {
            var reply: ReplyDispatch?
            var read: [Stmt]
            var attempt = scope
            do throws(Refusal) {
                // A `return` inside an `if` or `switch` ends the whole call, so what follows that statement must not
                // run on its path. Only the top-level forms below say so; refuse the rest rather than run what follows.
                if offset + 1 < items.count, !Self.exitsEarly(item), let nested = Self.nestedReturn(in: Syntax(item)) {
                    throw expressions.refuse(nested, "This `return` ends the call from inside a nested block, with "
                        + "statements after that block. Write it as `guard condition else { return }` at the top of the body.")
                }
                if let exit = try earlyExit(item, then: items[(offset + 1)...], &attempt, step: step) {
                    read = exit
                } else {
                    read = try statement(item, &attempt, reply: &reply)
                }
                scope = attempt
            } catch {
                // Translate first. Only what the gate cannot translate, in the action's own body, runs untranslated.
                guard step, !error.saysTheSwiftIsWrong,
                      let rest = untranslated(items[offset...], scope) else { throw error }
                read = [rest]
                reply = nil
            }
            if step, let late = Self.lateWhen(read, &progress, choices: false) {
                if scope.roomWaits.contains(late.span) { throw Refusal(message: Self.sendAfterAssignment, span: late.span) }
                let at = expressions.span(item)
                guard late.span.file != at.file || !at.utf8.contains(late.span.utf8.lowerBound) else { throw late }
                throw Refusal(message: "This call can say no, and the step has already changed the model above it: "
                    + "Swift makes those changes before the call says no. Call it before the first change, or test "
                    + "its condition at the top with `try #when`.", span: at)
            }
            if let reply {
                block.calls.append((block.prefix, reply))
                block.prefix = []
            } else {
                block.prefix += read
            }
            if Self.exitsEarly(item) { break }
            if case .untranslated? = read.last { break }
        }
        block.assigned = progress.assigned
        return block
    }

    /// `guard condition else { return }` and `if condition { return }` in a body that gives no value.
    /// Swift runs the rest only when the guard holds, so the rest is the arm of a branch whose other
    /// arm changes nothing. It is not a refusal: the call returns normally, as the app sees it.
    static func exitsEarly(_ item: CodeBlockItemSyntax) -> Bool {
        if let check = item.item.as(GuardStmtSyntax.self) { return onlyReturns(check.body.statements) }
        let expression = item.item.as(ExpressionStmtSyntax.self)?.expression ?? item.item.as(ExprSyntax.self)
        if let test = expression?.as(IfExprSyntax.self), test.elseBody == nil { return onlyReturns(test.body.statements) }
        return false
    }

    /// A bare `return` anywhere inside `node`, outside closures and nested functions.
    static func nestedReturn(in node: Syntax) -> ReturnStmtSyntax? {
        if node.is(ClosureExprSyntax.self) || node.is(FunctionDeclSyntax.self) { return nil }
        if let returned = node.as(ReturnStmtSyntax.self), returned.expression == nil { return returned }
        for child in node.children(viewMode: .sourceAccurate) { if let found = nestedReturn(in: child) { return found } }
        return nil
    }

    /// A block that ends in a bare `return`, with no other `return` before it: `{ return }` or `{ y = 9; return }`.
    private static func onlyReturns(_ statements: CodeBlockItemListSyntax) -> Bool {
        guard let returned = statements.last?.item.as(ReturnStmtSyntax.self), returned.expression == nil else { return false }
        return statements.dropLast().allSatisfy { nestedReturn(in: Syntax($0)) == nil }
    }

    /// The statements of an early exit before its `return`.
    private func exitArm(_ statements: CodeBlockItemListSyntax, _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        try scope.block { (inner: inout Scope) throws(Refusal) in
            try self.statements(statements.dropLast(), &inner, step: false).followed(by: [])
        }
    }

    private func earlyExit(
        _ item: CodeBlockItemSyntax, then rest: ArraySlice<CodeBlockItemSyntax>, _ scope: inout Scope, step: Bool
    ) throws(Refusal) -> [Stmt]? {
        guard Self.exitsEarly(item) else { return nil }
        let remaining = { (inner: inout Scope) throws(Refusal) -> [Stmt] in
            try statements(rest, &inner, step: step).followed(by: [])
        }
        if let check = item.item.as(GuardStmtSyntax.self) {
            let exit = try exitArm(check.body.statements, &scope)
            return try scope.block { (inner: inout Scope) throws(Refusal) in
                try conditions(Array(check.conditions)[...], remaining, exit, &inner)
            }
        }
        // `if condition { return }`: the rest runs when the condition is false.
        let expression = item.item.as(ExpressionStmtSyntax.self)?.expression ?? item.item.as(ExprSyntax.self)
        guard let test = expression?.as(IfExprSyntax.self), test.conditions.count == 1,
              case .expression(let condition) = test.conditions.first!.condition else {
            throw expressions.refuse(item, "Write an early exit as `guard condition else { return }`.")
        }
        let at = expressions.span(item)
        let read = try expressions.read(condition, &scope, expecting: .bool)
        guard read.type == .bool else { throw expressions.refuse(condition, "A condition must give a Bool.") }
        let exit = try exitArm(test.body.statements, &scope)
        let then = try scope.block { (inner: inout Scope) throws(Refusal) in try remaining(&inner) }
        return [.branch(read, then: exit, else: then, at)]
    }

    /// `step` is set for the top of an action's body: every refusal there comes before the first write
    /// (`lateWhen`), and a refusal that a call brings in, from a member's action or its holder's `@Outputs(of:)`
    /// method, is reported at the call.
    func readBody(_ block: CodeBlockItemListSyntax, _ scope: inout Scope, step: Bool = false, skipping: Int,
                  returning type: ModelType?) throws(Refusal) -> (statements: [Stmt], result: Expr?) {
        try scope.block { (inner: inout Scope) throws(Refusal) -> ([Stmt], Expr?) in
            let read = try statements(block.dropFirst(skipping).dropLast(type == nil ? 0 : 1), &inner, step: step)
            let result = read.followed(by: [])
            guard let type else { return (result, nil) }
            guard let returned = block.last?.item.as(ReturnStmtSyntax.self)?.expression else {
                throw expressions.refuse(block, "End the action with its typed return value.")
            }
            let value = try expressions.read(returned, &inner, expecting: type)
            guard value.type == type else { throw expressions.refuse(returned, "Return a value of type \(type).") }
            if step, read.assigned, Progress(helpers: helpers).asks(value) {
                throw Refusal(Self.enabledAfterAssignment, span: expressions.span(returned), evidence: .writeOrder)
            }
            return (result, value)
        }
    }

    static func method(of call: FunctionCallExprSyntax) -> String {
        call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text ?? call.calledExpression.trimmedDescription
    }

    /// An in-place run has no copy to roll back to, cannot fork a choice and cannot ask an assertion first.
    /// Use the same write ordering as carried calls, including inlined helpers.
    static func canRunInPlace(_ body: [Stmt], allowingPicks: Bool = false) -> Bool {
        var progress = Progress()
        return lateWhen(body, &progress, inPlace: true, allowingPicks: allowingPicks) == nil
    }

    /// Why `body` cannot run in place, if it cannot.
    static func inPlaceRefusal(_ body: [Stmt], receiving queue: FieldID? = nil) -> Refusal? {
        var progress = Progress()
        // The driver commits the dequeue only after receiver admission. The
        // formal step binds the head earlier so the receiver can read it.
        guard let queue, let index = body.firstIndex(where: { statement in
            guard case .assign(queue, let value, _) = statement,
                  case .apply(.arrayRemovingFirst, let inputs) = value.kind,
                  case .field(queue) = inputs[0].kind else { return false }
            return true
        }) else { return lateWhen(body, &progress, inPlace: true) }
        var receiver = body
        receiver.remove(at: index)
        return lateWhen(receiver, &progress, inPlace: true)
    }

    /// Where `body` first makes a request answered in place, on any path.
    static func firstRequest(in body: [Stmt]) -> SourceSpan? {
        for statement in body {
            switch statement {
            case .request(_, _, let at): return at
            case .branch(_, let yes, let no, _): if let found = firstRequest(in: yes) ?? firstRequest(in: no) { return found }
            default: continue
            }
        }
        return nil
    }

    /// An output handler may call a guarded step under exactly the guard the step checks.
    /// Compare resolved fields and values, so a similarly named field of another member cannot match.
    static func sameTest(_ left: Expr, _ right: Expr) -> Bool {
        guard left.type == right.type else { return false }
        switch (left.kind, right.kind) {
        case (.apply(let a, let x), .apply(let b, let y)):
            return a == b && x.count == y.count && zip(x, y).allSatisfy(sameTest)
        case (.setLiteral(let x), .setLiteral(let y)), (.arrayLiteral(let x), .arrayLiteral(let y)):
            return x.count == y.count && zip(x, y).allSatisfy(sameTest)
        case (.recordField(let x, let a), .recordField(let y, let b)):
            return a == b && sameTest(x, y)
        default: return left.kind == right.kind
        }
    }

    /// How far a step has got: whether it has changed the model, which fields it has written, and the tests it made
    /// before its first change. A later `#when` that repeats one of those tests, on fields the step has not written
    /// since, cannot fail: that is how a step checks a second member's condition at the top and then calls it.
    struct Progress {
        let helpers: [HelperFacts]
        init(helpers: [HelperFacts] = [], waits: Set<SourceSpan> = []) {
            self.helpers = helpers
            self.waits = waits
        }

        func asks(_ value: Expr) -> Bool {
            value.asksEnabledness || value.calledHelpers.contains {
                helpers.indices.contains($0) && helpers[$0].asksEnabledness
            }
        }

        var assigned = false
        /// Whether a request to a service came before: its refusals get the message that says so.
        var asked = false
        /// The places written so far: a field, then the record properties down to what changed. A member's step
        /// writes its holder's field as a whole record with one property replaced, and its place is that property.
        var written: Set<[Int]> = []
        var tested: [Expr] = []
        /// The `#when(false)` a process turn's `return .pending` reads as: a wait, not a refusal, so it may follow a write.
        var waits: Set<SourceSpan> = []

        func proves(_ test: Expr) -> Bool {
            test.calledHelpers.isEmpty && !Self.readsLocal(test)
                && Self.places(read: test).allSatisfy { read in
                    written.allSatisfy { !$0.starts(with: read) && !read.starts(with: $0) }
                }
                && tested.contains { StmtReader.sameTest($0, test) }
        }

        /// One unconditional, non-overlapping change proves that no successful
        /// service response can stutter. A later write on either branch invalidates it.
        static func mustMove(_ body: [Stmt]) -> Bool {
            for (index, statement) in body.enumerated() {
                guard case .assign(let field, let rhs, _) = statement else { continue }
                let (path, value) = assignment(field, rhs)
                guard case .apply(let op, let inputs) = value.kind,
                      let source = inputs.first, place(of: source) == path else { continue }
                switch op {
                case .intAdd, .intSubtract:
                    guard case .int(let delta) = inputs[1].kind, delta != 0 else { continue }
                case .arrayRemovingFirst: break
                default: continue
                }
                var other = Progress()
                for (offset, candidate) in body.enumerated() where offset != index { other.write(candidate) }
                if !other.written.contains(where: { $0.starts(with: path) || path.starts(with: $0) }) { return true }
            }
            return false
        }

        private static func assignment(_ field: FieldID, _ rhs: Expr) -> ([Int], Expr) {
            var place = [field.index], value = rhs
            while case .recordWith(let base, let property, let inner) = value.kind, Self.place(of: base) == place {
                place.append(property)
                value = inner
            }
            return (place, value)
        }

        mutating func write(_ statement: Stmt) {
            switch statement {
            case .assign(let field, let value, _): written.insert(Self.assignment(field, value).0)
            case .branch(_, let then, let otherwise, _): (then + otherwise).forEach { write($0) }
            case .untranslated(let rest): rest.writes.forEach { written.insert([$0]) }
            case .when, .assertion, .local, .pick, .send, .request: break
            }
        }

        /// `field.a.b` as `[field, a, b]`; nil for anything else.
        private static func place(of expression: Expr) -> [Int]? {
            switch expression.kind {
            case .field(let id): [id.index]
            case .recordField(let base, let property): place(of: base).map { $0 + [property] }
            default: nil
            }
        }

        private static func places(read expression: Expr) -> [[Int]] {
            if let place = place(of: expression) { return [place] }
            return expression.children.flatMap(places(read:))
        }

        /// A local can stand for another value each time an inlined call binds it, so a test of one proves nothing.
        private static func readsLocal(_ expression: Expr) -> Bool {
            if case .local = expression.kind { return true }
            return expression.children.contains(where: readsLocal)
        }
    }

    static func lateWhen(
        _ body: [Stmt], _ progress: inout Progress, knownTrue: Expr? = nil, inPlace: Bool = false, choices: Bool = true,
        allowingPicks: Bool = false
    ) -> Refusal? {
        for (index, statement) in body.enumerated() {
            // `isEnabled` asks about the state the step started in. After a write Swift would ask about the
            // half-changed one, so the question comes before the first write, like a `#when`.
            if progress.assigned {
                let own: [Expr] = if case .branch(let test, _, _, _) = statement { [test] } else { statement.expressions }
                if own.contains(where: progress.asks) {
                    return Refusal(enabledAfterAssignment, span: statement.span, evidence: .writeOrder)
                }
            }
            switch statement {
            case .pick(_, let values, let at):
                // A run in place tries the next value when a run is refused, which leaves nothing written.
                if inPlace && !allowingPicks { return Refusal(message: "A choice requires separate successors.", span: at) }
                // An empty choice says no, so one that can be empty comes before the first write like any refusal.
                if progress.assigned, choices || !Self.neverEmpty(values) {
                    return Refusal(choiceAfterAssignment, span: at, evidence: .writeOrder)
                }
            case .when(_, let at) where progress.waits.contains(at):
                continue
            case .when(let test, let at):
                // An inlined call binds its arguments before the guard. Those bindings
                // cannot invalidate the enclosing branch condition. A field write can.
                if let knownTrue, sameTest(knownTrue, test), body[..<index].allSatisfy({
                    if case .local = $0 { return true }
                    return false
                }) { continue }
                if !progress.assigned { progress.tested.append(test); continue }
                if progress.asked { return refusalAfterRequest(in: [.request(nil, nil, at), statement]) }
                if !progress.proves(test) { return Refusal(whenAfterAssignment, span: at, evidence: .writeOrder) }
            case .assign, .send, .untranslated:
                progress.assigned = true
                progress.write(statement)
            case .request:
                // The service already did what was asked, as if the step had written: no refusal may follow. A run in
                // place takes the gateway's one reply, so a request is no choice there.
                progress.assigned = true
                progress.asked = true
            case .local: break
            case .assertion:
                // The model's `assert` stops a step in place at a false assertion, and a check records it.
                break
            case .branch(let test, let then, let otherwise, _):
                var inThen = progress
                var inElse = progress
                if let found = lateWhen(then, &inThen, knownTrue: test, inPlace: inPlace, choices: choices,
                                        allowingPicks: allowingPicks)
                    ?? lateWhen(otherwise, &inElse, inPlace: inPlace, choices: choices, allowingPicks: allowingPicks) {
                    return found
                }
                progress.assigned = inThen.assigned || inElse.assigned
                progress.asked = inThen.asked || inElse.asked
                progress.written = inThen.written.union(inElse.written)
            }
        }
        return nil
    }

    /// The first refusal that can follow a request answered in place, on some path through `body`. The service already
    /// did what was asked, and a step that says no afterwards cannot take that back, whether it runs on a copy or not.
    static func refusalAfterRequest(in body: [Stmt]) -> Refusal? {
        var asked = false
        return refusalAfterRequest(body, &asked)
    }

    private static func refusalAfterRequest(_ body: [Stmt], _ asked: inout Bool) -> Refusal? {
        for statement in body {
            switch statement {
            case .request: asked = true
            case .when(_, let at) where asked:
                return Refusal(message: "This can say no after a request to a service, which the service already answered. "
                    + "Make every `try #when` come before the request.", span: at)
            case .pick(_, let values, let at) where asked:
                // An empty choice says no too.
                if case .arrayLiteral(let members) = values.kind, !members.isEmpty { continue }
                return Refusal(message: "Choose with `#oneOf` before the request to a service: an empty choice says no, "
                    + "and the service already answered.", span: at)
            case .branch(_, let yes, let no, _):
                var inYes = asked
                var inNo = asked
                if let found = refusalAfterRequest(yes, &inYes) ?? refusalAfterRequest(no, &inNo) { return found }
                asked = inYes || inNo
            case .when, .pick, .assign, .send, .local, .assertion, .untranslated: break
            }
        }
        return nil
    }

    static let earlyBreak =
        "`break` here skips the rest of its case. Write the rest under `if`/`else`; `break` ends a case only where nothing follows it."

    /// Whether nothing follows `item` in its `switch` case on its path, so `break` there does nothing. Each block from
    /// the `break` up to the case is the last statement of the block around it, through `if` and `else` arms only.
    static func breakEndsCase(_ item: CodeBlockItemSyntax) -> Bool {
        var statement = Syntax(item)
        while let list = statement.parent?.as(CodeBlockItemListSyntax.self), list.last?.id == statement.id {
            if list.parent?.is(SwitchCaseSyntax.self) == true { return true }
            guard let block = list.parent?.as(CodeBlockSyntax.self), var branch = block.parent?.as(IfExprSyntax.self) else { return false }
            // An `else if` is the else arm of the `if` before it.
            while let outer = branch.parent?.as(IfExprSyntax.self) { branch = outer }
            var enclosing = Syntax(branch)
            if let wrapped = enclosing.parent?.as(ExpressionStmtSyntax.self) { enclosing = Syntax(wrapped) }
            guard let next = enclosing.parent?.as(CodeBlockItemSyntax.self) else { return false }
            statement = Syntax(next)
        }
        return false
    }

    static let enabledAfterAssignment = Refusal.Reason.enabledAfterWrite

    static let refusalAfterAnswer =
        "This turn reads a service's answer, and then it can say no: the app keeps that answer, so the turn would say no "
        + "to it again on every try, where a check tries the other answers. Decide with the answer instead, with `if`, "
        + "and ask again in a later turn."

    static let sendAfterAssignment =
        "This send waits for room in the copy's mailbox, and the step has already changed the model above it: Swift "
        + "makes those changes before the send waits. Send before the first change; a copy this step has just inserted "
        + "has room for as many sends as its capacity."

    static let choiceAfterAssignment = Refusal.Reason.choiceAfterWrite

    /// Whether `values` has a member in every state: a literal list or range, every case of an enum, the subsets of a set.
    static func neverEmpty(_ values: Expr) -> Bool {
        switch values.kind {
        case .setLiteral(let members), .arrayLiteral(let members): return !members.isEmpty
        case .allCases: return true
        case .mapped(_, let over, _): return neverEmpty(over)
        case .apply(.powerSet, _): return true
        case .apply(.setUnion, let operands): return operands.contains(where: neverEmpty)
        case .apply(.rangeMembers, let operands), .apply(.rangeArray, let operands):
            return operands.count == 1 && neverEmpty(operands[0])
        case .apply(let shape, let bounds) where shape == .closedRange || shape == .halfOpenRange:
            guard bounds.count == 2, case .int(let low) = bounds[0].kind, case .int(let high) = bounds[1].kind else { return false }
            return shape == .closedRange ? low <= high : low < high
        default: return false
        }
    }

    static let refusingOutputs =
        "An `@Outputs(of:)` method cannot say no to a member's turn: the member has already changed the model when it "
        + "speaks. Take the output without `try #when`, or call a member's action that always runs."

    static let whenAfterAssignment = Refusal.Reason.whenAfterWrite

    func statement(_ item: CodeBlockItemSyntax, _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        var reply: ReplyDispatch?
        return try statement(item, &scope, reply: &reply)
    }

    private func statement(_ item: CodeBlockItemSyntax, _ scope: inout Scope, reply: inout ReplyDispatch?) throws(Refusal) -> [Stmt] {
        let at = expressions.span(item)
        // A `#oneOf` inside an assignment or a call picks before the statement: the pick is not a write.
        if let expression = item.item.as(ExprSyntax.self), !expression.is(IfExprSyntax.self), !expression.is(SwitchExprSyntax.self),
           !Self.decidesWhatRuns(Syntax(expression)) {
            let picks = try nestedChoices(in: Syntax(expression), &scope)
            if !picks.isEmpty { return picks + (try statement(item, &scope)) }
        }
        // `x = queue.removeFirst()` and `let x = ...`: take the value first, then shorten the array, as Swift does.
        if let taken = try takenValues(item, &scope), !taken.isEmpty { return taken + (try statement(item, &scope)) }
        if let declaration = item.item.as(VariableDeclSyntax.self) {
            guard declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.bindings.count == 1, let binding = declaration.bindings.first,
                let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text, let value = binding.initializer?.value
            else { throw expressions.refuse(item, .localShape) }
            var expected: ModelType?
            if let annotation = binding.typeAnnotation { expected = try TypeReader(expressions: expressions).read(annotation.type) }
            if let pick = try choice(value, as: name, expecting: expected, &scope) { return pick.statements }
            if let made = try memberValue(value, binding: name, reply: &reply, &scope) {
                guard expected == nil || made.value.type == expected else {
                    throw expressions.refuse(value, "This action returns \(made.value.type), not \(expected.map { "\($0)" } ?? "").")
                }
                return made.statements + [.local(scope.bind(name, made.value.type, at: at), made.value, at)]
            }
            if let reply {
                guard expected == nil || expected == reply.type else {
                    throw expressions.refuse(value, "Keep the receiver's own reply type.")
                }
                return reply.followed(by: [])
            }
            let read = try expressions.read(value, &scope, expecting: expected)
            return [.local(scope.bind(name, read.type, at: at), read, at)]
        }
        var expression = item.item.as(ExprSyntax.self)
        if let wrapped = item.item.as(ExpressionStmtSyntax.self) { expression = wrapped.expression }
        if item.item.is(BreakStmtSyntax.self) {
            guard Self.breakEndsCase(item) else { throw expressions.refuse(item, Self.earlyBreak) }
            return []
        }
        if let check = item.item.as(GuardStmtSyntax.self) {
            // `guard condition else { throw reason }` is `#when(condition)` with the author's own error. The error is
            // for the application: the model's meaning is the condition alone.
            guard let condition = Gate.refusalCondition(check) else { throw expressions.refuse(check, Gate.refusalShape) }
            if let problem = Gate.refusalProblem(check) { throw expressions.refuse(check, problem) }
            return [.when(try expressions.read(condition, &scope, expecting: .bool), at)]
        }
        if item.item.is(ThrowStmtSyntax.self) { throw expressions.refuse(item, Gate.refusalShape) }
        if item.item.is(ForStmtSyntax.self) || item.item.is(WhileStmtSyntax.self) || item.item.is(RepeatStmtSyntax.self) {
            throw expressions.refuse(item, .loopInStep)
        }
        guard var expression else { throw expressions.refuse(item, "This kind of statement is not in the subset.") }
        if let attempt = expression.as(TryExprSyntax.self), let mark = attempt.questionOrExclamationMark {
            throw expressions.refuse(attempt, .optionalTry("try" + mark.text))
        }
        if let attempt = expression.as(TryExprSyntax.self) { expression = attempt.expression }
        if expression.as(FunctionCallExprSyntax.self)?.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
            == "forEach" {
            throw expressions.refuse(item, .loopInStep)
        }

        if let macro = expression.as(MacroExpansionExprSyntax.self), macro.macroName.text == Vocabulary.when {
            guard let condition = Gate.whenCondition(macro) else {
                throw expressions.refuse(macro, "Write `try #when(condition)` or `try #when(condition, \"reason\")`.")
            }
            // The reason is text for the application; the model's meaning is the condition alone.
            return [.when(try expressions.read(condition, &scope, expecting: .bool), at)]
        }
        let namesAssert = mutations["assert"] != nil || scope.helpers.contains(where: { $0.name == "assert" })
            || scope.specializations.templates["assert"] != nil
        if let call = expression.as(FunctionCallExprSyntax.self), let assertion = Gate.Assertion(expression, modelNamesAssert: namesAssert),
           call.calledExpression.is(DeclReferenceExprSyntax.self) || expressions.swiftMember(call.calledExpression, named: "assert", in: scope) {
            switch assertion {
            case .shadowed where mutations["assert"]?.isMutating == true: break
            case .shadowed: throw expressions.refuse(call.calledExpression, Gate.Assertion.shadowedMessage)
            case .malformed: throw expressions.refuse(call, Gate.Assertion.malformedMessage)
            case .qualified: throw expressions.refuse(call, Gate.Assertion.qualifiedMessage)
            case .site(let condition):
                let test = try expressions.read(condition, &scope, expecting: .bool)
                guard test.type == .bool else { throw expressions.refuse(condition, "An assertion checks a Boolean condition.") }
                return [.assertion(test, at)]
            }
        }
        if let call = expression.as(FunctionCallExprSyntax.self), let request = Gate.InPlaceRequest.request(call, in: expressions.requests) {
            guard request.reply == nil else {
                throw expressions.refuse(call, "Keep the service's reply with `let reply = \(call.trimmedDescription)`.")
            }
            return try requestArguments(call, request, &scope) + [.request(nil, nil, at)]
        }
        if let call = expression.as(FunctionCallExprSyntax.self), let body = try mutation(call, &scope) { return body }
        if let call = expression.as(FunctionCallExprSyntax.self), let output = try expressions.output(call, &scope) {
            do {
                let list = Expr.field(output.field, .array(output.value.type), at: at)
                var append = try Expr.apply(.arrayAppending, [list, output.value], at: at)
                if holding.coveredByResponse {
                    append.reservation = .covered
                }
                return [.assign(output.field, append, at)]
            } catch { throw expressions.refuse(call, error.description) }
        }
        if let branch = expression.as(IfExprSyntax.self) { return try self.branch(branch, &scope) }
        if let choice = expression.as(SwitchExprSyntax.self) { return try switchStatement(choice, &scope) }
        if let call = expression.as(FunctionCallExprSyntax.self), let carried = try memberCall(call, &scope) {
            scope.carriedAssertions?.formUnion(carried.flatMap(\.assertionSites))
            return carried
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self), let changed = try copyChange(infix, &scope) { return changed }
        // `d[k] = nil` takes the key out, whatever the values are.
        if let infix = expression.as(InfixOperatorExprSyntax.self), infix.operator.is(AssignmentExprSyntax.self),
            infix.rightOperand.is(NilLiteralExprSyntax.self), let keyed = infix.leftOperand.as(SubscriptCallExprSyntax.self),
            keyed.arguments.count == 1, let only = keyed.arguments.first, only.label == nil {
            let target = try place(keyed.calledExpression, &scope)
            if case .dictionary(let key, _) = target.type {
                return [try change(target, .dictRemoving, [try expressions.read(only.expression, &scope, expecting: key)], infix, at)]
            }
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self) {
            let target = try place(infix.leftOperand, &scope)
            let compound = infix.operator.as(BinaryOperatorExprSyntax.self).flatMap { Subset.compound[$0.operator.text] }
            if infix.operator.is(AssignmentExprSyntax.self) || compound != nil {
                if compound == nil, target.path.isEmpty,
                   let reply = try request(infix.rightOperand, as: "_", expecting: target.type, &scope) {
                    return reply.statements + [.assign(target.id, reply.value, at)]
                }
                let operand = try expressions.read(infix.rightOperand, &scope, expecting: target.type)
                do {
                    let whole = try target.replacing { (old: Expr) throws(Expr.Malformed) in
                        // `x += e` is the operation applied to what the place holds now.
                        if let compound { try Expr.apply(compound, [old, operand], at: at) } else { operand }
                    }
                    return [.assign(target.id, whole, at)]
                } catch {
                    throw expressions.refuse(infix, .typeMismatch(error.description))
                }
            }
        }
        // `place.insert(x)` and its kin: the place gets the value the operation gives.
        if let call = expression.as(FunctionCallExprSyntax.self), let access = call.calledExpression.as(MemberAccessExprSyntax.self),
            let base = access.base, call.trailingClosure == nil {
            let name = access.declName.baseName.text
            // `self.name(...)` that no earlier reading took is a call to a method the model does not have as a helper.
            if base.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
                throw expressions.refuse(call, .unknownCall(name))
            }
            let target = try place(base, &scope)
            do {
                let labels = call.arguments.map { $0.label?.text }
                let arguments = call.arguments.map(\.expression)
                switch (target.type, name, labels) {
                case (.array, "swapAt", [nil, nil]):
                    let i = try expressions.read(arguments[0], &scope, expecting: .int)
                    let j = try expressions.read(arguments[1], &scope, expecting: .int)
                    // Evaluate both arguments before either subscript. Check the first
                    // subscript first, and read both values from the original array.
                    let (leftID, rightID) = scope.block { inner in
                        (inner.bind("leftIndex", .int, at: i.span), inner.bind("rightIndex", .int, at: j.span))
                    }
                    let changed = try target.replacing { (old: Expr) throws(Expr.Malformed) in
                        let x = Expr.local(leftID, .int, at: i.span), y = Expr.local(rightID, .int, at: j.span)
                        let left = try Expr.apply(.arraySubscript, [old, x], at: at)
                        let right = try Expr.apply(.arraySubscript, [old, y], at: at)
                        let first = try Expr.apply(.arraySetting, [old, y, left], at: at)
                        let both = try Expr.apply(.arraySetting, [first, x, right], at: at)
                        return .binding(leftID, value: i, body: .binding(rightID, value: j, body: both, at: at), at: at)
                    }
                    return [.assign(target.id, changed, at)]
                case (.array, "append", ["contentsOf"]):
                    let contents = try expressions.read(arguments[0], &scope, expecting: target.type)
                    return [try change(target, .arrayConcat, [contents], call, at)]
                case (.dictionary(let key, let value), "updateValue", [nil, "forKey"]):
                    let new = try expressions.read(arguments[0], &scope, expecting: value)
                    let index = try expressions.read(arguments[1], &scope, expecting: key)
                    return [try change(target, .dictSetting, [index, new], call, at)]
                case (.bool, "toggle", []): return [try change(target, .not, [], call, at)]
                case (.array, "removeFirst", []): return [try change(target, .arrayRemovingFirst, [], call, at)]
                case (.array, "removeLast", []): return [try change(target, .arrayRemovingLast, [], call, at)]
                case (.array, "remove", ["at"]):
                    return [try change(target, .arrayRemovingAt, [try expressions.read(arguments[0], &scope, expecting: .int)], call, at)]
                case (.array(let element), "insert", [nil, "at"]):
                    let value = try expressions.read(arguments[0], &scope, expecting: element)
                    return [try change(target, .arrayInserting, [value, try expressions.read(arguments[1], &scope, expecting: .int)], call, at)]
                case (.dictionary(let key, _), "removeValue", ["forKey"]):
                    return [try change(target, .dictRemoving, [try expressions.read(arguments[0], &scope, expecting: key)], call, at)]
                default: break
                }
                guard call.arguments.count == 1, let only = call.arguments.first, only.label == nil else {
                    throw expressions.refuse(call, "`.\(name)` as a statement is not in the subset.")
                }
                if ["insert", "remove"].contains(name), case .set(let element) = target.type {
                    let member = try expressions.read(only.expression, &scope, expecting: element)
                    let one = try Expr.setLiteral([member], of: element, at: member.span)
                    let op: Op = name == "insert" ? .setUnion : .setSubtracting
                    let changed = try target.replacing { (old: Expr) throws(Expr.Malformed) in try .apply(op, [old, one], at: at) }
                    return [.assign(target.id, changed, at)]
                }
                guard let op = Subset.mutation(name, on: target.type) else {
                    throw expressions.refuse(access.declName, "`.\(name)(...)` as a statement on \(target.type) is not in the subset.")
                }
                let operand = try expressions.read(only.expression, &scope, expecting: op == .arrayAppending ? target.type.element : target.type)
                let changed = try target.replacing { (old: Expr) throws(Expr.Malformed) in try .apply(op, [old, operand], at: at) }
                return [.assign(target.id, changed, at)]
            } catch let error as Expr.Malformed {
                throw expressions.refuse(call, .typeMismatch(error.description))
            } catch let error as Refusal {
                throw error
            } catch { throw expressions.refuse(call, "This statement is not in the subset.") }
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
            let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text {
            throw expressions.refuse(call, .unknownCall(name))
        }
        throw expressions.refuse(item, "This kind of statement is not in the subset.")
    }

    /// `service.request(...)`, a request answered in place, where its reply is kept or tested: every reply of the
    /// request in a check. The arguments go to the service; the check does not read them.
    private func request(
        _ value: ExprSyntax, as name: String, expecting type: ModelType?, _ scope: inout Scope
    ) throws(Refusal) -> (statements: [Stmt], value: Expr)? {
        guard let call = value.as(FunctionCallExprSyntax.self),
              let request = Gate.InPlaceRequest.request(call, in: expressions.requests) else { return nil }
        guard request.reply != nil else {
            throw expressions.refuse(call, "This request replies with nothing: make it a statement of its own.")
        }
        guard let replies = request.replies else {
            throw expressions.refuse(call, "A check cannot list this request's replies.")
        }
        let arguments = try requestArguments(call, request, &scope)
        var parser = Parser(replies)
        let literal = ExprSyntax.parse(from: &parser)
        let values = try expressions.read(literal, &scope, expecting: type.map(ModelType.array))
        guard let element = values.type.element, type == nil || element == type else {
            throw expressions.refuse(call, "The request's reply is not of the type this needs.")
        }
        let at = expressions.span(value)
        let id = scope.bind(name, element, at: at)
        return (arguments + [.request(id, values, at)], .local(id, element, at: at))
    }

    /// A request's arguments are values the service reads: each is an expression of the model, read as any other, so
    /// it writes nothing and runs no code of the step's. Each is bound to a local before the request, so that an
    /// argument that traps, such as `10 / (2 - n)`, traps in the check and the export as it does in Swift.
    private func requestArguments(
        _ call: FunctionCallExprSyntax, _ request: Gate.InPlaceRequest, _ scope: inout Scope
    ) throws(Refusal) -> [Stmt] {
        var arguments: [Stmt] = []
        if let closure = call.trailingClosure {
            throw expressions.refuse(closure, "A request's arguments are values: the service cannot run the step's code.")
        }
        for (index, argument) in call.arguments.enumerated() {
            if argument.expression.is(InOutExprSyntax.self) {
                throw expressions.refuse(argument.expression, "A request's arguments are values: the service cannot "
                    + "change the model's state. Pass the value, and keep what the service says in the reply.")
            }
            // A case written `.poetry` names its type through the request's parameter, so it is read against that type,
            // which must be one the model declares.
            let parameter = request.parameters.indices.contains(index) ? request.parameters[index] : nil
            let expected = try parameter.map { (type: TypeSyntax) throws(Refusal) -> ModelType in
                try TypeReader(expressions: expressions).read(type)
            }
            let value = try expressions.read(argument.expression, &scope, expecting: expected)
            let at = expressions.span(argument.expression)
            arguments.append(.local(scope.bind("argument", value.type, at: at), value, at))
        }
        return arguments
    }

    /// Whether `node` holds a part that runs only on some paths: `? :`, an `if` or `switch` value, or the right side
    /// of `&&`, `||` or `??`. A `#oneOf` there is not picked before the statement, and stays refused.
    static func decidesWhatRuns(_ node: Syntax) -> Bool {
        if node.is(TernaryExprSyntax.self) || node.is(UnresolvedTernaryExprSyntax.self) || node.is(IfExprSyntax.self)
            || node.is(SwitchExprSyntax.self) {
            return true
        }
        if let token = node.as(BinaryOperatorExprSyntax.self)?.operator.text, ["&&", "||", "??"].contains(token) { return true }
        return node.children(viewMode: .sourceAccurate).contains { decidesWhatRuns($0) }
    }

    /// The value-giving `a.removeFirst()` and `a.removeLast()` calls inside a statement, outside closures and parts
    /// that run only on some paths. Each reads the end it takes into a local, then shortens the array. The
    /// statement then reads that local where the call was. On an empty array both the read and Swift trap.
    /// `a.removeFirst()` and `a.removeLast()` used for their value. Swift reads a statement left to right, and the
    /// removal changes `a` in the middle of it. Until an ordered reading exists, a removal is accepted only where
    /// nothing else in the statement can read state: the whole value of `let x = ...`, of `x = ...` on a plain
    /// property (or one under a key that is a local, a parameter or a literal), or the one argument of
    /// `b.append(...)` or `b.insert(...)` on another plain property. It reads the end it takes into a local, then
    /// shortens the array; on an empty array both the read and Swift trap.
    private func takenValues(_ item: CodeBlockItemSyntax, _ scope: inout Scope) throws(Refusal) -> [Stmt]? {
        let root: Syntax
        if let expression = item.item.as(ExprSyntax.self) {
            // A bare `a.removeFirst()` statement is a change with no value, read as before.
            if let call = expression.as(FunctionCallExprSyntax.self), Self.takesEnd(call) != nil { return nil }
            root = Syntax(expression)
        } else if let declaration = item.item.as(VariableDeclSyntax.self), let value = declaration.bindings.first?.initializer?.value {
            root = Syntax(value)
        } else { return nil }
        let takes = Self.removals(in: root)
        guard let call = takes.first else { return nil }
        guard takes.count == 1, let base = Self.plainField(call), try wholeValue(call, of: item, base: base, &scope) else {
            throw expressions.refuse(takes[takes.count > 1 ? 1 : 0], Self.removalShape)
        }
        guard scope.picked[call.id] == nil, let name = Self.takesEnd(call) else { return [] }
        let target = try place(ExprSyntax(base), &scope)
        guard case .array(let element) = target.type else { return nil }
        let at = expressions.span(call)
        let array = try expressions.read(ExprSyntax(base), &scope, expecting: target.type)
        do {
            let index = name == "removeFirst" ? Expr.int(0, at: at)
                : try Expr.apply(.intSubtract, [try Expr.apply(.arrayCount, [array], at: at), .int(1, at: at)], at: at)
            let value = try Expr.apply(.arraySubscript, [array, index], at: at)
            let id = scope.bind("taken", element, at: at)
            scope.picked[call.id] = .local(id, element, at: at)
            let shorten = try change(target, name == "removeFirst" ? .arrayRemovingFirst : .arrayRemovingLast, [], call, at)
            return [.local(id, value, at), shorten]
        } catch let error as Expr.Malformed {
            throw expressions.refuse(call, .typeMismatch(error.description))
        } catch let error as Refusal { throw error } catch { throw expressions.refuse(call, "This call is not in the subset.") }
    }

    static let removalShape = "A value taken with `removeFirst()` or `removeLast()` is the whole value of `let x = a.removeFirst()`, "
        + "`x = a.removeFirst()` or `b.append(a.removeFirst())`. Take it on its own line first."

    /// Every value-giving removal in `node`, in source order, outside closures and outside the blocks of an `if` or
    /// `switch`, whose statements are read one by one.
    private static func removals(in node: Syntax) -> [FunctionCallExprSyntax] {
        if node.is(ClosureExprSyntax.self) || node.is(CodeBlockSyntax.self) || node.is(CodeBlockItemListSyntax.self) { return [] }
        var found: [FunctionCallExprSyntax] = []
        if let call = node.as(FunctionCallExprSyntax.self), takesEnd(call) != nil { found.append(call) }
        for child in node.children(viewMode: .sourceAccurate) { found += removals(in: child) }
        return found
    }

    /// `a` or `self.a` as the receiver of the removal.
    private static func plainField(_ call: FunctionCallExprSyntax) -> ExprSyntax? {
        guard let base = call.calledExpression.as(MemberAccessExprSyntax.self)?.base, plainName(base) != nil else { return nil }
        return base
    }

    private static func plainName(_ node: ExprSyntax) -> String? {
        if let reference = node.as(DeclReferenceExprSyntax.self), case .identifier(let name) = reference.baseName.tokenKind { return name }
        if let access = node.as(MemberAccessExprSyntax.self), access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
            return access.declName.baseName.text
        }
        return nil
    }

    /// Whether the removal is the whole value in one of the accepted shapes.
    private func wholeValue(
        _ call: FunctionCallExprSyntax, of item: CodeBlockItemSyntax, base: ExprSyntax, _ scope: inout Scope
    ) throws(Refusal) -> Bool {
        let taken = Self.plainName(base)
        if let declaration = item.item.as(VariableDeclSyntax.self) {
            return declaration.bindingSpecifier.tokenKind == .keyword(.let) && declaration.bindings.count == 1
                && declaration.bindings.first?.initializer?.value.id == ExprSyntax(call).id
        }
        let expression = item.item.as(ExprSyntax.self)
        if let infix = expression?.as(InfixOperatorExprSyntax.self), infix.operator.is(AssignmentExprSyntax.self),
           infix.rightOperand.id == ExprSyntax(call).id {
            var left = infix.leftOperand
            if let keyed = left.as(SubscriptCallExprSyntax.self) {
                guard keyed.arguments.count == 1, let key = keyed.arguments.first?.expression, isInert(key, &scope) else { return false }
                left = keyed.calledExpression
            }
            guard let name = Self.plainName(left) else { return false }
            return name != taken
        }
        if let outer = expression?.as(FunctionCallExprSyntax.self), outer.arguments.count == 1, outer.trailingClosure == nil,
           outer.arguments.first?.expression.id == ExprSyntax(call).id, outer.arguments.first?.label == nil,
           let access = outer.calledExpression.as(MemberAccessExprSyntax.self), ["append", "insert"].contains(access.declName.baseName.text),
           let receiver = access.base, let name = Self.plainName(receiver) {
            return name != taken
        }
        return false
    }

    /// A literal, or a name that is a local or a parameter here: reading it cannot see the removal.
    private func isInert(_ key: ExprSyntax, _ scope: inout Scope) -> Bool {
        if key.is(IntegerLiteralExprSyntax.self) || key.is(BooleanLiteralExprSyntax.self) { return true }
        guard let reference = key.as(DeclReferenceExprSyntax.self), let value = scope.reference(reference.baseName.text, at: expressions.span(key))
        else { return false }
        switch value.kind {
        case .local, .parameter: return true
        default: return false
        }
    }

    private static func takesEnd(_ call: FunctionCallExprSyntax) -> String? {
        guard call.arguments.isEmpty, call.trailingClosure == nil, let access = call.calledExpression.as(MemberAccessExprSyntax.self),
              access.base != nil else { return nil }
        let name = access.declName.baseName.text
        return ["removeFirst", "removeLast"].contains(name) ? name : nil
    }

    /// The picks of the `#oneOf`s written in `node`, in the order written, outside closures, each read once.
    private func nestedChoices(in node: Syntax, _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        if node.is(ClosureExprSyntax.self) { return [] }
        if let macro = node.as(MacroExpansionExprSyntax.self), macro.macroName.text == Vocabulary.oneOf, scope.picked[macro.id] == nil,
           let pick = try choice(ExprSyntax(macro), as: "_", expecting: nil, &scope) {
            scope.picked[macro.id] = pick.value
            return pick.statements
        }
        var result: [Stmt] = []
        for child in node.children(viewMode: .sourceAccurate) { result += try nestedChoices(in: child, &scope) }
        return result
    }

    private func choice(
        _ value: ExprSyntax, as name: String, expecting type: ModelType?, _ scope: inout Scope
    ) throws(Refusal) -> (statements: [Stmt], value: Expr)? {
        if let made = try request(value, as: name, expecting: type, &scope) { return made }
        let attempt = value.as(TryExprSyntax.self)
        guard attempt?.questionOrExclamationMark == nil,
              let choice = (attempt?.expression ?? value).as(MacroExpansionExprSyntax.self),
              choice.macroName.text == Vocabulary.oneOf else { return nil }
        guard choice.arguments.count == 1, let only = choice.arguments.first, only.label == nil, choice.trailingClosure == nil else {
            throw expressions.refuse(choice, "Write `let name = try #oneOf(values)`.")
        }
        let values = try expressions.read(only.expression, &scope, expecting: type.map(ModelType.array))
        guard let element = values.type.element, type == nil || element == type else {
            throw expressions.refuse(only, "Choose from a range, set or array of the value's type.")
        }
        let at = expressions.span(value)
        let id = scope.bind(name, element, at: at)
        return ([.pick(id, values, at)], .local(id, element, at: at))
    }

    private func branch(_ node: IfExprSyntax, _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        var otherwise: [Stmt] = []
        switch node.elseBody {
        case .none: break
        case .codeBlock(let block): otherwise = try read(block.statements, &scope)
        case .ifExpr(let chained): otherwise = try branch(chained, &scope)
        }
        return try scope.block { (inner: inout Scope) throws(Refusal) in
            try conditions(Array(node.conditions)[...], node.body.statements, otherwise, &inner)
        }
    }

    // Only the true arm reaches the next condition. An empty choice there blocks that arm alone.
    private func conditions(
        _ tests: ArraySlice<ConditionElementSyntax>, _ body: CodeBlockItemListSyntax, _ otherwise: [Stmt], _ scope: inout Scope
    ) throws(Refusal) -> [Stmt] {
        try conditions(tests, { (inner: inout Scope) throws(Refusal) -> [Stmt] in try read(body, &inner) }, otherwise, &scope)
    }

    /// The same, with the true arm's statements read by `body` once every condition has bound its names.
    private func conditions(
        _ tests: ArraySlice<ConditionElementSyntax>, _ body: (inout Scope) throws(Refusal) -> [Stmt], _ otherwise: [Stmt],
        _ scope: inout Scope
    ) throws(Refusal) -> [Stmt] {
        guard let only = tests.first else { return try body(&scope) }
        let at = expressions.span(only)
        switch only.condition {
        case .expression(let condition):
            let pick = try choice(condition, as: "_", expecting: .bool, &scope)
            let test = if let pick { pick.value } else { try expressions.read(condition, &scope, expecting: .bool) }
            guard test.type == .bool else { throw expressions.refuse(condition, "A condition must give a Bool.") }
            let then = try conditions(tests.dropFirst(), body, otherwise, &scope)
            return (pick.map(\.statements) ?? []) + [.branch(test, then: then, else: otherwise, at)]
        case .optionalBinding(let binding):
            // `if let x = optional { ... }`: test for a value, then name it inside the arm.
            let pattern = binding.pattern.as(IdentifierPatternSyntax.self)
            guard binding.bindingSpecifier.tokenKind == .keyword(.let), let name = pattern?.identifier.text else {
                throw expressions.refuse(binding, "Write `if let name = optional`.")
            }
            let source = binding.initializer?.value ?? ExprSyntax(DeclReferenceExprSyntax(baseName: .identifier(name)))
            if let picked = try firstOfSet(source, as: name, binding, tests, body, otherwise, &scope) { return picked }
            let pick = try choice(source, as: "_", expecting: nil, &scope)
            let optional = if let pick { pick.value } else { try expressions.read(source, &scope) }
            do {
                let empty = try Expr.apply(.optionalIsNil, [optional], at: at)
                let value = try Expr.apply(.optionalUnwrap, [optional], at: at)
                let then = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                    let id = inner.bind(name, value.type, at: expressions.span(binding))
                    return [.local(id, value, at)] + (try conditions(tests.dropFirst(), body, otherwise, &inner))
                }
                let test = try Expr.apply(.not, [empty], at: at)
                return (pick.map(\.statements) ?? []) + [.branch(test, then: then, else: otherwise, at)]
            } catch let error as Expr.Malformed {
                throw expressions.refuse(binding, .typeMismatch(error.description))
            } catch let error as Refusal {
                throw error
            } catch { throw expressions.refuse(binding, "This `if let` is not in the subset.") }
        default:
            throw expressions.refuse(only, "This kind of condition is not in the subset.")
        }
    }

    /// `if let name = field.first` on a `Set` field: a set has no first member, so this is a pick. When the set is
    /// empty the else arm runs; otherwise each member continues the true arm once, as `#oneOf` does. The check's copy
    /// of the action makes the same pick (`SwiftTLA._anyMember`).
    private func firstOfSet(
        _ source: ExprSyntax, as name: String, _ binding: OptionalBindingConditionSyntax,
        _ tests: ArraySlice<ConditionElementSyntax>, _ body: (inout Scope) throws(Refusal) -> [Stmt], _ otherwise: [Stmt],
        _ scope: inout Scope
    ) throws(Refusal) -> [Stmt]? {
        guard let access = source.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "first",
              let base = access.base else { return nil }
        let isField = base.as(DeclReferenceExprSyntax.self).map { Gate.localBindingScope($0.baseName) == nil } ?? false
            || base.as(MemberAccessExprSyntax.self)?.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self"
        guard isField else { return nil }
        let values = try expressions.read(base, &scope)
        guard case .field = values.kind, case .set(let element) = values.type else { return nil }
        let at = expressions.span(binding)
        do {
            let empty = try Expr.apply(.setIsEmpty, [values], at: at)
            let then = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                let id = inner.bind(name, element, at: at)
                return [.pick(id, values, at)] + (try conditions(tests.dropFirst(), body, otherwise, &inner))
            }
            return [.branch(empty, then: otherwise, else: then, at)]
        } catch let error as Expr.Malformed {
            throw expressions.refuse(binding, .typeMismatch(error.description))
        } catch let error as Refusal {
            throw error
        } catch { throw expressions.refuse(binding, "This `if let` is not in the subset.") }
    }

    /// The place gets what `op` gives for its old value and `operands`.
    private func change(
        _ target: Place, _ op: Op, _ operands: [Expr], _ node: some SyntaxProtocol, _ at: SourceSpan
    ) throws(Refusal) -> Stmt {
        do {
            return .assign(target.id, try target.replacing { (old: Expr) throws(Expr.Malformed) in try .apply(op, [old] + operands, at: at) }, at)
        } catch {
            throw expressions.refuse(node, .typeMismatch(error.description))
        }
    }

    /// What an assignment changes: a stored property of the model, or a part inside it reached
    /// through stored properties of structs and keys of dictionaries (`name`, `self.name`,
    /// `name.part`, `name[key]`, `name[key]!.part`).
    struct Place {
        enum Step {
            case property(Int)
            case key(Expr)
            /// `d[k, default: v]`: the value under `k`, or `v` when `k` is missing.
            case keyWithDefault(Expr, Expr)
            case index(Expr)
        }
        let id: FieldID
        /// The model's property as it is before the assignment.
        let root: Expr
        let path: [Step]
        /// The type of the place itself.
        let type: ModelType

        /// The new value of the whole model property when the place gets `new(old)`. `old` is
        /// what the place holds now; under a key it traps when the key is missing, as
        /// `d[k]! += 1` does in Swift. A plain `d[k] = v` does not use it, so it cannot trap.
        func replacing(_ new: (Expr) throws(Expr.Malformed) -> Expr) throws(Expr.Malformed) -> Expr {
            try Self.replace(in: root, path[...], new)
        }

        private static func replace(
            in whole: Expr, _ path: ArraySlice<Step>, _ new: (Expr) throws(Expr.Malformed) -> Expr
        ) throws(Expr.Malformed) -> Expr {
            guard let first = path.first else { return try new(whole) }
            switch first {
            case .property(let index):
                let inner = try replace(in: try .recordField(whole, index, at: whole.span), path.dropFirst(), new)
                return try .recordWith(whole, index, inner, at: whole.span)
            case .index(let index):
                let old = try Expr.apply(.arraySubscript, [whole, index], at: whole.span)
                let inner = try replace(in: old, path.dropFirst(), new)
                return try .apply(.arraySetting, [whole, index, inner], at: whole.span)
            case .keyWithDefault(let key, let fallback):
                let old = try Expr.apply(.dictValueOrDefault, [whole, key, fallback], at: whole.span)
                return try .apply(.dictSetting, [whole, key, try replace(in: old, path.dropFirst(), new)], at: whole.span)
            case .key(let key):
                let inner = try replace(in: try .apply(.dictValue, [whole, key], at: whole.span), path.dropFirst(), new)
                if case .totalMap = whole.type { return try .apply(.replacingValue, [whole, key, inner], at: whole.span) }
                return try .apply(.dictSetting, [whole, key, inner], at: whole.span)
            }
        }
    }

    private func place(_ node: ExprSyntax, _ scope: inout Scope) throws(Refusal) -> Place {
        let refusal = expressions.refuse(node, .assignmentTarget)
        if let reference = node.as(DeclReferenceExprSyntax.self), let member = scope.linkedMember(spelled: reference.baseName.text) {
            throw expressions.refuse(node, .linkedRead(member))
        }
        let name = node.as(DeclReferenceExprSyntax.self)?.baseName.text ?? Gate.explicitField(node)?.text
        if name == nil, let access = node.as(MemberAccessExprSyntax.self), let base = access.base {
            let outer = try place(base, &scope)
            guard case .record(let declared) = outer.type, !declared.isTuple else { throw refusal }
            let member = access.declName.baseName.text
            guard let index = declared.fields.firstIndex(where: { $0.name == Name.unescaped(member) }) else {
                throw expressions.refuse(access.declName, .unknownMember(type: declared.name, member: member))
            }
            return Place(id: outer.id, root: outer.root, path: outer.path + [.property(index)], type: declared.fields[index].type)
        }
        // `d[k]` as the whole target, and `d[k]!` on the way to a part of the value.
        var keyed = node.as(SubscriptCallExprSyntax.self)
        if let unwrap = node.as(ForceUnwrapExprSyntax.self) { keyed = unwrap.expression.as(SubscriptCallExprSyntax.self) }
        if let keyed {
            let outer = try place(keyed.calledExpression, &scope)
            // `d[k, default: v] += 1` and `d[k, default: []].insert(x)`: Swift stores the changed default when `k` is missing.
            if keyed.arguments.count == 2, !node.is(ForceUnwrapExprSyntax.self), case .dictionary(let key, let value) = outer.type,
               let first = keyed.arguments.first, first.label == nil, let second = keyed.arguments.last, second.label?.text == "default" {
                let read = try expressions.read(first.expression, &scope, expecting: key)
                guard read.type == key else { throw expressions.refuse(first, "The key is \(key), not \(read.type).") }
                let fallback = try expressions.read(second.expression, &scope, expecting: value)
                guard fallback.type == value else { throw expressions.refuse(second, "The default is \(value), not \(fallback.type).") }
                return Place(id: outer.id, root: outer.root, path: outer.path + [.keyWithDefault(read, fallback)], type: value)
            }
            guard keyed.arguments.count == 1, let only = keyed.arguments.first, only.label == nil else { throw refusal }
            if case .array(let element) = outer.type, !node.is(ForceUnwrapExprSyntax.self) {
                let index = try expressions.read(only.expression, &scope, expecting: .int)
                guard index.type == .int else { throw expressions.refuse(only, "An array index is an Int.") }
                return Place(id: outer.id, root: outer.root, path: outer.path + [.index(index)], type: element)
            }
            guard let (key, value) = outer.type.mapTypes else { throw refusal }
            if case .totalMap = outer.type, node.is(ForceUnwrapExprSyntax.self) {
                throw expressions.refuse(node, "A `TotalMap` subscript gives the value directly. Remove the `!`.")
            }
            let read = try expressions.read(only.expression, &scope, expecting: key)
            guard read.type == key else { throw expressions.refuse(only, "The key is \(key), not \(read.type).") }
            return Place(id: outer.id, root: outer.root, path: outer.path + [.key(read)], type: value)
        }
        guard let name, let (id, type) = scope.field(name) else { throw refusal }
        if holding.memberFields.contains(id.index) {
            throw expressions.refuse(node, "`\(name)` is a member: change it through its own actions.")
        }
        return Place(id: id, root: .field(id, type, at: expressions.span(node)), path: [], type: type)
    }
}

/// Written types to model types.
struct TypeReader {
    let expressions: ExprReader

    func totalMap(_ clause: GenericArgumentClauseSyntax?, at node: some SyntaxProtocol) throws(Refusal) -> ModelType {
        guard let args = clause?.arguments, args.count == 2,
            case .type(let key)? = args.first?.argument, case .type(let value)? = args.last?.argument
        else { throw expressions.refuse(node, "Write `TotalMap<Key, Value>` with the types of its keys and values.") }
        return .totalMap(try read(key), try read(value))
    }

    private func formalDictionary(_ clause: GenericArgumentClauseSyntax?, at node: TypeSyntax) throws(Refusal) -> ModelType {
        guard let args = clause?.arguments, args.count == 2,
            case .type(let key)? = args.first?.argument, case .type(let value)? = args.last?.argument
        else { throw expressions.refuse(node, "Write `FormalDictionary<Key, Value>` with the types of its keys and values.") }
        return .dictionary(try read(key), try read(value))
    }

    func read(_ node: TypeSyntax) throws(Refusal) -> ModelType {
        if let path = node.as(MemberTypeSyntax.self), path.genericArgumentClause == nil,
           let base = path.baseType.as(IdentifierTypeSyntax.self), base.genericArgumentClause == nil,
           let type = expressions.aliases[Name.unescaped(base.name.text) + "." + Name.unescaped(path.name.text)] {
            return type
        }
        if let model = Gate.memberIDArgument(in: node)?.as(IdentifierTypeSyntax.self), model.genericArgumentClause == nil {
            let root = node.is(MemberTypeSyntax.self) ? "SwiftTLA" : "MemberID"
            if expressions.enums[root] == nil, expressions.records[root] == nil, expressions.aliases[root] == nil,
               expressions.modelName != root {
                return .identifier(model.name.text)
            }
        }
        if let qualified = node.as(MemberTypeSyntax.self), qualified.baseType.trimmedDescription == "SwiftTLA",
            qualified.name.text == "FormalDictionary", expressions.enums["SwiftTLA"] == nil, expressions.records["SwiftTLA"] == nil,
            expressions.aliases["SwiftTLA"] == nil, expressions.modelName != "SwiftTLA" {
            return try formalDictionary(qualified.genericArgumentClause, at: node)
        }
        if let qualified = node.as(MemberTypeSyntax.self), qualified.baseType.trimmedDescription == "SwiftTLA",
            let tuple = TupleType(rawValue: qualified.name.text) {
            return .record(try tuple.read(qualified.genericArgumentClause, using: self, at: node))
        }
        if let qualified = node.as(MemberTypeSyntax.self), qualified.baseType.trimmedDescription == "SwiftTLA", qualified.name.text == "OneOf" {
            return try oneOf(qualified.genericArgumentClause, at: node)
        }
        if let qualified = node.as(MemberTypeSyntax.self), qualified.baseType.trimmedDescription == "SwiftTLA", qualified.name.text == "TotalMap" {
            return try totalMap(qualified.genericArgumentClause, at: node)
        }
        if let qualified = node.as(MemberTypeSyntax.self), let owner = qualified.baseType.as(IdentifierTypeSyntax.self),
            owner.name.text == "Swift", owner.genericArgumentClause == nil, qualified.name.text == "Set",
            expressions.enums["Swift"] == nil, expressions.records["Swift"] == nil, expressions.aliases["Swift"] == nil,
            expressions.modelName != "Swift", let arguments = qualified.genericArgumentClause?.arguments, arguments.count == 1,
            case .type(let element)? = arguments.first?.argument {
            return .set(try read(element))
        }
        if let qualified = node.as(MemberTypeSyntax.self), let owner = qualified.baseType.as(IdentifierTypeSyntax.self),
            qualified.genericArgumentClause == nil {
            if owner.name.text == "SwiftTLA", qualified.name.text == "FormalString" { return .string }
            if owner.name.text == expressions.modelName {
                if expressions.nestedRecords.contains(qualified.name.text),
                   let record = expressions.records[qualified.name.text] { return .record(record) }
                if let item = expressions.enums[qualified.name.text] { return .enumeration(item.type) }
            }
            if owner.name.text == "Swift" {
                return try read(TypeSyntax(IdentifierTypeSyntax(name: qualified.name)))
            }
        }
        if let optional = node.as(OptionalTypeSyntax.self) {
            let wrapped = try read(optional.wrappedType)
            guard !wrapped.isOptional else { throw expressions.refuse(node, "An optional of an optional is not in the subset.") }
            return .optional(wrapped)
        }
        if let array = node.as(ArrayTypeSyntax.self) { return .array(try read(array.element)) }
        if let dictionary = node.as(DictionaryTypeSyntax.self) { return .dictionary(try read(dictionary.key), try read(dictionary.value)) }
        if let named = node.as(IdentifierTypeSyntax.self) {
            if named.genericArgumentClause == nil, case .key(let key) = expressions.aliases[Name.unescaped(named.name.text)] {
                return .key(key)
            }
            if let tuple = TupleType(rawValue: named.name.text), named.genericArgumentClause != nil {
                return .record(try tuple.read(named.genericArgumentClause, using: self, at: node))
            }
            if ["ClosedRange", "Range"].contains(named.name.text) {
                guard let arguments = named.genericArgumentClause?.arguments, arguments.count == 1,
                    case .type(let bound)? = arguments.first?.argument, try read(bound) == .int
                else { throw expressions.refuse(node, "Use `Range<Int>` or `ClosedRange<Int>` for integer bounds.") }
                return .range(named.name.text == "Range" ? .halfOpen : .closed)
            }
            switch (named.name.text, named.genericArgumentClause?.arguments.first?.argument) {
            case ("Int", nil): return .int
            case ("Bool", nil): return .bool
            case ("String", nil), ("FormalString", nil): return .string
            case ("Set", .type(let element)?): return .set(try read(element))
            case ("FormalDictionary", _) where expressions.enums["FormalDictionary"] == nil && expressions.records["FormalDictionary"] == nil
                && expressions.aliases["FormalDictionary"] == nil && expressions.modelName != "FormalDictionary":
                return try formalDictionary(named.genericArgumentClause, at: node)
            case ("FormalSet", .type(let element)?) where named.genericArgumentClause?.arguments.count == 1
                && expressions.enums["FormalSet"] == nil && expressions.records["FormalSet"] == nil && expressions.aliases["FormalSet"] == nil:
                return .set(try read(element))
            case ("ZeroBasedSequence", .type(let element)?) where named.genericArgumentClause?.arguments.count == 1:
                return .dictionary(.int, try read(element))
            case ("TotalMap", _): return try totalMap(named.genericArgumentClause, at: node)
            case ("OneOf", _): return try oneOf(named.genericArgumentClause, at: node)
            case ("Array", .type(let element)?): return .array(try read(element))
            default: break
            }
            if named.genericArgumentClause == nil, let found = expressions.enums[named.name.text] {
                expressions.recordType?(named.name.text)
                return .enumeration(found.type)
            }
            if named.genericArgumentClause == nil, let found = expressions.records[named.name.text] {
                expressions.recordType?(named.name.text)
                return .record(found)
            }
            if named.genericArgumentClause == nil, let found = expressions.aliases[Name.unescaped(named.name.text)] { return found }
            if let owners = expressions.ambiguousTypes[named.name.text] {
                let matches = owners.sorted().map { "\($0).\(named.name.text)" }.joined(separator: ", ")
                throw expressions.refuse(node, "Ambiguous linked Swift type '\(named.name.text)'. Imported declarations include \(matches).")
            }
        }
        var failure = expressions.refuse(node, .typeOutsideSubset(node.trimmedDescription))
        if node.is(IdentifierTypeSyntax.self) { failure.evidence = .targetName }
        throw failure
    }
}

/// An `enum` declaration to an enumeration type.
struct EnumReader {
    struct Declared {
        let type: ModelType.Enumeration
        let isCaseIterable: Bool
        let isFiniteDomain: Bool
        /// Swift can hash its values: it has no payloads, or it declares `Hashable`. State needs this.
        var isHashable = true
    }

    let expressions: ExprReader

    /// Payload fields use the same type reader as stored properties.
    func read(_ declaration: EnumDeclSyntax) throws(Refusal) -> Declared {
        let inherited = declaration.inheritanceClause?.inheritedTypes.map { $0.type.trimmedDescription } ?? []
        let known = [
            "Int", "String", "CaseIterable", "Hashable", "Sendable", "Equatable", "Error", "NoneEncodedOptionalElement",
            "FiniteTLAValueDomain", "FormalCollectionElement"
        ]
        if let other = declaration.inheritanceClause?.inheritedTypes.first(where: { !known.contains($0.type.trimmedDescription) }) {
            throw expressions.refuse(other, "An enum is plain, `Int` or `String` here, and may be `CaseIterable`.")
        }
        guard declaration.genericParameterClause == nil else { throw expressions.refuse(declaration.name, "A generic enum is not in the subset.") }
        let stringNil = inherited.contains("NoneEncodedOptionalElement")
        if stringNil && !inherited.contains("String") {
            throw expressions.refuse(declaration.name, "`NoneEncodedOptionalElement` requires a String enum.")
        }
        if inherited.contains("Int") { return try integerEnum(declaration, inherited: inherited) }
        let tag = try tagField(declaration)
        let rawDomain = inherited.contains("String") && inherited.contains("FiniteTLAValueDomain") && !declaration.attributes.has(Vocabulary.outputs)
        var rawSpellings: Set<[UInt8]> = []
        var hasAliases = false
        var cases: [ModelType.Enumeration.Case] = []
        for member in declaration.memberBlock.members {
            guard let list = member.decl.as(EnumCaseDeclSyntax.self) else { continue }
            for element in list.elements {
                var fields: [ModelType.Record.Field] = []
                for (index, parameter) in (element.parameterClause?.parameters ?? []).enumerated() {
                    let label = parameter.firstName?.text
                    guard parameter.defaultValue == nil, parameter.modifiers.isEmpty else {
                        throw expressions.refuse(parameter, "A case takes required values.")
                    }
                    let name = label == nil || label == "_" ? "value\(index)" : label!
                    if let type = parameter.type.as(IdentifierTypeSyntax.self), type.genericArgumentClause == nil,
                        [declaration.name.text, "Self"].contains(type.name.text) {
                        guard declaration.modifiers.contains(where: { $0.name.tokenKind == .keyword(.indirect) })
                            || list.modifiers.contains(where: { $0.name.tokenKind == .keyword(.indirect) }) else {
                            throw expressions.refuse(parameter.type, "Mark this case or its enum `indirect` to hold another value of the same type.")
                        }
                        fields.append(.init(name: name, type: .recursiveEnum(declaration.name.text)))
                    } else {
                        fields.append(.init(name: name, type: try TypeReader(expressions: expressions).read(parameter.type)))
                    }
                }
                var text = element.name.text
                // `@TLAName("Done") case done`: what the case is called outside Swift.
                if let mark = list.attributes.attribute(Vocabulary.rename) {
                    guard list.elements.count == 1, let literal = mark.argumentList?.first?.expression.as(StringLiteralExprSyntax.self),
                        let value = literal.modelStringValue
                    else { throw expressions.refuse(mark, "Write `@TLAName(\"Name\") case name`, one case on the line.") }
                    text = value
                }
                if let raw = element.rawValue?.value {
                    guard inherited.contains("String"), let literal = raw.as(StringLiteralExprSyntax.self),
                        let decoded = literal.modelStringValue
                    else { throw expressions.refuse(raw, "A raw value is a plain string in the subset.") }
                    text = decoded
                }
                let arguments = element.parameterClause?.parameters
                let unnamed = arguments?.filter { $0.firstName == nil || $0.firstName?.text == "_" }.count ?? 0
                guard unnamed == 0 || unnamed == fields.count else {
                    throw expressions.refuse(element, "Label all the values of a case, or leave them all unlabelled.")
                }
                if !declaration.attributes.has(Vocabulary.outputs) {
                    guard unnamed == 0 ? !fields.contains(where: { $0.name == tag }) : tag != "values" else {
                        throw expressions.refuse(element, "The tag and the payload must use different field names.")
                    }
                }
                let labels = Set(fields.map(\.name))
                guard labels.count == fields.count else { throw expressions.refuse(element, "Each associated value needs a distinct label.") }
                if rawDomain, fields.isEmpty {
                    let raw = element.rawValue?.value.as(StringLiteralExprSyntax.self)?.representedLiteralValue ?? element.name.text
                    guard rawSpellings.insert(Array(raw.utf8)).inserted else {
                        throw expressions.refuse(element, "Each String case needs a distinct raw spelling.")
                    }
                    // Swift can spell the same canonical string two ways. The finite
                    // domain must expose just the first representative for each one.
                    if cases.contains(where: { $0.rawValue == raw }) {
                        hasAliases = true
                        continue
                    }
                }
                guard !cases.contains(where: { other in
                    other.text == text && (!declaration.attributes.has(Vocabulary.outputs)
                        || other.name != element.name.text || Set(other.fields.map(\.name)) == labels)
                }) else {
                    throw expressions.refuse(element, .caseSpelling(type: declaration.name.text, text: text))
                }
                let rawValue = inherited.contains("String") ? (element.rawValue == nil ? element.name.text : text) : nil
                cases.append(.init(name: element.name.text, text: text, fields: fields, rawValue: rawValue, tuplePayload: unnamed > 0))
            }
        }
        guard !cases.isEmpty else { throw expressions.refuse(declaration.name, "An enum has at least one case.") }
        let outputs = declaration.attributes.has(Vocabulary.outputs)
        // A plain enum, with no raw type, no payloads and no mark, gets `CaseIterable` from the model macro.
        let plain = !outputs && !inherited.contains("String") && !inherited.contains("Error")
            && declaration.attributes.allSatisfy { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "TLAShared" }
            && cases.allSatisfy { $0.fields.isEmpty }
        let iterable = inherited.contains("CaseIterable") || stringNil || plain
        let finite = (iterable || inherited.contains("FiniteTLAValueDomain")) && !outputs && cases.allSatisfy { $0.fields.isEmpty }
        let encoded = try encode(declaration, cases, finite: finite, raw: inherited.contains("String"), aliases: hasAliases)
        if declaration.attributes.has("TLATag"), outputs || !cases.contains(where: { !$0.fields.isEmpty }) {
            throw expressions.refuse(declaration.name, "Put `@TLATag` on an enum whose cases carry payloads.")
        }
        if stringNil, encoded.contains(where: { $0.encoding == .string && $0.text == "none" }) {
            throw expressions.refuse(declaration.name, "The formal string \"none\" is reserved for nil.")
        }
        let type = ModelType.Enumeration(name: declaration.name.text, cases: encoded, effects: outputs, tagField: tag, usesStringNil: stringNil,
            hasAliasedCases: hasAliases)
        if type.tagged && iterable && cases.contains(where: { !$0.fields.isEmpty }) {
            throw expressions.refuse(declaration.name, "Cases with arguments need an explicit domain.")
        }
        return Declared(type: type, isCaseIterable: iterable && !hasAliases, isFiniteDomain: finite,
            isHashable: outputs || inherited.contains("Hashable") || cases.allSatisfy { $0.fields.isEmpty })
    }
}

/// A `struct` declaration to a record type.
struct RecordReader {
    let expressions: ExprReader

    /// Stored properties with written types and no starting values, so the only way to make one
    /// is with every property named. Anything else in the struct is refused.
    func read(_ declaration: StructDeclSyntax) throws(Refusal) -> ModelType.Record {
        let known = ["Hashable", "Sendable", "Equatable", "FormalCollectionElement"]
        if let other = declaration.inheritanceClause?.inheritedTypes.first(where: { !known.contains($0.type.trimmedDescription) }) {
            throw expressions.refuse(other, "A struct of values is `Hashable` here and nothing more.")
        }
        guard declaration.genericParameterClause == nil else { throw expressions.refuse(declaration.name, "A generic struct is not in the subset.") }
        let types = TypeReader(expressions: expressions)
        var fields: [ModelType.Record.Field] = []
        for member in declaration.memberBlock.members {
            // Non-witness overloads have no part in a record's formal identity.
            // A call to one is still outside the set of checked record operations.
            if let method = member.decl.as(FunctionDeclSyntax.self), method.attributes.isEmpty,
                ["hash", "=="].contains(method.name.text), !Gate.mayDefineIdentity(method) { continue }
            guard let variable = member.decl.as(VariableDeclSyntax.self), variable.bindings.count == 1, let binding = variable.bindings.first,
                let name = binding.pattern.as(IdentifierPatternSyntax.self).map({ Name.unescaped($0.identifier.text) }), binding.accessorBlock == nil,
                binding.initializer == nil, let annotation = binding.typeAnnotation, variable.attributes.isEmpty,
                !variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) })
            else {
                if let method = member.decl.as(FunctionDeclSyntax.self), ["hash", "=="].contains(method.name.text) {
                    throw expressions.refuse(method.name, .handWrittenIdentity(owner: declaration.name.text,
                        member: method.name.text == "hash" ? "hash(into:)" : "==", throughImplements: false))
                }
                throw expressions.refuse(member.decl, .valueStructMember)
            }
            fields.append(.init(name: name, type: try types.read(annotation.type)))
        }
        guard !fields.isEmpty else { throw expressions.refuse(declaration.name, "A struct of values has at least one stored property.") }
        return .init(name: declaration.name.text, fields: fields)
    }
}
