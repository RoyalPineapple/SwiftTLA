import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxBuilder

/// Why a wall cannot be split. The generator writes nothing for it and the wall is checked in full.
public struct WallRefusal: Error, CustomStringConvertible, Sendable {
    public let message: String
    public var description: String { message }
}

/// Which fields and linked members of `M` can affect what leaves it.
final class Keeping {
    let model: Model
    let flow: DataFlow
    private(set) var keptFields: Set<String> = []
    private(set) var keptMembers: Set<String> = []
    /// Dropped fields and members, and every local, parameter and result whose value depends on one.
    private(set) var tainted: Set<Symbol> = []

    /// R1: the places in `M`'s public actions (and the methods they call) that can refuse, each with what it reads
    /// and what decides whether it is reached.
    private(set) var refusalSites: [(site: String, reads: Set<Symbol>)] = []
    /// Fields kept only because they decide a refusal (R1), with the sites, for the header.
    private(set) var keptForRefusal: [(field: String, sites: [String])] = []

    var droppedFields: [String] { model.fields.filter { !keptFields.contains($0) } }
    var droppedMembers: [String] { model.memberOrder.filter { !keptMembers.contains($0) } }

    init(model: Model) {
        self.model = model
        flow = DataFlow(model: model)
        for (name, member) in model.members where member.kind == .owned || member.initializer == nil {
            keptMembers.insert(name)
        }
        keptMembers.formUnion(flow.forcedMembers.filter { model.members[$0] != nil })
        refusalSites = Self.refusalSites(model, flow)
        let refusalReads = refusalSites.reduce(into: Set<Symbol>()) { $0.formUnion($1.reads) }
        var baseSeeds: Set<Symbol> = []
        while true {
            baseSeeds = [.leaves]
            for name in model.configLets { baseSeeds.insert(.field(name)) }
            for name in keptMembers {
                baseSeeds.insert(model.members[name]?.kind == .owned ? .field(name) : .member(name))
            }
            let needed = flow.needed(from: baseSeeds.union(refusalReads))
            keptFields = Set(model.fields.filter { needed.contains(.field($0)) })
            let newlyKept = model.memberOrder.filter { !keptMembers.contains($0) && handlerMatters(for: $0) }
            if newlyKept.isEmpty { break }
            keptMembers.formUnion(newlyKept)
        }
        let withoutRefusals = flow.needed(from: baseSeeds)
        for field in model.fields where keptFields.contains(field) && !withoutRefusals.contains(.field(field)) {
            let sites = refusalSites.filter { flow.needed(from: $0.reads).contains(.field(field)) }.map(\.site)
            keptForRefusal.append((field, sites))
        }
        let dropped = Set(droppedFields.map { Symbol.field($0) } + droppedMembers.map { Symbol.member($0) })
        tainted = flow.tainted(from: dropped)
    }

    /// R1. A refusal is a `#when`, a `#oneOf` or `#choose` (an empty choice refuses), or a call under `try` that is
    /// not a `$link.send` (a full queue holds a send back; it does not refuse). Each site reads its own arguments and
    /// every condition that decides whether it is reached: the `if`, `switch`, `guard` and loop headers around it,
    /// and every `guard` of its method.
    private static func refusalSites(_ model: Model, _ flow: DataFlow) -> [(site: String, reads: Set<Symbol>)] {
        var work = model.decl.memberBlock.members.compactMap { item -> String? in
            guard let function = item.decl.as(FunctionDeclSyntax.self), model.methodRoles[function.name.text] == .action,
                  !function.modifiers.contains(where: { $0.name.text == "private" || $0.name.text == "fileprivate" })
            else { return nil }
            return function.name.text
        }
        var seen = Set(work)
        var result: [(site: String, reads: Set<Symbol>)] = []
        while let name = work.popLast() {
            guard let function = model.methods[name], let body = function.body, let scope = flow.scopes[name] else { continue }
            for call in body.descendants(FunctionCallExprSyntax.self) {
                if let callee = call.modelMethodName, model.methods[callee] != nil, seen.insert(callee).inserted {
                    work.append(callee)
                }
            }
            var guards: Set<Symbol> = []
            for guardStmt in body.descendants(GuardStmtSyntax.self) { guards.formUnion(flow.reads(guardStmt.conditions, in: scope)) }
            var sites: [Syntax] = []
            for macro in body.descendants(MacroExpansionExprSyntax.self) where ["when", "oneOf", "choose"].contains(macro.macroName.text) {
                sites.append(Syntax(macro))
            }
            for call in body.descendants(FunctionCallExprSyntax.self) where call.isUnderTry && !call.isSend {
                sites.append(Syntax(call))
            }
            for site in sites {
                var reads = flow.reads(site, in: scope).union(guards)
                var node = site.parent
                while let current = node, current.id != body.id {
                    if let ifExpr = current.as(IfExprSyntax.self) {
                        reads.formUnion(flow.reads(ifExpr.conditions, in: scope))
                    } else if let switchExpr = current.as(SwitchExprSyntax.self) {
                        reads.formUnion(flow.reads(switchExpr.subject, in: scope))
                    } else if let switchCase = current.as(SwitchCaseSyntax.self) {
                        reads.formUnion(flow.reads(switchCase.label, in: scope))
                    } else if let loop = current.as(ForStmtSyntax.self) {
                        reads.formUnion(flow.reads(loop.sequence, in: scope))
                        if let whereClause = loop.whereClause { reads.formUnion(flow.reads(whereClause, in: scope)) }
                    } else if let loop = current.as(WhileStmtSyntax.self) {
                        reads.formUnion(flow.reads(loop.conditions, in: scope))
                    } else if let loop = current.as(RepeatStmtSyntax.self) {
                        reads.formUnion(flow.reads(loop.condition, in: scope))
                    }
                    node = current.parent
                }
                result.append((model.file.site(site), reads))
            }
        }
        return result.sorted { $0.site < $1.site }
    }

