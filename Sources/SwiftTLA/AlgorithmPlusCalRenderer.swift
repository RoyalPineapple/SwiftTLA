import PlusCalSyntax
import TLAPlusParser
import TLAPlusSyntax

internal struct AuthoredPlusCalModule: Sendable {
    let name: String
    let extendsModules: [String]
    let constants: [String]
    let preludeDeclarations: [String]
    let algorithm: CompiledAuthoredPlusCalAlgorithmPlan
    let defineDeclarations: [String]
    let postTranslationDeclarations: [String]
    let refinements: [String]
    /// Our translation of the algorithm, placed where the official translator puts its own.
    let translation: [TLAModuleSource.Section]

    var supportDeclarations: [String] {
        constants + preludeDeclarations
    }
}

internal struct AlgorithmPlusCalRenderer {
    private typealias Section = TLAModuleSource.Section
    private static let contextualFieldPrefix = "SwiftTLA_PlusCalField_"

    let module: AuthoredPlusCalModule
    let formalRenderer: CompiledTLARenderer

    func render() throws -> TLAModuleSource {
        let algorithm = try algorithmSyntax()
        let comment = try commentTrivia(algorithm)
        // A definedness guard rendered only in the authored algorithm can request its own helper.
        var support = module.supportDeclarations
        let declared = Set(support)
        if let foldRight = formalRenderer.foldRightDefinition(), !declared.contains(foldRight) {
            support.insert(foldRight, at: module.constants.count)
        }
        support += formalRenderer.checkedCallDeclarations().filter { !declared.contains($0) }
        let prelude = support.isEmpty ? [""] : [""] + support + [""]
        let sections = prelude.map(Section.rendered) + [.trivia(comment)]
            + PlusCalTranslationSection.markedSections(module.translation)
            + (module.postTranslationDeclarations + module.refinements).map(Section.rendered)
        return TLAModuleSource(name: module.name, extends: module.extendsModules, sections: sections)
    }

    private func algorithmSyntax() throws -> AlgorithmSyntax {
        let plan = module.algorithm
        let name = try IdentifierSyntax(validating: plan.name)
        let variables = try declarations(plan.shared)
        let definitions: DefinitionBlockSyntax?
        if module.defineDeclarations.isEmpty {
            definitions = nil
        } else {
            let operators = try module.defineDeclarations.map { source in
                let declaration = try Parser.parseOperatorDefinition(source: source).requireCompleteSyntax()
                guard declaration.description == source else { throw incompatibleSyntax("define declaration") }
                return declaration
            }
            definitions = try DefinitionBlockSyntax(definitions: operators).withBodyTrivia(bodyTrivia(at: 0))
        }
        let procedures = try plan.procedures.map(procedure)
        let fair = plan.sequentialFairness == .weak
        if plan.processes.isEmpty {
            return try AlgorithmSyntax(name: name, variable: variables, definitionBlock: definitions,
                procedures: procedures, isFair: fair, statements: steps(plan.sequentialSteps))
                .withBodyTrivia(bodyTrivia(at: 0, beforeOpeningBrace: .newline))
        }
        return try AlgorithmSyntax(name: name, variable: variables, definitionBlock: definitions,
            procedures: procedures, isFair: fair, processes: plan.processes.map(process))
    }

    private func procedure(_ procedure: CompiledAuthoredPlusCalProcedure) throws -> ProcedureDeclSyntax {
        let name = try IdentifierSyntax(validating: formalRenderer.procedureName(procedure.id))
        let parameters = try procedure.parameters.map {
            try VariableBindingSyntax(name: IdentifierSyntax(validating: formalRenderer.binderName($0)))
        }
        return try ProcedureDeclSyntax(name: name, parameters: parameters, localVariables: declarations(procedure.locals),
            statements: steps(procedure.steps)).withBodyTrivia(bodyTrivia(at: 0, beforeOpeningBrace: .newline))
    }

    private func process(_ process: CompiledAuthoredPlusCalProcess) throws -> ProcessDeclSyntax {
        let fairness: ProcessDeclSyntax.Fairness? = switch process.fairness {
        case .none: nil
        case .weak: .weak
        case .strong: .strong
        }
        let name = try IdentifierSyntax(validating: process.name)
        let locals = try declarations(process.locals)
        let body = try steps(process.steps, fairnessExcluded: process.fairnessExcludedSteps)
        let op: ProcessDeclSyntax.BindingOperator
        let domain: ExprSyntax
        if let id = process.fixedID {
            op = .equals
            domain = try expression(id)
        } else {
            op = .membership
            if let members = process.domain.literalSetMembers {
                domain = try expression(.set(members.map { .literal(try $0.rendered(using: formalRenderer.layout)) }))
            } else {
                domain = try expression(process.domain)
            }
        }
        return try ProcessDeclSyntax(name: name, bindingOperator: op, domain: domain, fairness: fairness,
            localVariables: locals, statements: body).withBodyTrivia(bodyTrivia(at: 0, beforeOpeningBrace: .newline))
    }

