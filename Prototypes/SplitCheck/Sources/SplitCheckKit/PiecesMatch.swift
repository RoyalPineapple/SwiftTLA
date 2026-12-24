import Foundation
import SwiftParser
import SwiftSyntax

/// The models of a system as the kit reads them from its source folder: the author's (`models`) and the pieces in
/// `Split/` (`pieces`). `Split.gen/` is not built and not read.
struct SystemSource {
    var models: [String: StructDeclSyntax] = [:]
    var pieces: [String: StructDeclSyntax] = [:]

    init(directory: URL) throws {
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else { return }
        for case let file as URL in files where file.pathExtension == "swift" {
            let components = file.standardizedFileURL.pathComponents
            if components.contains("Split.gen") { continue }
            let finder = ModelFinder(viewMode: .sourceAccurate)
            finder.walk(Parser.parse(source: try String(contentsOf: file, encoding: .utf8)))
            for decl in finder.models {
                if components.contains("Split") { pieces[decl.name.text] = decl } else { models[decl.name.text] = decl }
            }
        }
    }
}

private final class ModelFinder: SyntaxVisitor {
    var models: [StructDeclSyntax] = []

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        if node.attributes.contains(where: { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "TLAModel" }) {
            models.append(node)
        }
        return .skipChildren
    }
}

/// A declaration's tokens, without comments and spacing, with type names renamed by `map`. A name after a `.` is a
/// member's name and stays: `Kitchen.Output` becomes `KitchenStandIn.Output`, `.kitchen` stays.
func tokens(_ node: some SyntaxProtocol, renaming map: [String: String] = [:]) -> [String] {
    node.tokens(viewMode: .sourceAccurate).map { token in
        guard case .identifier(let text) = token.tokenKind, let replacement = map[text],
              token.previousToken(viewMode: .sourceAccurate)?.tokenKind != .period else { return token.text }
        return replacement
    }
}

/// The stored property `name` of a model, with its attributes and value.
func property(_ name: String, of model: StructDeclSyntax) -> VariableDeclSyntax? {
    model.memberBlock.members.lazy.compactMap { $0.decl.as(VariableDeclSyntax.self) }.first { decl in
        decl.bindings.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name }
    }
}

/// A member property's attributes and binding as tokens, with `@Linked` written out as `@Linked(capacity: 1)` (the
/// default capacity), so the same wall reads the same however it is spelled.
func memberDeclaration(_ decl: VariableDeclSyntax) -> [String] {
    decl.attributes.flatMap { element -> [String] in
        if let attribute = element.as(AttributeSyntax.self), attribute.attributeName.trimmedDescription == "Linked",
           attribute.arguments == nil {
            return ["@", "Linked", "(", "capacity", ":", "1", ")"]
        }
        return tokens(element)
    } + tokens(decl.bindings)
}

/// The stored properties of a model that hold a member (`@Linked` or `@Owned`).
func memberProperties(of model: StructDeclSyntax) -> [VariableDeclSyntax] {
    model.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.filter { decl in
        decl.attributes.contains {
            let name = $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription
            return name == "Linked" || name == "Owned"
        }
    }
}

/// The `@Outputs(of: \Self.$role)` handler of a model, if it has one.
func outputsHandler(of model: StructDeclSyntax, role: String) -> FunctionDeclSyntax? {
    model.memberBlock.members.lazy.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.first { function in
        function.attributes.contains { element in
            guard let attribute = element.as(AttributeSyntax.self), attribute.attributeName.trimmedDescription == "Outputs"
            else { return false }
            return attribute.arguments?.trimmedDescription.replacingOccurrences(of: " ", with: "") == "of:\\Self.$\(role)"
        }
    }
}

/// One arm of a handler that is a single `switch` over its output: the cases it names, whether it drops them (the
/// gate's rule: only `break`, the case named with no payload test, no `where`), and, for a case it takes whatever the
/// payload, the arm's code.
struct HandlerArms {
    /// Cases the handler drops before they enter the outbox.
    var dropped: Set<String> = []
    /// For each case the first arm takes with no payload test, no `where` and code that does not read the output:
    /// that code, as tokens joined by spaces. Such an arm does the same for every output of the case.
    var payloadBlind: [String: String] = [:]
    /// For each payload-blind case whose arm is only `try #when(x)`, `x`: a field of the harness's own, or `true`. Such
    /// a drain is enabled exactly when `x` holds and changes nothing.
    var guardOnly: [String: String] = [:]