    /// A linked member's handler matters if it does anything other than write dropped fields or send to
    /// members that are dropped too.
    private func handlerMatters(for member: String) -> Bool {
        guard let handler = model.handlers[member], let body = handler.body, let scope = flow.scope(of: handler) else {
            return false
        }
        for call in body.descendants(FunctionCallExprSyntax.self) {
            if let callee = call.calledExpression.as(MemberAccessExprSyntax.self), let base = callee.base {
                if base.isOutputs { return true }
                if let role = base.as(DeclReferenceExprSyntax.self), role.baseName.text.hasPrefix("$"),
                   keptMembers.contains(String(role.baseName.text.dropFirst())) {
                    return true
                }
            }
            if let name = call.modelMethodName, model.methods[name] != nil { return true }
        }
        for macro in body.descendants(MacroExpansionExprSyntax.self) where macro.macroName.text == "when" {
            return true
        }
        for item in body.descendants(CodeBlockItemSyntax.self) {
            guard let expression = item.expression?.unwrappingEffects else { continue }
            var target: ExprSyntax?
            if let written = assignment(in: expression) {
                target = written.target
            } else if let call = expression.as(FunctionCallExprSyntax.self),
                      let base = call.calledExpression.as(MemberAccessExprSyntax.self)?.base, !base.isProjectedRole {
                target = base
            }
            guard let target, let root = flow.root(of: target, in: scope) else { continue }
            for case .field(let name) in root.symbols
            where keptFields.contains(name) || model.configLets.contains(name) || model.members[name] != nil {
                return true
            }
        }
        return false
    }

    func isTainted(_ node: some SyntaxProtocol, in scope: Scope) -> Bool {
        !flow.reads(node, in: scope).isDisjoint(with: tainted)
    }

    /// Dropped fields that flow into an expression, for the header.
    func origins(of node: some SyntaxProtocol, in scope: Scope) -> [String] {
        flow.droppedOrigins(of: flow.reads(node, in: scope), dropped: Set(droppedFields))
    }
}

/// One line of the stand-in's header.
struct Site {
    let site: String
    let text: String
    let fields: [String]
}

/// One step, action or handler of the stand-in that is not fair (R4), and why.
struct Unfair {
    let name: String
    let reasons: [String]
    /// What was done to its fairness mark.
    let mark: String
}

/// Writes `MStandIn`: a copy of `M` that keeps only what can leave it.
final class StandInWriter {
    let keeping: Keeping
    var model: Model { keeping.model }
    private(set) var replaced: [Site] = []
    private(set) var removedIfs: [Site] = []
    private(set) var removedGuards: [Site] = []
    private(set) var removedHelpers: [String] = []
    /// R4: the steps, actions and handlers that are not fair in the stand-in.
    private(set) var unfair: [Unfair] = []
    /// R4: fairness marks of the whole model that were taken away.
    private(set) var removedFairness: [String] = []
    /// R4: why each method lost behaviour, in the order found.
    private var losses: [String: [String]] = [:]
    /// The method being written.
    private var current = ""
    /// Set when a choice (`try #oneOf`) was written into the current body.
    private var introducedChoice = false
    /// R7: the steps written to hold a choice that a process body needs, with the site they replace.
    private var choiceSteps: [(name: String, site: Site)] = []
    /// R7: `let splitChoiceN = try await splitChoiceN()` lines to put before the statement being written.
    private var hoists: [String] = []