    private func declarations(_ declarations: [CompiledAuthoredPlusCalState]) throws -> VariableDeclSyntax? {
        guard !declarations.isEmpty else { return nil }
        return try VariableDeclSyntax(bindings: declarations.map { declaration in
            let name = try IdentifierSyntax(validating: formalRenderer.variableName(declaration.variable))
            switch declaration.initialization {
            case .expression(let value): return try .init(name: name, initialValue: expression(value))
            case .memberOf(let set): return try .init(name: name, initialValue: expression(set), initializer: .membership)
            }
        })
    }

    private func steps(_ steps: [CompiledAuthoredPlusCalStep], fairnessExcluded: Set<ControlLocationID> = []) throws -> [StatementSyntax] {
        try steps.flatMap { step -> [StatementSyntax] in
            let label = try IdentifierSyntax(validating: formalRenderer.controlLocationFormalName(step.label))
            let modifier: LabeledStmtSyntax.Modifier? = fairnessExcluded.contains(step.label) ? .minus : nil
            if let condition = step.loopCondition {
                let predicate = try expression(condition)
                let body = try statements(step.statements, indent: 4)
                let loop = try WhileStmtSyntax(condition: predicate, statements: body).withBodyTrivia(bodyTrivia(at: 2))
                return [.labeled(.init(label: label, modifier: modifier, statement: .whileLoop(loop)))]
            }
            let body = try statements(step.statements, indent: 4)
            guard let first = body.first else { throw incompatibleSyntax("empty labeled step") }
            let labeled = try LabeledStmtSyntax(label: label, modifier: modifier, statement: first)
                .withStatementTrivia(.newline + .spaces(4))
            return [.labeled(labeled)] + body.dropFirst()
        }
    }

    private func statements(_ statements: [CompiledAuthoredPlusCalStatement], indent: Int) throws -> [StatementSyntax] {
        enum Work {
            case visit(CompiledAuthoredPlusCalStatement, Int)
            case assemble(Int, (ArraySlice<[StatementSyntax]>) throws -> [StatementSyntax])
        }
        var pending: [Work] = statements.reversed().map { .visit($0, indent) }
        var results: [[StatementSyntax]] = []
        while let work = pending.popLast() {
            switch work {
            case .assemble(let count, let combine):
                let combined = try combine(results.suffix(count))
                results.removeLast(count)
                results.append(combined)
            case .visit(let statement, let indent):
                switch statement {
                case .letBinding(let binder, let value, let body):
                    let name = try IdentifierSyntax(validating: formalRenderer.binderName(binder))
                    let guards = try definedness(of: value)
                    let value = try expression(value)
                    pending.append(.assemble(body.count) { children in
                        let with = try WithStmtSyntax(name: name, bindingOperator: .equals, domain: value,
                            statements: children.flatMap { $0 }, trailingSemicolon: true).withBodyTrivia(bodyTrivia(at: indent))
                        return guards + [.with(with)]
                    })
                    pending += body.reversed().map { .visit($0, indent + 2) }
                case .with(let binder, let domain, let body):
                    let name = try IdentifierSyntax(validating: formalRenderer.binderName(binder))
                    let domain = try expression(domain)
                    pending.append(.assemble(body.count) { children in
                        let with = try WithStmtSyntax(name: name, bindingOperator: .membership, domain: domain,
                            statements: children.flatMap { $0 }, trailingSemicolon: true).withBodyTrivia(bodyTrivia(at: indent))
                        return [.with(with)]
                    })
                    pending += body.reversed().map { .visit($0, indent + 2) }
                case .ifElse(let condition, let then, let otherwise):
                    let condition = try expression(condition)
                    pending.append(.assemble(then.count + otherwise.count) { children in
                        let yes = children.prefix(then.count).flatMap { $0 }
                        let no = otherwise.isEmpty ? nil : children.dropFirst(then.count).flatMap { $0 }
                        let trivia = try bodyTrivia(at: indent)
                        let branch = try IfStmtSyntax(condition: condition, thenStatements: yes, elseStatements: no,
                            trailingSemicolon: true).withBranchTrivia(thenBody: trivia, elseBody: no == nil ? nil : trivia)
                        return [.ifStatement(branch)]
                    })
                    pending += (then + otherwise).reversed().map { .visit($0, indent + 2) }
                case .either(let first, let second):
                    pending.append(.assemble(first.count + second.count) { children in
                        let clauses = try [EitherClauseSyntax(braced: children.prefix(first.count).flatMap { $0 }),
                            EitherClauseSyntax(braced: children.dropFirst(first.count).flatMap { $0 })]
                        let trivia = try bodyTrivia(at: indent)
                        let choice = try EitherStmtSyntax(clauses: clauses, trailingSemicolon: true)
                            .withClauseTrivia(at: 0, body: trivia)
                            .withClauseTrivia(at: 1, body: trivia)
                        return [.either(choice)]
                    })
                    pending += (first + second).reversed().map { .visit($0, indent + 2) }
                default:
                    results.append(try leaf(statement))
                }
            }
        }
        return results.flatMap { $0 }
    }

