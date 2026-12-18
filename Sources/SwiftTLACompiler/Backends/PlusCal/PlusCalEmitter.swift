import TLAPlusSyntax
import SwiftTLA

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

internal struct PlusCalEmitter {
    private typealias Section = TLAModuleSource.Section

    let module: AuthoredPlusCalModule
    let formalRenderer: TLAEmitter

    func render() throws -> TLAModuleSource {
        let comment = try algorithmComment()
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

    /// The C-syntax algorithm comment, checked by parsing it as the translator does.
    private func algorithmComment() throws -> String {
        let plan = module.algorithm
        var text = "(*--\(plan.sequentialFairness == .weak ? "fair " : "")algorithm \(try name(plan.name)) {"
        text += try declarations(module.algorithm.shared)
        if !module.defineDeclarations.isEmpty {
            text += "\ndefine {" + module.defineDeclarations.map { "\n  " + $0 }.joined() + "\n}"
        }
        for procedure in plan.procedures { text += try self.procedure(procedure) }
        if plan.processes.isEmpty {
            text += try body(plan.sequentialSteps)
        } else {
            for process in plan.processes { text += try self.process(process) }
        }
        return text + "\n} *)"
    }

    private func procedure(_ procedure: CompiledAuthoredPlusCalProcedure) throws -> String {
        let procedureName = try name(formalRenderer.procedureName(procedure.id))
        let parameters = try procedure.parameters.map { try name(formalRenderer.binderName($0)) }
        return "\n\nprocedure \(procedureName)(\(parameters.joined(separator: ", ")))" + (try declarations(procedure.locals))
            + (try body(procedure.steps))
    }

    private func process(_ process: CompiledAuthoredPlusCalProcess) throws -> String {
        let fairness = switch process.fairness {
        case .none: ""
        case .weak: "fair "
        case .strong: "fair+ "
        }
        let binding: String
        if let id = process.fixedID {
            binding = "= " + (try expression(id))
        } else if let members = process.domain.literalSetMembers {
            binding = "\\in " + (try TLAExpressionSource.set(members.map { try .literal(try $0.rendered(using: formalRenderer.layout)) }).description)
        } else {
            binding = "\\in " + (try expression(process.domain))
        }
        return "\n\n\(fairness)process (\(try name(process.name)) \(binding))" + (try declarations(process.locals))
            + (try body(process.steps, fairnessExcluded: process.fairnessExcludedSteps))
    }

    private func declarations(_ declarations: [CompiledAuthoredPlusCalState]) throws -> String {
        guard !declarations.isEmpty else { return "" }
        let bindings = try declarations.map { declaration in
            let variable = try name(formalRenderer.variableName(declaration.variable))
            switch declaration.initialization {
            case .expression(let value): return "\n  \(variable) = \(try expression(value))"
            case .memberOf(let set): return "\n  \(variable) \\in \(try expression(set))"
            }
        }
        return "\nvariables" + bindings.joined(separator: ",") + ";"
    }

    /// A process, procedure or sequential body: labels at two spaces, their statements at four.
    private func body(_ steps: [CompiledAuthoredPlusCalStep], fairnessExcluded: Set<ControlLocationID> = []) throws -> String {
        var text = "\n{"
        for step in steps {
            let label = try name(formalRenderer.controlLocationFormalName(step.label))
                + (fairnessExcluded.contains(step.label) ? ":-" : ":")
            if let condition = step.loopCondition {
                text += "\n  \(label) while (\(try expression(condition))) {"
                    + (try statements(step.statements, indent: 4)) + "\n  };"
            } else {
                guard !step.statements.isEmpty else { throw incompatibleSyntax("empty labeled step") }
                text += "\n  \(label)" + (try statements(step.statements, indent: 4))
            }
        }
        return text + "\n}"
    }

    /// Each statement on its own line at `indent`, terminated by a semicolon.
    private func statements(_ statements: [CompiledAuthoredPlusCalStatement], indent: Int) throws -> String {
        let line = "\n" + String(repeating: " ", count: indent)
        var text = ""
        for statement in statements {
            switch statement {
            case .letBinding(let binder, let value, let body):
                text += try definedness(of: value).map { line + $0 }.joined()
                text += line + "with (\(try name(formalRenderer.binderName(binder))) = \(try expression(value))) {"
                    + (try self.statements(body, indent: indent + 2)) + line + "};"
            case .with(let binder, let domain, let body):
                text += line + "with (\(try name(formalRenderer.binderName(binder))) \\in \(try expression(domain))) {"
                    + (try self.statements(body, indent: indent + 2)) + line + "};"
            case .ifElse(let condition, let then, let otherwise):
                text += line + "if (\(try expression(condition))) {" + (try self.statements(then, indent: indent + 2))
                if !otherwise.isEmpty {
                    text += line + "} else {" + (try self.statements(otherwise, indent: indent + 2))
                }
                text += line + "};"
            case .either(let first, let second):
                text += line + "either {" + (try self.statements(first, indent: indent + 2))
                    + line + "} or {" + (try self.statements(second, indent: indent + 2)) + line + "};"
            default:
                text += try leaf(statement).map { line + $0 }.joined()
            }
        }
        return text
    }

    private func leaf(_ statement: CompiledAuthoredPlusCalStatement) throws -> [String] {
        switch statement {
        case .when(let condition):
            return try definedness(of: condition) + ["when \(try expression(condition));"]
        case .assert(let condition): return ["assert \(try expression(condition));"]
        case .set(let target, let value): return [try assignment(target, value: value) + ";"]
        case .parallel(let assignments):
            guard !assignments.isEmpty else { throw incompatibleSyntax("empty parallel assignment") }
            return [try assignments.map { try assignment($0.target, value: $0.value) }.joined(separator: " || ") + ";"]
        case .goto(let label): return ["goto \(try name(formalRenderer.controlLocationFormalName(label)));"]
        case .call(let target, let arguments):
            let procedureName = try name(formalRenderer.procedureName(target))
            return ["call \(procedureName)(\(try arguments.map { try expression($0) }.joined(separator: ", ")));"]
        case .return: return ["return;"]
        case .skip: return ["skip;"]
        case .letBinding, .with, .ifElse, .either: throw incompatibleSyntax("compound statement at leaf")
        }
    }

    private func assignment(_ target: CompiledAuthoredPlusCalLValue, value: IRExpr) throws -> String {
        var cursor = target
        var path: [String] = []
        while true {
            switch cursor {
            case .root(let variable):
                let value = grouped(try expression(value), protecting: "||")
                return try name(formalRenderer.variableName(variable)) + path.reversed().joined() + " := " + value
            case .function(let base, let key), .element(let base, let key):
                path.append("[" + grouped(grouped(try expression(key), protecting: ","), protecting: ":=") + "]")
                cursor = base
            case .field(let base, let name):
                path.append("." + name)
                cursor = base
            }
        }
    }

    /// Parenthesize an operand whose top level holds a PlusCal statement delimiter.
    private func grouped(_ expression: String, protecting delimiter: String) -> String {
        var depth = 0
        for token in ExprSyntax(stringLiteral: expression).tokens(viewMode: .sourceAccurate) {
            switch token.text {
            case "(", "[", "{", "<<": depth += 1
            case ")", "]", "}", ">>", "]_", ">>_": depth -= 1
            case delimiter where depth == 0: return "(\(expression))"
            default: break
            }
        }
        return expression
    }

    private func definedness(of value: IRExpr) throws -> [String] {
        guard let source = try formalRenderer.evaluationDefined(value) else { return [] }
        return ["when \(source.text);"]
    }

    private func expression(_ value: IRExpr) throws -> String {
        // Operands keep the formal module's spelling, which the PlusCal translator copies.
        try formalRenderer.stateSource(value).description
    }

    /// A declared name, label or procedure, which must be a TLA+ identifier.
    private func name(_ spelling: String) throws -> String {
        guard TLAModuleSource.syntaxIdentifier(spelling) != nil else { throw incompatibleSyntax("identifier \(spelling)") }
        return spelling
    }

    private func incompatibleSyntax(_ part: String) -> CompilationDiagnostic {
        .init(code: .invalidAuthoredPlusCalPlan, stage: .rendering, path: "plusCal.syntax",
            expected: "source-preserving PlusCal construction", actual: part,
            nextSafeAction: "Inspect the authored PlusCal construct and its syntax tree.")
    }
}

extension CompiledAuthoredPlusCalAlgorithmPlan {
    /// The implicit initial control in a regular translation of this algorithm.
    func initialControl(for variable: VariableID, renderer: TLAEmitter) throws -> String {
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