    init(keeping: Keeping) {
        self.keeping = keeping
    }

    private func lose(_ reason: String) {
        losses[current, default: []].append(reason)
    }

    private var isPublicAction: Bool {
        guard model.methodRoles[current] == .action, let function = model.methods[current] else { return false }
        return !function.modifiers.contains { $0.name.text == "private" || $0.name.text == "fileprivate" }
    }

    func write() throws(WallRefusal) -> StructDeclSyntax {
        var items: [MemberBlockItemSyntax] = []
        let droppedFields = Set(keeping.droppedFields)
        let droppedMembers = Set(keeping.droppedMembers)
        for item in model.decl.memberBlock.members {
            if let variable = item.decl.as(VariableDeclSyntax.self) {
                guard let name = variable.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else {
                    items.append(item)
                    continue
                }
                if droppedFields.contains(name) || droppedMembers.contains(name) { continue }
                if model.claims.contains(where: { $0.id == variable.id }) { continue }
                if model.computed[name] != nil {
                    if keeping.tainted.contains(.returned(name)) {
                        removedHelpers.append(name)
                        continue
                    }
                    items.append(item.with(\.decl, DeclSyntax(try computed(variable, name: name))))
                    continue
                }
                items.append(item)
            } else if let function = item.decl.as(FunctionDeclSyntax.self) {
                let name = function.name.text
                if case .handler(let member) = model.methodRoles[name], droppedMembers.contains(member) { continue }
                if keeping.tainted.contains(.returned(name)) {
                    guard model.methodRoles[name] == .helper, !function.isMutating else {
                        throw refusal(function.name, "the value `\(name)` returns depends on state that never leaves")
                    }
                    removedHelpers.append(name)
                    continue
                }
                guard let body = function.body, let scope = keeping.flow.scope(of: function) else {
                    items.append(item)
                    continue
                }
                introducedChoice = false
                current = name
                let statements = try block(body.statements, in: scope)
                var result = function.with(\.body, body.with(\.statements, statements))
                if introducedChoice && !function.isThrowing {
                    result = result.addingThrows()
                }
                items.append(item.with(\.decl, DeclSyntax(result)))
            } else {
                items.append(item)
            }
        }
        try markUnfair(&items)
        var decl = model.decl
        if !unfair.isEmpty, decl.attributes.has("Fair") {
            removedFairness.append("@Fair on \(model.name) (the whole next step)")
            decl.attributes = decl.attributes.removing("Fair")
        }
        return decl.with(\.memberBlock, decl.memberBlock.with(\.members, MemberBlockItemListSyntax(items)))
    }