    private func leaf(_ statement: CompiledAuthoredPlusCalStatement) throws -> [StatementSyntax] {
        switch statement {
        case .when(let condition):
            return try definedness(of: condition) + [.guardStatement(.init(.when, condition: expression(condition)))]
        case .assert(let condition): return try [.assertStatement(.init(condition: expression(condition)))]
        case .set(let target, let value): return try [.assignment(assignment(target, value: value))]
        case .parallel(let assignments):
            let typed = try assignments.map { try assignment($0.target, value: $0.value) }
            guard let first = typed.first else { throw incompatibleSyntax("empty parallel assignment") }
            if typed.count == 1 { return [.assignment(first)] }
            return [.multipleAssignment(.init(first, typed[1], additionalAssignments: Array(typed.dropFirst(2))))]
        case .goto(let label):
            let target = try IdentifierSyntax(validating: formalRenderer.controlLocationFormalName(label))
            return [.gotoStatement(.init(target: target))]
        case .call(let target, let arguments):
            let name = try IdentifierSyntax(validating: formalRenderer.procedureName(target))
            return try [.call(.init(name: name, arguments: arguments.map(expression)))]
        case .return: return [.returnStatement(.init())]
        case .skip: return [.skip(.init())]
        case .letBinding, .with, .ifElse, .either: throw incompatibleSyntax("compound statement at leaf")
        }
    }

    private func assignment(_ target: CompiledAuthoredPlusCalLValue, value: CompiledExpression) throws -> AssignmentStmtSyntax {
        var cursor = target
        var path: [AssignmentPathSyntax.Component] = []
        while true {
            switch cursor {
            case .root(let variable):
                let name = try IdentifierSyntax(validating: formalRenderer.variableName(variable))
                let value = try expression(value)
                guard let first = path.popLast() else { return .init(target: name, value: value) }
                return .init(target: .init(name: name, first: first, additionalComponents: Array(path.reversed())), value: value)
            case .function(let base, let key), .element(let base, let key):
                path.append(try .index(.init(expression(key))))
                cursor = base
            case .field(let base, let name):
                path.append(try .field(.init(name: assignmentFieldName(name))))
                cursor = base
            }
        }
    }

    private func assignmentFieldName(_ name: String) throws -> IdentifierSyntax {
        if !name.hasPrefix(Self.contextualFieldPrefix), let identifier = try? IdentifierSyntax(validating: name) {
            return identifier
        }
        // PlusCalSyntax 0.0.7 requires a declaration identifier after a dot. Preserve contextual
        // TLA+ record fields by encoding this selector and restoring its spelling at that token.
        guard isTLARecordFieldName(name) else { throw incompatibleSyntax("invalid assignment selector \(name)") }
        return try IdentifierSyntax(validating: Self.contextualFieldPrefix + name)
    }

    private func definedness(of value: CompiledExpression) throws -> [StatementSyntax] {
        guard let source = try formalRenderer.evaluationDefined(value) else { return [] }
        return try [.guardStatement(.init(.when, condition: expression(.text(source))))]
    }

    private func expression(_ value: CompiledExpression) throws -> ExprSyntax {
        try expression(formalRenderer.stateSource(value))
    }

    private func expression(_ source: TLAExpressionSource) throws -> ExprSyntax {
        if let expression = source.expression { return expression }
        let spelling = source.description
        let expression = try Parser.parseExpression(source: spelling).requireCompleteSyntax()
        guard expression.description == spelling else { throw incompatibleSyntax("expression trivia") }
        return expression
    }

