import PlusCalSyntax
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
    let translation: [String]

    var supportDeclarations: [String] {
        constants + preludeDeclarations
    }
}

internal struct AlgorithmPlusCalRenderer {
    private typealias Section = TLAModuleSource.Section

    let module: AuthoredPlusCalModule
    let formalRenderer: CompiledTLARenderer

    init(module: AuthoredPlusCalModule, formalRenderer: CompiledTLARenderer) {
        self.module = module
        self.formalRenderer = formalRenderer
    }

    func render() throws -> TLAModuleSource {
        try render(module)
    }

    private func render(_ module: AuthoredPlusCalModule) throws -> TLAModuleSource {
        let model = module.algorithm
        // TLA+ spells negative values through the unary `-.` operator from
        // `Integers`.  PlusCal's translator preserves that operator in the
        // generated module, so every rendered source must make it available.
        var lines: [Section] = []
        let fairness = model.sequentialFairness == .weak ? "fair " : ""
        lines.append(.rendered("(*--\(fairness)algorithm \(model.name) {"))

        if model.shared.isEmpty == false {
            lines.append(.rendered("variables"))
            lines += try declarations(model.shared, indent: "  ", terminator: ";")
        }
        if !module.defineDeclarations.isEmpty {
            lines.append(.rendered("define {"))
            lines += module.defineDeclarations.map { .rendered("  \($0)") }
            lines.append(.rendered("}"))
        }

        for procedure in model.procedures {
            lines += try render(procedure: procedure)
        }
        for process in model.processes {
            lines += try render(process: process)
        }

        if model.sequentialSteps.isEmpty == false {
            lines.append(.rendered("{"))
            for step in model.sequentialSteps {
                lines += try render(step: step, indent: "  ")
            }
            lines.append(.rendered("}"))
        }
        lines.append(.rendered("} *)"))
        lines.append(.rendered("\\* BEGIN TRANSLATION"))
        lines += module.translation.map(Section.rendered)
        lines.append(.rendered("\\* END TRANSLATION"))
        lines += module.postTranslationDeclarations.map(Section.rendered)
        lines += module.refinements.map(Section.rendered)
        // A definedness guard rendered only in the authored algorithm can request its own helper.
        var support = module.supportDeclarations
        let declared = Set(support)
        // A checked action can use a fold cell even when the authored statement uses FoldRight.
        if let foldRight = formalRenderer.foldRightDefinition(), !declared.contains(foldRight) {
            support.insert(foldRight, at: module.constants.count)
        }
        support += formalRenderer.checkedCallDeclarations().filter { !declared.contains($0) }
        let prelude = support.isEmpty ? [""] : [""] + support + [""]
        return TLAModuleSource(name: module.name, extends: module.extendsModules, sections: prelude.map(Section.rendered) + lines)
    }

    private func render(procedure: CompiledAuthoredPlusCalProcedure) throws -> [Section] {
        let name = try formalRenderer.procedureName(procedure.id)
        let parameters = try procedure.parameters.map(formalRenderer.binderName)
        var lines: [Section] = [.rendered(""), .rendered("procedure \(name)(\(parameters.joined(separator: ", ")))")]
        if procedure.locals.isEmpty == false {
            lines.append(.rendered("variables"))
            lines += try declarations(procedure.locals, indent: "  ", terminator: ";")
        }
        lines.append(.rendered("{"))
        for step in procedure.steps {
            lines += try render(step: step, indent: "  ")
        }
        lines.append(.rendered("}"))
        return lines
    }

    private func render(process: CompiledAuthoredPlusCalProcess) throws -> [Section] {
        let fairness: String
        switch process.fairness {
        case .none: fairness = ""
        case .weak: fairness = "fair "
        case .strong: fairness = "fair+ "
        }
        let header: String
        if let id = process.fixedID {
            header = "\(process.name) = \(try formalRenderer.state(id))"
        } else {
            let domain = try process.domain.literalSetMembers.map(set) ?? formalRenderer.state(process.domain)
            header = "\(process.name) \\in \(domain)"
        }
        var lines: [Section] = [.rendered(""), .rendered("\(fairness)process (\(header))")]
        if process.locals.isEmpty == false {
            lines.append(.rendered("variables"))
            lines += try declarations(process.locals, indent: "  ", terminator: ";")
        }
        lines.append(.rendered("{"))
        for step in process.steps {
            lines += try render(step: step, indent: "  ",
                fairnessExcluded: process.fairnessExcludedSteps.contains(step.label))
        }
        lines.append(.rendered("}"))
        return lines
    }

    private func declarations(
        _ declarations: [CompiledAuthoredPlusCalState],
        indent: String,
        terminator: String
    ) throws -> [Section] {
        try declarations.enumerated().map { index, declaration in
            let suffix = index == declarations.index(before: declarations.endIndex) ? terminator : ","
            let name = try formalRenderer.variableName(declaration.variable)
            let initializer: String
            switch declaration.initialization {
            case .expression(let value): initializer = "= \(try expression(value))"
            case .memberOf(let set): initializer = "\\in \(try expression(set))"
            }
            return .rendered("\(indent)\(name) \(initializer)\(suffix)")
        }
    }