    /// R4: a step, action or handler that lost a guard conjunct, a send or a call, or chooses over dropped state,
    /// directly or in a method it calls, is not fair in the stand-in. A step gets `@Unfair` (a process step is fair by
    /// default), an action loses `@Fair`, a `@Fairness` property that names one goes. A handler (a delivery, always
    /// fair) and an action's delivery from the inbox cannot be marked: they are listed, and liveness that needs them is
    /// not decided by pieces.
    private func markUnfair(_ items: inout [MemberBlockItemSyntax]) throws(WallRefusal) {
        var calls: [String: Set<String>] = [:]
        for (name, function) in model.methods {
            calls[name] = Set(function.body?.descendants(FunctionCallExprSyntax.self).compactMap(\.modelMethodName)
                .filter { model.methods[$0] != nil } ?? [])
        }
        func reasons(of name: String) -> [String] {
            var result: [String] = []
            var seen: Set<String> = [name]
            var work = [name]
            while !work.isEmpty {
                let next = work.removeFirst()
                for reason in losses[next] ?? [] {
                    result.append(next == name ? reason : reason + " (in `\(next)`)")
                }
                for callee in (calls[next] ?? []).sorted() where seen.insert(callee).inserted
                    && model.methodRoles[callee] == .helper {
                    work.append(callee)
                }
            }
            return result
        }
        var unfairNames: Set<String> = []
        for item in model.decl.memberBlock.members {
            guard let function = item.decl.as(FunctionDeclSyntax.self), let role = model.methodRoles[function.name.text]
            else { continue }
            let name = function.name.text
            let found = reasons(of: name)
            guard !found.isEmpty else { continue }
            switch role {
            case .step:
                let fair = function.attributes.has("Fair") ? "; @Fair removed" : ""
                unfair.append(Unfair(name: name, reasons: found, mark: "@Unfair added" + fair))
            case .action:
                let mark = function.attributes.has("Fair") ? "@Fair removed; its delivery from the inbox stays fair"
                    : "no fairness of its own; its delivery from the inbox stays fair"
                unfair.append(Unfair(name: name, reasons: found, mark: mark))
            case .handler:
                unfair.append(Unfair(name: name, reasons: found, mark: "a delivery: always fair, cannot be marked"))
            case .process:
                throw refusal(function.name, "the process body itself " + found.joined(separator: "; ")
                    + ", and a process body is no step that can be marked unfair (R4)")
            case .helper:
                continue
            }
            unfairNames.insert(name)
        }
        for entry in choiceSteps {
            unfair.append(Unfair(name: entry.name, reasons: ["chooses over dropped state at \(entry.site.site) "
                + "(R7: the process body's choice, as a step)"], mark: "written @Unfair"))
            unfairNames.insert(entry.name)
        }
        guard !unfairNames.isEmpty else { return }
        items = items.compactMap { item in
            if let function = item.decl.as(FunctionDeclSyntax.self), unfairNames.contains(function.name.text) {
                var attributes = function.attributes.removing("Fair")
                if model.methodRoles[function.name.text] == .step && !attributes.has("Unfair") {
                    attributes = attributes.adding("Unfair")
                }
                return item.with(\.decl, DeclSyntax(function.with(\.attributes, attributes)))
            }
            if let variable = item.decl.as(VariableDeclSyntax.self), variable.attributes.has("Fairness"),
               let name = variable.bindings.first?.pattern.trimmedDescription {
                let words = Set(variable.tokens(viewMode: .sourceAccurate).map(\.text))
                if !words.isDisjoint(with: unfairNames) {
                    removedFairness.append("@Fairness \(name)")
                    return nil
                }
            }
            return item
        }
        for entry in choiceSteps {
            // Two newlines before the doc comment: one ends the member before it, one leaves a blank line.
            let text = """


                /// R7: the choice at \(entry.site.site) (`\(entry.site.text)`) as a step: the gate refuses a branch on a
                /// fresh choice in a process body.
                @Unfair @Step private mutating func \(entry.name)() throws -> Bool {
                    let choice = try #oneOf([true, false])
                    return choice
                }
            """
            if let decl = Parser.parse(source: text).statements.first?.item.as(FunctionDeclSyntax.self) {
                items.append(MemberBlockItemSyntax(decl: DeclSyntax(decl)))
            }
        }
    }

    private func computed(_ variable: VariableDeclSyntax, name: String) throws(WallRefusal) -> VariableDeclSyntax {
        guard let scope = keeping.flow.scopes[name], var binding = variable.bindings.first,
              let accessor = binding.accessorBlock, case .getter(let items) = accessor.accessors else { return variable }
        introducedChoice = false
        current = name
        binding.accessorBlock = accessor.with(\.accessors, .getter(try block(items, in: scope)))
        if introducedChoice {
            throw refusal(variable, "a choice cannot be written into a computed property")
        }
        return variable.with(\.bindings, PatternBindingListSyntax([binding]))
    }

    // MARK: Statements

    private func refusal(_ node: some SyntaxProtocol, _ reason: String) -> WallRefusal {
        WallRefusal(message: "\(model.file.site(node)): \(reason): `\(node.trimmedDescription)`")
    }

    private func block(_ items: CodeBlockItemListSyntax, in scope: Scope) throws(WallRefusal) -> CodeBlockItemListSyntax {
        var result: [CodeBlockItemSyntax] = []
        let outer = hoists
        defer { hoists = outer }
        for item in items {
            hoists = []
            let written = try statement(item, in: scope)
            let indent = item.leadingTrivia.indentation ?? ""
            for line in hoists {
                if let parsed = Parser.parse(source: line).statements.first {
                    result.append(parsed.with(\.leadingTrivia, .newline + .spaces(indent.count)))
                }
            }
            result.append(contentsOf: written)
        }
        return CodeBlockItemListSyntax(result)
    }

    private func isEmpty(_ items: CodeBlockItemListSyntax) -> Bool {
        items.allSatisfy { $0.item.as(StmtSyntax.self)?.is(BreakStmtSyntax.self) == true }
    }