    init(_ handler: FunctionDeclSyntax?) {
        guard let handler, let body = handler.body, body.statements.count == 1,
              let parameter = handler.signature.parameterClause.parameters.first,
              let switched = body.statements.first?.item.as(ExpressionStmtSyntax.self)?.expression.as(SwitchExprSyntax.self)
                ?? body.statements.first?.item.as(SwitchExprSyntax.self) else { return }
        let parameterName = (parameter.secondName ?? parameter.firstName).text
        guard switched.subject.as(DeclReferenceExprSyntax.self)?.baseName.text == parameterName else { return }
        var named: Set<String> = []
        for element in switched.cases {
            guard let arm = element.as(SwitchCaseSyntax.self) else { return }
            guard case .case(let label) = arm.label else {
                // A default arm takes every case not named before it, with code of its own: none is payload-blind.
                return
            }
            let onlyBreaks = arm.statements.count == 1 && arm.statements.first?.item.is(BreakStmtSyntax.self) == true
            let code = arm.statements.flatMap { tokens($0) }
            let readsOutput = code.contains(parameterName)
            for item in label.caseItems {
                guard let name = Self.caseName(item.pattern) else { return }
                defer { named.insert(name) }
                guard !named.contains(name) else { continue }
                let blind = item.whereClause == nil && Self.ignoresPayload(item.pattern)
                if onlyBreaks && blind {
                    dropped.insert(name)
                } else if blind && !readsOutput && !onlyBreaks {
                    payloadBlind[name] = code.joined(separator: " ")
                    // `#when` is two tokens, `#` and `when`.
                    if code.count == 6, code[0] == "try", code[1] == "#", code[2] == "when", code[3] == "(", code[5] == ")" {
                        guardOnly[name] = code[4]
                    }
                }
            }
        }
    }

    /// The gate's rule (`OutputGraphReader.ignoresPayload`): `.name`, or `.name(_, …)` with only wildcards.
    static func ignoresPayload(_ pattern: PatternSyntax) -> Bool {
        guard let expression = pattern.as(ExpressionPatternSyntax.self)?.expression else { return false }
        guard let call = expression.as(FunctionCallExprSyntax.self) else { return true }
        return call.arguments.allSatisfy {
            $0.expression.is(DiscardAssignmentExprSyntax.self)
                || $0.expression.as(PatternExprSyntax.self)?.pattern.is(WildcardPatternSyntax.self) == true
        }
    }

    /// The output a case pattern names: `.name`, `.name(...)`, `let .name(...)`, `.name(let x)`.
    static func caseName(_ pattern: PatternSyntax) -> String? {
        var expression: ExprSyntax
        if let value = pattern.as(ValueBindingPatternSyntax.self) {
            return caseName(value.pattern)
        } else if let value = pattern.as(ExpressionPatternSyntax.self) {
            expression = value.expression
        } else {
            return nil
        }
        if let call = expression.as(FunctionCallExprSyntax.self) { expression = call.calledExpression }
        guard let member = expression.as(MemberAccessExprSyntax.self), member.base == nil else { return nil }
        return member.declName.baseName.text
    }
}

/// What the kit reads from a wall's source: P0's verdict, and what P1 and P3 need from the harness's code.
struct WallSource {
    var premise: PremiseResult
    /// Output cases the harness drops (P0 checks the holder drops the same ones).
    var droppedOutputs: Set<String>
    /// The harness's arms that take a case whatever its payload, by case (P3).
    var drainArms: [String: String]
    /// The harness's arms that are only `try #when(x)`, by case (P3).
    var drainGuards: [String: String]
}