    private func render(step: CompiledAuthoredPlusCalStep, indent: String, fairnessExcluded: Bool = false) throws -> [Section] {
        let suffix = fairnessExcluded ? ":-" : ":"
        if let condition = step.loopCondition {
            let label = try formalRenderer.controlLocationFormalName(step.label)
            var lines: [Section] = [.rendered("\(indent)\(label)\(suffix) while (\(try expression(condition))) {")]
            lines += try render(statements: step.statements, indent: indent + "  ")
            lines.append(.rendered("\(indent)};"))
            return lines
        }
        let label = try formalRenderer.controlLocationFormalName(step.label)
        var lines: [Section] = [.rendered("\(indent)\(label)\(suffix)")]
        lines += try render(statements: step.statements, indent: indent + "  ")
        return lines
    }

    private func render(statements: [CompiledAuthoredPlusCalStatement], indent: String) throws -> [Section] {
        try statements.flatMap { statement in
            try render(statement: statement, indent: indent)
        }
    }

    private func render(statement: CompiledAuthoredPlusCalStatement, indent: String) throws -> [Section] {
        switch statement {
        case .when(let condition):
            let defined = try formalRenderer.evaluationDefined(condition)
            return (defined.map { [Section.rendered("\(indent)when \($0);")] } ?? [])
                + [.rendered("\(indent)when \(try expression(condition));")]
        case .assert(let condition): return [.rendered("\(indent)assert \(try expression(condition));")]
        case .set(let target, let value):
            return [.rendered("\(indent)\(try lvalue(target)) := \(try expression(value));")]
        case .parallel(let assignments):
            let rendered = try assignments.map { assignment in
                "\(try lvalue(assignment.target)) := \(try expression(assignment.value))"
            }.joined(separator: " || ")
            return [.rendered("\(indent)\(rendered);")]
        case .letBinding(let variable, let value, let body):
            let binder = try formalRenderer.binderName(variable)
            var lines: [Section] = []
            if let defined = try formalRenderer.evaluationDefined(value) {
                lines.append(.rendered("\(indent)when \(defined);"))
            }
            lines.append(.rendered("\(indent)with (\(binder) = \(try expression(value))) {"))
            lines += try render(statements: body, indent: indent + "  ")
            lines.append(.rendered("\(indent)};"))
            return lines
        case .with(let variable, let source, let body):
            let binder = try formalRenderer.binderName(variable)
            var lines: [Section] = [.rendered("\(indent)with (\(binder) \\in \(try expression(source))) {")]
            lines += try render(statements: body, indent: indent + "  ")
            lines.append(.rendered("\(indent)};"))
            return lines
        case .ifElse(let condition, let then, let otherwise):
            var lines: [Section] = [.rendered("\(indent)if (\(try expression(condition))) {")]
            lines += try render(statements: then, indent: indent + "  ")
            if otherwise.isEmpty {
                lines.append(.rendered("\(indent)};"))
            } else {
                lines.append(.rendered("\(indent)} else {"))
                lines += try render(statements: otherwise, indent: indent + "  ")
                lines.append(.rendered("\(indent)};"))
            }
            return lines
        case .either(let first, let second):
            var lines: [Section] = [.rendered("\(indent)either {")]
            lines += try render(statements: first, indent: indent + "  ")
            lines.append(.rendered("\(indent)} or {"))
            lines += try render(statements: second, indent: indent + "  ")
            lines.append(.rendered("\(indent)};"))
            return lines
        case .goto(let label):
            return [.rendered("\(indent)goto \(try formalRenderer.controlLocationFormalName(label));")]
        case .call(let target, let arguments):
            let name = try formalRenderer.procedureName(target)
            let values = try arguments.map(expression).joined(separator: ", ")
            return [.rendered("\(indent)call \(name)(\(values));")]
        case .return: return [.syntaxFragment(prefix: indent, node: Syntax(ReturnStmtSyntax()))]
        case .skip: return [.syntaxFragment(prefix: indent, node: Syntax(SkipStmtSyntax()))]
        }
    }

    private func lvalue(_ value: CompiledAuthoredPlusCalLValue) throws -> String {
        switch value {
        case .root(let variable):
            return try formalRenderer.variableName(variable)
        case .function(let base, let key), .element(let base, let key):
            return "\(try lvalue(base))[\(try expression(key))]"
        case .field(let base, let name): return "\(try lvalue(base)).\(name)"
        }
    }

    private func expression(_ value: CompiledExpression) throws -> String {
        try formalRenderer.state(value)
    }

    private func set(_ values: [CompiledValue]) throws -> String {
        let rendered = try values.map { try $0.rendered(using: formalRenderer.layout).description }
        return "{\(rendered.joined(separator: ", "))}"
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