    private func statement(_ item: CodeBlockItemSyntax, in scope: Scope) throws(WallRefusal) -> [CodeBlockItemSyntax] {
        switch item.item {
        case .decl(let decl):
            guard let variable = decl.as(VariableDeclSyntax.self) else { return [item] }
            let bound = boundNames(in: Syntax(variable)).map { Symbol.local(scope.id, $0) }
            if bound.contains(where: keeping.tainted.contains) {
                if variable.hasEffects(in: model) {
                    throw refusal(variable, "this step's work is bound to a value that depends on state that never leaves")
                }
                if variable.descendants(MacroExpansionExprSyntax.self).contains(where: { ["oneOf", "choose"].contains($0.macroName.text) }) {
                    lose("chooses over dropped state at \(model.file.site(variable)) (`\(variable.trimmedDescription)` removed)")
                }
                return []
            }
            if keeping.isTainted(variable, in: scope) { throw refusal(variable, "uses state that never leaves") }
            return [item]
        case .expr(let expression):
            return try expressionStatement(item, expression, in: scope)
        case .stmt(let stmt):
            if let expressionStmt = stmt.as(ExpressionStmtSyntax.self) {
                return try expressionStatement(item, expressionStmt.expression, in: scope)
            }
            if let guardStmt = stmt.as(GuardStmtSyntax.self) {
                let body = guardStmt.body.with(\.statements, try block(guardStmt.body.statements, in: scope))
                let conditions = replaceConditions(guardStmt.conditions, in: scope)
                var result = guardStmt.with(\.body, body).with(\.conditions, conditions.list)
                if let comment = conditions.comment {
                    result = result.with(\.body, body.with(\.leftBrace, body.leftBrace.with(\.trailingTrivia, comment)))
                }
                return [item.with(\.item, .stmt(StmtSyntax(result)))]
            }
            if let loop = stmt.as(WhileStmtSyntax.self) {
                if keeping.isTainted(loop.conditions, in: scope) {
                    throw loopRefusal(loop.whileKeyword, "while " + loop.conditions.trimmedDescription)
                }
                let body = loop.body.with(\.statements, try block(loop.body.statements, in: scope))
                return [item.with(\.item, .stmt(StmtSyntax(loop.with(\.body, body))))]
            }
            if let loop = stmt.as(RepeatStmtSyntax.self) {
                if keeping.isTainted(loop.condition, in: scope) {
                    throw loopRefusal(loop.repeatKeyword, "repeat { ... } while " + loop.condition.trimmedDescription)
                }
                let body = loop.body.with(\.statements, try block(loop.body.statements, in: scope))
                return [item.with(\.item, .stmt(StmtSyntax(loop.with(\.body, body))))]
            }
            if let loop = stmt.as(ForStmtSyntax.self) {
                if keeping.isTainted(loop.sequence, in: scope)
                    || loop.whereClause.map({ keeping.isTainted($0, in: scope) }) == true {
                    let header = "for \(loop.pattern.trimmedDescription) in \(loop.sequence.trimmedDescription)"
                        + (loop.whereClause.map { " " + $0.trimmedDescription } ?? "")
                    throw loopRefusal(loop.forKeyword, header)
                }
                let body = loop.body.with(\.statements, try block(loop.body.statements, in: scope))
                return [item.with(\.item, .stmt(StmtSyntax(loop.with(\.body, body))))]
            }
            if let doStmt = stmt.as(DoStmtSyntax.self) {
                var result = doStmt.with(\.body, doStmt.body.with(\.statements, try block(doStmt.body.statements, in: scope)))
                var clauses: [CatchClauseSyntax] = []
                for clause in doStmt.catchClauses {
                    clauses.append(clause.with(\.body, clause.body.with(\.statements, try block(clause.body.statements, in: scope))))
                }
                result = result.with(\.catchClauses, CatchClauseListSyntax(clauses))
                return [item.with(\.item, .stmt(StmtSyntax(result)))]
            }
            if keeping.isTainted(stmt, in: scope) { throw refusal(stmt, "uses state that never leaves") }
            return [item]
        }
    }

    private func loopRefusal(_ keyword: TokenSyntax, _ header: String) -> WallRefusal {
        WallRefusal(message: "\(model.file.site(keyword)): the loop `\(header)` "
            + "depends on state that never leaves (\(keeping.droppedFields.joined(separator: ", "))); "
            + "the stand-in cannot replace a loop by a choice, so this wall is checked in full")
    }