    private func bodyTrivia(at indent: Int, beforeOpeningBrace: Trivia = .space) throws -> BracedBodyTrivia {
        try BracedBodyTrivia(beforeOpeningBrace: beforeOpeningBrace, beforeEachItem: .newline + .spaces(indent + 2),
            beforeClosingBrace: .newline + .spaces(indent))
    }

    private func incompatibleSyntax(_ part: String) -> CompilationDiagnostic {
        .init(code: .invalidAuthoredPlusCalPlan, stage: .rendering, path: "plusCal.syntax",
            expected: "source-preserving PlusCal construction", actual: part,
            nextSafeAction: "Inspect the authored PlusCal construct and its syntax tree.")
    }

    // Public constructors lay out declarations and direct body items uniformly. Preserve the compiler's
    // existing unindented headers and the deeper indentation of statements following a label.
    private func commentTrivia(_ algorithm: AlgorithmSyntax) throws -> Trivia {
        _ = try algorithm.commentTrivia()
        var leading: [SyntaxIdentifier: Trivia] = [:]
        func variables(_ declaration: VariableDeclSyntax?) {
            guard let declaration else { return }
            leading[declaration.keyword.id] = .newline
            for binding in declaration.bindings { leading[binding.nameToken.id] = .newline + .spaces(2) }
        }
        func statements(_ body: StatementListSyntax) {
            for statement in body {
                if case .labeled(let labeled) = statement {
                    leading[labeled.labelToken.id] = .newline + .spaces(2)
                } else if let token = statement.tokens().first {
                    leading[token.id] = .newline + .spaces(4)
                }
            }
        }
        variables(algorithm.variable)
        if let definitions = algorithm.definitionBlock { leading[definitions.keyword.id] = .newline }
        if let procedures = algorithm.procedures {
            for procedure in procedures {
                leading[procedure.keyword.id] = .newlines(2)
                variables(procedure.localVariables)
                statements(procedure.statements)
            }
        }
        if let processes = algorithm.processes {
            for process in processes {
                leading[(process.fairKeyword ?? process.keyword).id] = .newlines(2)
                variables(process.localVariables)
                statements(process.statements)
            }
        }
        if let body = algorithm.statements { statements(body) }
        let assignmentFields = contextualAssignmentFields(in: algorithm)
        let comment = algorithm.tokens().map { token in
            if let field = assignmentFields[token.id] {
                return String(decoding: token.leadingTrivia, as: UTF8.self) + field
            }
            return leading[token.id].map { token.withLeadingTrivia($0).description } ?? token.description
        }.joined()
        return .blockComment(comment)
    }

    private func contextualAssignmentFields(in algorithm: AlgorithmSyntax) -> [SyntaxIdentifier: String] {
        var fields: [SyntaxIdentifier: String] = [:]
        var pending = [Syntax(algorithm)]
        while let node = pending.popLast() {
            if let field = AssignmentFieldSyntax(node), field.name.text.hasPrefix(Self.contextualFieldPrefix) {
                fields[field.nameToken.id] = String(field.name.text.dropFirst(Self.contextualFieldPrefix.count))
            } else {
                pending.append(contentsOf: node.children(viewMode: .all))
            }
        }
        return fields
    }
}

extension CompiledAuthoredPlusCalAlgorithmPlan {
    /// The implicit initial control in a regular translation of this algorithm.
    func initialControl(for variable: VariableID, renderer: CompiledTLARenderer) throws -> String {
        func label(_ step: CompiledAuthoredPlusCalStep) throws -> String {
            try TLAValue.string(renderer.controlLocationFormalName(step.label)).description
        }
        let name = try renderer.variableName(variable)
        if let entry = sequentialSteps.first { return "\(name) = \(try label(entry))" }
        let domains = try processes.compactMap { process -> (domain: String, entry: String)? in
            guard let first = process.steps.first else { return nil }
            return (try renderer.state(process.domain), try label(first))
        }
        guard let first = domains.first, let process = processes.first else {
            throw CompilationDiagnostic(code: .invalidAuthoredPlusCalPlan, stage: .rendering,
                path: "plusCal.initialControl", expected: "an authored first label to initialize control",
                actual: "no process or sequential entry", nextSafeAction: "Compile the original algorithm with its entry label.")
        }
        let binder = try renderer.binderName(process.binder)
        if domains.count == 1 { return "\(name) = [\(binder) \\in \(first.domain) |-> \(first.entry)]" }
        let domain = domains.map { "(\($0.domain))" }.joined(separator: " \\cup ")
        let cases = domains.map { "\(binder) \\in (\($0.domain)) -> \($0.entry)" }.joined(separator: " [] ")
        return "\(name) = [\(binder) \\in (\(domain)) |-> CASE \(cases)]"
    }
}