/// P0 (attack630 A5, AttackRoomCopy): the pieces that ran are this system's, checked on their declarations.
///
/// - The holder's piece is `<holder>With<member>StandIn`, the stand-in `<member>StandIn`, the harness
///   `<member>Harness` (by the machines' declaration names), and the full system is the holder.
/// - Every model in `Split/` named `<X>With<member>StandIn` is the author's `X` with `member` renamed to its stand-in
///   and each such `X` renamed to its copy, token for token (comments and spacing aside), and the holder's copy is one
///   of them. So the holder side is the holder with the member replaced and nothing else: no capacity, guard, step or
///   claim differs (a copy with a smaller wall capacity holds a claim the holder breaks: RoomCopy.tla).
/// - The harness holds exactly one member, the wall's: the same attributes (capacity) and value as the holder's
///   `role` property; it has no process (its environment's steps are its inputs and drains, P3); and its
///   `@Outputs(of:)` handler drops exactly the cases the holder's drops (a case the harness keeps and the holder drops
///   would fill the member's outbox only in the harness; one it drops and the holder keeps would hide outputs from P1).
///
/// - A2: the wall has one sender: the holder itself or one member it gives the wall's role, never two.
///
/// The stand-in itself is checked by P1, the harness's environment by P3.
func checkPiecesAreTheSystems(sourceDirectory: URL, holder: String, holderPiece: String, member: String, role: String,
                              standIn: String, harness: String?) throws -> WallSource {
    let started = Date()
    let source = try SystemSource(directory: sourceDirectory)
    var problems: [String] = []
    var compared = 0
    let suffix = "With\(member)StandIn"
    if holderPiece != holder + suffix { problems.append("the holder's piece is \(holderPiece), not \(holder + suffix)") }
    if standIn != member + "StandIn" { problems.append("the stand-in is \(standIn), not \(member)StandIn") }
    if let harness, harness != member + "Harness" { problems.append("the harness is \(harness), not \(member)Harness") }
    let holderModel = source.models[holder]
    if holderModel == nil { problems.append("no model \(holder) in the source") }
    if source.models[member] == nil { problems.append("no model \(member) in the source") }

    // A2: one sender. The holder sending into the wall itself and a member of it bound to the wall's role
    // (`Writer(register: \Self.$register)`), or two bound members, are two senders into one inbox: the wall goes to
    // the full check (catalog S3, L5; CatalogSS4, CatalogSL7). Counted from the declarations: each member property whose
    // value names `$role`, and the holder itself when a method body of its own names `$role`.
    if let holderModel {
        let bound = holderModel.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
            .filter { $0.bindings.contains { $0.initializer.map { tokens($0.value).contains("$" + role) } ?? false } }
        let holderSends = holderModel.memberBlock.members.contains { item in
            item.decl.as(FunctionDeclSyntax.self)?.body.map { tokens($0).contains("$" + role) } ?? false
        }
        if bound.count + (holderSends ? 1 : 0) > 1 {
            problems.append("\(holder) has \(bound.count + (holderSends ? 1 : 0)) senders into the wall's inbox ("
                + (holderSends ? "itself, " : "") + bound.map { $0.bindings.trimmedDescription }.joined(separator: ", ")
                + "): two senders into one inbox (A2)")
        }
    }

    // The holder side: substitution only.
    let copies = source.pieces.keys.filter { $0.hasSuffix(suffix) }.sorted()
    if !copies.contains(holderPiece) { problems.append("no \(holderPiece) in Split/") }
    var map = [member: standIn]
    for copy in copies { map[String(copy.dropLast(suffix.count))] = copy }
    for copy in copies {
        compared += 1
        let original = String(copy.dropLast(suffix.count))
        guard let model = source.models[original], let piece = source.pieces[copy] else {
            problems.append("\(copy) copies \(original), which is not in the source")
            continue
        }
        let expected = tokens(model, renaming: map)
        let actual = tokens(piece)
        if expected != actual {
            let index = zip(expected, actual).enumerated().first { $0.element.0 != $0.element.1 }?.offset
                ?? min(expected.count, actual.count)
            func around(_ list: [String]) -> String {
                list[max(0, index - 6)..<min(list.count, index + 6)].joined(separator: " ")
            }
            problems.append("\(copy) is not \(original) with \(member) replaced: at token \(index) it has "
                + "`\(around(actual))` where the substitution gives `\(around(expected))`")
        }
    }

    // The harness: the wall's member, as the holder holds it.
    var dropped: Set<String> = []
    var drainArms: [String: String] = [:]
    var drainGuards: [String: String] = [:]
    if let harness, let harnessModel = source.pieces[harness] {
        compared += 1
        let members = memberProperties(of: harnessModel)
        let wall = holderModel.flatMap { property(role, of: $0) }
        let heldRoles = members.flatMap { $0.bindings.compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text } }
        if heldRoles != [role] {
            problems.append("\(harness) must hold exactly one member, `\(role)`")
        } else if let wall, let held = property(role, of: harnessModel) {
            let wallText = memberDeclaration(wall)
            let heldText = memberDeclaration(held)
            if wallText != heldText {
                problems.append("\(harness) holds `\(held.trimmedDescription)`, the holder `\(wall.trimmedDescription)`")
            }
        } else {
            problems.append("\(holder) has no property `\(role)`")
        }
        if harnessModel.memberBlock.members.contains(where: { item in
            item.decl.as(FunctionDeclSyntax.self)?.attributes.contains {
                $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "Process"
            } == true
        }) {
            problems.append("\(harness) has a process of its own")
        }
        let harnessArms = HandlerArms(outputsHandler(of: harnessModel, role: role))
        let holderArms = HandlerArms(holderModel.flatMap { outputsHandler(of: $0, role: role) })
        dropped = harnessArms.dropped
        drainArms = harnessArms.payloadBlind
        drainGuards = harnessArms.guardOnly
        if harnessArms.dropped != holderArms.dropped {
            problems.append("\(harness) drops \(harnessArms.dropped.sorted()), \(holder) drops \(holderArms.dropped.sorted())")
        }
    } else {
        problems.append("no harness in Split/")
    }
    let premise = PremiseResult(name: .piecesAreTheSystems, held: problems.isEmpty, edges: compared,
                                uncoveredEdges: problems.count, states: 0, seconds: Date().timeIntervalSince(started),
                                note: problems.joined(separator: "; "))
    return WallSource(premise: premise, droppedOutputs: dropped, drainArms: drainArms, drainGuards: drainGuards)
}