    private func expressionStatement(_ item: CodeBlockItemSyntax, _ expression: ExprSyntax, in scope: Scope)
        throws(WallRefusal) -> [CodeBlockItemSyntax] {
        let core = expression.unwrappingEffects
        if let ifExpr = core.as(IfExprSyntax.self) {
            guard let result = try ifExpression(ifExpr, in: scope) else { return [] }
            return [item.replacingExpression(with: ExprSyntax(result))]
        }
        if let switchExpr = core.as(SwitchExprSyntax.self) {
            return try switchStatement(item, switchExpr, in: scope)
        }
        if core.macroName() == "when" {
            guard keeping.isTainted(core, in: scope) else { return [item] }
            return try splitGuard(item, core, in: scope)
        }
        if let written = assignment(in: core) {
            if let root = keeping.flow.root(of: written.target, in: scope), !root.symbols.isDisjoint(with: keeping.tainted) {
                return []
            }
            if keeping.isTainted(core, in: scope) { throw refusal(item, "a kept field is set from state that never leaves") }
            return [item]
        }
        if let call = core.as(FunctionCallExprSyntax.self) {
            if let callee = call.calledExpression.as(MemberAccessExprSyntax.self), let base = callee.base {
                if let role = base.as(DeclReferenceExprSyntax.self), role.baseName.text.hasPrefix("$") {
                    let member = String(role.baseName.text.dropFirst())
                    if keeping.droppedMembers.contains(member) {
                        lose("lost a send to \(member) at \(model.file.site(item))")
                        return []
                    }
                } else if !base.isSelfReference, !base.isOutputs, let root = keeping.flow.root(of: base, in: scope),
                          !root.symbols.isDisjoint(with: keeping.tainted) {
                    return []
                }
            }
            if let name = call.modelMethodName, model.methods[name] != nil {
                if keeping.tainted.contains(.returned(name)) && model.methodRoles[name] == .helper
                    && model.methods[name]?.isMutating == false {
                    if call.isUnderTry { lose("lost the call `\(call.trimmedDescription)` at \(model.file.site(item))") }
                    return []
                }
                if keeping.isTainted(call.arguments, in: scope) {
                    throw refusal(item, "passes a value that depends on state that never leaves to `\(name)`")
                }
                return [item]
            }
        }
        if keeping.isTainted(core, in: scope) { throw refusal(item, "uses state that never leaves") }
        return [item]
    }

    /// R3: a guard that reads dropped state is split at its top-level `&&`; only the conjuncts that read dropped state
    /// go. R1: a public action's guard never reads dropped state (Keeping keeps what it reads).
    private func splitGuard(_ item: CodeBlockItemSyntax, _ core: ExprSyntax, in scope: Scope) throws(WallRefusal)
        -> [CodeBlockItemSyntax] {
        guard let macro = core.as(MacroExpansionExprSyntax.self), let condition = macro.arguments.first?.expression else {
            throw refusal(item, "a `#when` without a condition")
        }
        if isPublicAction {
            throw refusal(item, "a guard of a public action reads state the stand-in drops (R1 keeps it; generator bug)")
        }
        let conjuncts = topLevelConjuncts(condition)
        let gone = conjuncts.filter { group in group.contains { keeping.isTainted($0, in: scope) } }
        let kept = conjuncts.filter { group in !group.contains { keeping.isTainted($0, in: scope) } }
        let goneText = gone.map(conjunctText).joined(separator: " && ")
        removedGuards.append(Site(site: model.file.site(item), text: goneText,
                                  fields: keeping.origins(of: condition, in: scope)))
        lose("lost the guard conjunct `\(goneText)` at \(model.file.site(item))")
        guard !kept.isEmpty else { return [] }
        let start = condition.positionAfterSkippingLeadingTrivia.utf8Offset - item.position.utf8Offset
        let end = condition.endPositionBeforeTrailingTrivia.utf8Offset - item.position.utf8Offset
        let original = Array(item.description.utf8)
        let text = String(decoding: original[..<start], as: UTF8.self) + kept.map(conjunctText).joined(separator: " && ")
            + String(decoding: original[end...], as: UTF8.self)
        guard let parsed = Parser.parse(source: text).statements.first else { return [] }
        return [parsed.with(\.leadingTrivia, item.leadingTrivia)]
    }

    /// The top-level `&&` operands of a condition, each as its sequence elements; the whole condition when its top
    /// level has an operator that binds looser than `&&` (`||`, `?:`, `=`).
    private func topLevelConjuncts(_ condition: ExprSyntax) -> [[ExprSyntax]] {
        guard let sequence = condition.as(SequenceExprSyntax.self) else { return [[condition]] }
        let elements = Array(sequence.elements)
        for element in elements {
            if element.is(UnresolvedTernaryExprSyntax.self) || element.is(AssignmentExprSyntax.self) { return [[condition]] }
            if let op = element.as(BinaryOperatorExprSyntax.self)?.operator.text, op == "||" { return [[condition]] }
        }
        var groups: [[ExprSyntax]] = [[]]
        for element in elements {
            if element.as(BinaryOperatorExprSyntax.self)?.operator.text == "&&" {
                groups.append([])
            } else {
                groups[groups.count - 1].append(element)
            }
        }
        return groups
    }

