import SwiftSyntax
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

/// Member calls written one after another at the top of an `@Action`, `try lamp.flip(); try counter.add()`: the
/// later calls' checks run first, before the earlier calls' bodies, so that a call that says no stops the step before
/// anything changed. The gate allows this only when the checks read nothing an earlier call writes and no earlier
/// call can trap after its checks, and refuses the later call otherwise (`CallOrder`); then running the checks first
/// is the step as written. Debug builds check that on every state they explore (`SystemSpecification.ownSteps`).
///
/// Every model gets `_swiftTLAChecks_<action>` for each `@Action`: the action's leading `try #when` lines, its
/// arguments taken as they are used. A model with members also gets `_swiftTLAMovedChecks_<action>` for each
/// `@Action`, which runs the checks of the first `moving` such later calls, and `_swiftTLAMovedChecks(of:)`, which
/// names them with their lines.
package enum MovedChecksSyntax {
    /// A later call of a run whose checks move: `counter.add()`, after `lamp.flip()`.
    package struct Call {
        /// The call as written, `try` and the `self.` left out: `counter.add(amount: 2)`.
        package let text: String
        /// The member and the action: what `counter.add` names.
        package let member: String
        package let action: String
        package let arguments: String
        /// The calls before it in its run.
        package let before: [String]
        package let site: Syntax
    }

    package static func declarations(
        of model: StructDeclSyntax, header: Gate.ModelHeader, system: WiredSystemSyntax.System?,
        line: (Syntax) -> (file: String, line: Int)?
    ) -> [String] {
        let actions = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.filter {
            header.action(of: $0, in: model) != nil
        }
        var result = actions.map(checks)
        let owned = Set((system?.members ?? []).filter { !$0.isLinked }.map(\.handle))
        let linked = Set((system?.members ?? []).filter(\.isLinked).map { "$" + $0.handle })
        guard system != nil else { return result }
        var table: [String] = []
        for action in actions {
            let name = action.name.sourceIdentifierName
            let calls = moved(in: action, owned: owned, linked: linked)
            let parameters = (action.signature.parameterClause.parameters.map { parameter in
                "_ \((parameter.secondName ?? parameter.firstName).text): \(parameter.type.trimmedDescription)"
            }).joined(separator: ", ")
            let runs = calls.enumerated().map { index, call in
                "if _swiftTLAMoving > \(index) { try \(call.member)._swiftTLAChecks_\(call.action)(\(call.arguments)) }"
            }
            result.append("""
                func _swiftTLAMovedChecks_\(name)(_ _swiftTLAMoving: Int\(parameters.isEmpty ? "" : ", " + parameters)) throws {
                    \(runs.joined(separator: "\n"))
                }
                """)
            guard !calls.isEmpty else { continue }
            let entries = calls.map { call in
                let place = line(call.site)
                return ".init(call: \(String(reflecting: call.text)), "
                    + "before: [\(call.before.map { String(reflecting: $0) }.joined(separator: ", "))], "
                    + "file: \(String(reflecting: place?.file ?? "")), line: \(place?.line ?? 0))"
            }
            table.append("case \(String(reflecting: name)): [\(entries.joined(separator: ", "))]")
        }
        result.append("""
            /// The member calls of each action whose checks run before the calls written above them, with their lines.
            static func _swiftTLAMovedChecks(of _action: String) -> [SwiftTLA.MovedCheck] {
                switch _action {
                \(table.joined(separator: "\n"))
                default: []
                }
            }
            """)
        return result
    }

    /// `_swiftTLAChecks_<action>`: the action's leading `try #when` lines and the `let`s they read, as written.
    /// Each argument is taken only if a line reads it, so a call that moves evaluates no more than its checks.
    static func checks(_ action: FunctionDeclSyntax) -> String {
        let statements = Array(action.body?.statements ?? [])
        // The checks and the `let`s they read, back from the last check.
        var leading: [CodeBlockItemSyntax] = []
        var needed: Set<String> = []
        for item in statements.prefix(while: { when($0) != nil || isPlainLet($0) }).reversed() {
            if when(item) == nil {
                let name = item.item.as(VariableDeclSyntax.self)?.bindings.first?.pattern
                    .as(IdentifierPatternSyntax.self)?.identifier.text
                guard let name, needed.contains(name) else { continue }
            }
            leading.insert(item, at: 0)
            needed.formUnion(item.tokens(viewMode: .sourceAccurate).map(\.text))
        }
        let read = Set(leading.flatMap { $0.tokens(viewMode: .sourceAccurate).map(\.text) })
        let parameters = action.signature.parameterClause.parameters.map { parameter in
            let names = [parameter.firstName.text] + (parameter.secondName.map { [$0.text] } ?? [])
            let value = parameter.defaultValue.map { " " + $0.trimmedDescription } ?? ""
            return names.joined(separator: " ") + ": @autoclosure () -> \(parameter.type.trimmedDescription)" + value
        }
        let taken = action.signature.parameterClause.parameters.compactMap { parameter -> String? in
            let name = (parameter.secondName ?? parameter.firstName).text
            return read.contains(name) ? "let \(name) = \(name)()" : nil
        }
        // `#when` stands only in a step; this method is the step's first lines, so it calls what the word expands to.
        let lines = leading.map { item in when(item).map { "try SwiftTLA._when(\(WhenReason.arguments($0)))" } ?? item.trimmedDescription }
        return """
            func _swiftTLAChecks_\(action.name.sourceIdentifierName)(\(parameters.joined(separator: ", "))) throws {
                \((taken + lines).joined(separator: "\n"))
            }
            """
    }

    /// The later calls of each run of two or more member calls written one after another at the top of `action`.
    static func moved(in action: FunctionDeclSyntax, owned: Set<String>, linked: Set<String>) -> [Call] {
        var result: [Call] = []
        var run: [(member: String, action: String, text: String)] = []
        for item in action.body?.statements ?? [] {
            guard let call = memberCall(item), owned.contains(call.member) || linked.contains(call.member) else {
                run = []
                continue
            }
            if owned.contains(call.member), !run.isEmpty {
                result.append(Call(text: call.text, member: call.member, action: call.action, arguments: call.arguments,
                    before: run.map(\.text), site: call.site))
            }
            // A send to a `@Linked` member says no only when its queue is full, which the whole step decides.
            run.append((call.member, call.action, call.text))
        }
        return result
    }

    /// `try bell.press(...)`, `try self.bell.press(...)` and `try $chime.send(...)`.
    private struct Written {
        let member: String, action: String, arguments: String, text: String, site: Syntax
    }

    private static func memberCall(_ item: CodeBlockItemSyntax) -> Written? {
        var expression = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
        if let attempt = expression?.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil { expression = attempt.expression }
        guard let call = expression?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let access = call.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base else { return nil }
        var member = base.as(DeclReferenceExprSyntax.self)?.baseName.text
        if let inner = base.as(MemberAccessExprSyntax.self), inner.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
            member = inner.declName.baseName.text
        }
        guard let member else { return nil }
        let action = access.declName.baseName
        let arguments = call.arguments.trimmedDescription
        return Written(member: member, action: action.sourceIdentifierName, arguments: arguments,
            text: "\(member).\(action.text)(\(arguments))", site: Syntax(call))
    }

    /// The condition of `try #when(condition)`, when it holds no other model word.
    private static func when(_ item: CodeBlockItemSyntax) -> LabeledExprListSyntax? {
        let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
        guard let attempt = expression?.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil,
              let word = attempt.expression.as(MacroExpansionExprSyntax.self),
              "#" + word.macroName.text == ModelPrimitive.when.rawValue, word.trailingClosure == nil,
              !word.arguments.tokens(viewMode: .sourceAccurate).contains(where: { $0.tokenKind == .pound }) else { return nil }
        return word.arguments
    }

    /// `let name = value` that cannot throw or wait and holds no model word.
    private static func isPlainLet(_ item: CodeBlockItemSyntax) -> Bool {
        guard let declaration = item.item.as(VariableDeclSyntax.self), declaration.bindingSpecifier.tokenKind == .keyword(.let),
              declaration.bindings.count == 1, declaration.bindings.first?.pattern.is(IdentifierPatternSyntax.self) == true
        else { return false }
        return !declaration.tokens(viewMode: .sourceAccurate).contains {
            [.keyword(.try), .keyword(.await), .pound].contains($0.tokenKind)
        }
    }
}