    private func conjunctText(_ group: [ExprSyntax]) -> String {
        group.map(\.description).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Replaces each condition that reads dropped state by a free choice.
    private func replaceConditions(_ conditions: ConditionElementListSyntax, in scope: Scope)
        -> (list: ConditionElementListSyntax, comment: Trivia?) {
        var elements: [ConditionElementSyntax] = []
        var originals: [String] = []
        var origins: [String] = []
        var first: ConditionElementSyntax?
        for element in conditions {
            guard keeping.isTainted(element.condition, in: scope) else {
                elements.append(element)
                continue
            }
            first = first ?? element
            originals.append(element.condition.trimmedDescription)
            origins.append(contentsOf: keeping.origins(of: element.condition, in: scope).filter { !origins.contains($0) })
            var choiceText = "try #oneOf([true, false])"
            if model.methodRoles[current] == .process {
                // R7: the gate refuses a branch on a fresh choice in a process body; the choice goes in a step.
                let name = "splitChoice\(choiceSteps.count + 1)"
                choiceSteps.append((name, Site(site: model.file.site(element), text: element.condition.trimmedDescription,
                                               fields: [])))
                hoists.append("let \(name) = try await \(name)()")
                choiceText = name
            }
            let choice = ConditionElementSyntax(condition: .expression(ExprSyntax("\(raw: choiceText)")),
                                                trailingComma: element.trailingComma)
            elements.append(choice.with(\.leadingTrivia, element.leadingTrivia).with(\.trailingTrivia, element.trailingTrivia))
        }
        guard let first else { return (conditions, nil) }
        let site = Site(site: model.file.site(first), text: originals.joined(separator: ", "), fields: origins)
        replaced.append(site)
        if model.methodRoles[current] != .process {
            introducedChoice = true
            lose("chooses over dropped state at \(site.site)")
        }
        return (ConditionElementListSyntax(elements), Trivia(pieces: [.spaces(2), .lineComment("// \(site.site) \(site.text)")]))
    }

    private func ifExpression(_ ifExpr: IfExprSyntax, in scope: Scope) throws(WallRefusal) -> IfExprSyntax? {
        let body = try block(ifExpr.body.statements, in: scope)
        var elseBody: IfExprSyntax.ElseBody?
        switch ifExpr.elseBody {
        case .ifExpr(let inner):
            if let result = try ifExpression(inner, in: scope) { elseBody = .ifExpr(result) }
        case .codeBlock(let block):
            let statements = try self.block(block.statements, in: scope)
            if !statements.isEmpty { elseBody = .codeBlock(block.with(\.statements, statements)) }
        case nil:
            break
        }
        let conditionTainted = keeping.isTainted(ifExpr.conditions, in: scope)
        if body.isEmpty && elseBody == nil {
            if !ifExpr.body.statements.isEmpty || conditionTainted {
                removedIfs.append(Site(site: model.file.site(ifExpr), text: "if " + ifExpr.conditions.trimmedDescription,
                                       fields: keeping.origins(of: ifExpr.conditions, in: scope)))
            }
            return nil
        }
        var result = ifExpr.with(\.body, ifExpr.body.with(\.statements, body))
        if let elseBody {
            result = result.with(\.elseBody, elseBody)
        } else {
            result = result.with(\.elseKeyword, nil).with(\.elseBody, nil)
            result = result.with(\.body, result.body.with(\.rightBrace, result.body.rightBrace.with(\.trailingTrivia, [])))
        }
        let conditions = replaceConditions(ifExpr.conditions, in: scope)
        result = result.with(\.conditions, conditions.list)
        if let comment = conditions.comment {
            result = result.with(\.body, result.body.with(\.leftBrace, result.body.leftBrace.with(\.trailingTrivia, comment)))
        }
        return result
    }

    private func switchStatement(_ item: CodeBlockItemSyntax, _ switchExpr: SwitchExprSyntax, in scope: Scope)
        throws(WallRefusal) -> [CodeBlockItemSyntax] {
        var cases: [(label: String, statements: CodeBlockItemListSyntax, original: SwitchCaseSyntax)] = []
        for element in switchExpr.cases {
            guard case .switchCase(let switchCase) = element else {
                throw refusal(element, "`#if` inside a switch is not split")
            }
            if switchCase.statements.contains(where: { $0.item.as(StmtSyntax.self)?.is(FallThroughStmtSyntax.self) == true }) {
                throw refusal(switchCase, "`fallthrough` is not split")
            }
            cases.append((switchCase.label.trimmedDescription, try block(switchCase.statements, in: scope), switchCase))
        }
        let allEmpty = cases.allSatisfy { isEmpty($0.statements) }
        let subjectTainted = keeping.isTainted(switchExpr.subject, in: scope)
        if allEmpty {
            if subjectTainted || !cases.allSatisfy({ isEmpty($0.original.statements) }) {
                removedIfs.append(Site(site: model.file.site(switchExpr), text: "switch " + switchExpr.subject.trimmedDescription,
                                       fields: keeping.origins(of: switchExpr.subject, in: scope)))
            }
            return []
        }
        guard subjectTainted else {
            var newCases: [SwitchCaseListSyntax.Element] = []
            for entry in cases {
                var statements = entry.statements
                if statements.isEmpty {
                    statements = [CodeBlockItemSyntax(leadingTrivia: .space, item: .stmt(StmtSyntax(BreakStmtSyntax())))]
                }
                newCases.append(.switchCase(entry.original.with(\.statements, statements)))
            }
            let result = switchExpr.with(\.cases, SwitchCaseListSyntax(newCases))
            return [item.replacingExpression(with: ExprSyntax(result))]
        }
        let site = model.file.site(switchExpr)
        if model.methodRoles[current] == .process {
            throw refusal(switchExpr.subject, "a process body switches over state that never leaves; the gate refuses a "
                + "branch on a fresh choice in a process body and the generator moves only an `if` into a step (R7)")
        }
        replaced.append(Site(site: site, text: "switch " + switchExpr.subject.trimmedDescription,
                             fields: keeping.origins(of: switchExpr.subject, in: scope)))
        let bodies = cases.map { entry in
            entry.statements.filter { $0.item.as(StmtSyntax.self)?.is(BreakStmtSyntax.self) != true }
        }
        if bodies.count == 1 {
            return Array(bodies[0])
        }
        lose("chooses over dropped state at \(site)")
        introducedChoice = true
        let indent = switchExpr.switchKeyword.leadingTrivia.indentation ?? item.leadingTrivia.indentation ?? ""
        var text = ""
        for (index, body) in bodies.enumerated() {
            let label = cases[index].label
            let comment = index == 0 ? "  // \(site) switch \(switchExpr.subject.trimmedDescription) \(label)" : "  // \(label)"
            if index == 0 {
                text += "if try #oneOf([true, false]) {\(comment)"
            } else if index < bodies.count - 1 || body.isEmpty {
                // A last case that does nothing is the choice of none of the others.
                if index == bodies.count - 1 { continue }
                text += " else if try #oneOf([true, false]) {\(comment)"
            } else {
                text += " else {\(comment)"
            }
            for statement in body {
                var statement = statement
                if !statement.leadingTrivia.contains(where: \.isNewline) {
                    statement = statement.with(\.leadingTrivia, .newline + .spaces(indent.count + 4))
                }
                text += statement.description
            }
            text += "\n" + indent + "}"
        }
        guard let parsed = Parser.parse(source: text).statements.first else { return [] }
        return [parsed.with(\.leadingTrivia, item.leadingTrivia)]
    }
}

extension Trivia {
    /// The spaces after the last newline.
    var indentation: String? {
        guard let index = pieces.lastIndex(where: \.isNewline) else { return nil }
        var result = ""
        for piece in pieces[pieces.index(after: index)...] {
            if case .spaces(let count) = piece { result += String(repeating: " ", count: count) }
            if case .tabs(let count) = piece { result += String(repeating: "\t", count: count) }
        }
        return result
    }
}

extension CodeBlockItemSyntax {
    func replacingExpression(with expression: ExprSyntax) -> CodeBlockItemSyntax {
        switch item {
        case .stmt(let statement):
            if let expressionStmt = statement.as(ExpressionStmtSyntax.self) {
                return with(\.item, .stmt(StmtSyntax(expressionStmt.with(\.expression, expression))))
            }
            return self
        case .expr:
            return with(\.item, .expr(expression))
        case .decl:
            return self
        }
    }
}

extension FunctionDeclSyntax {
    func addingThrows() -> FunctionDeclSyntax {
        var effects = signature.effectSpecifiers ?? FunctionEffectSpecifiersSyntax()
        effects.throwsClause = ThrowsClauseSyntax(throwsSpecifier: .keyword(.throws, leadingTrivia: .space))
        var result = self
        result.signature.effectSpecifiers = effects
        if result.signature.returnClause == nil {
            result.signature.parameterClause.rightParen.trailingTrivia = []
            result.signature.effectSpecifiers?.throwsClause?.throwsSpecifier.trailingTrivia = .space
        }
        return result
    }
}

extension VariableDeclSyntax {
    /// Whether the initializer does work beyond computing a value: awaiting, or calling a mutating method.
    func hasEffects(in model: Model) -> Bool {
        if !descendants(AwaitExprSyntax.self).isEmpty { return true }
        for call in descendants(FunctionCallExprSyntax.self) {
            if let name = call.modelMethodName, let method = model.methods[name],
               method.isMutating || model.methodRoles[name] != .helper {
                return true
            }
        }
        return false
    }
}
