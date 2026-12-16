extension AtomicStep {
    package func requireIndependentStep() throws {
        var pending = model.statements
        while let statement = pending.popLast() {
            switch statement {
            case .goto, .call, .return, .stop:
                throw CompilationDiagnostic(code: .invalidAlgorithm, stage: .validation,
                    path: "steps.\(model.label.name)",
                    expected: "an atomic step without algorithm control transfers",
                    actual: "Goto, Call, Return, and Stop require an enclosing Algorithm",
                    nextSafeAction: "Use guards for independent steps or move the step into Algorithm.")
            case .letBinding(_, _, let body), .with(_, _, let body), .choose(_, _, let body):
                pending += body
            case .ifElse(_, let first, let second), .either(let first, let second):
                pending += first + second
            case .rejected(.plusCalMacroControlTransfer):
                // The macro's Goto, Call, Return or Stop needs an algorithm, and an algorithm rejects it too.
                throw CompilationDiagnostic(code: .invalidAlgorithm, stage: .validation,
                    path: "steps.\(model.label.name)",
                    expected: "an atomic step without algorithm control transfers",
                    actual: "a macro that contains Goto, Call, Return or Stop",
                    nextSafeAction: "Move the control transfer out of the macro.")
            case .set, .parallel, .when, .assert, .skip, .rejected:
                break
            }
        }
    }
}

package enum AlgorithmDiagnosticCode: String, Sendable, Hashable {
    case reservedName
    case invalidName
    case emptyDomain
    case duplicateDomainMember
    case invalidFixedProcessID
    case duplicateLabel
    case duplicateFairnessExemption
    case invalidFairnessExemption
    case invalidTarget
    case invalidAtomicControlFlow
    case missingStop
    case invalidAlgorithmComponent
    case invalidSequentialFairness
    case duplicateProcedure
    case duplicateProcedureVariable
    case invalidProcedureTarget
    case invalidProcedureArity
    case invalidProcedureReturn
    case invalidProcedureControlFlow
    case statementMacroArgumentCount
    case statementMacroAssignmentTarget
    /// PlusCal manual 3.7: a label must come between two assignments to one variable on a control path.
    case plusCalRepeatedAssignment
    /// PlusCal manual 3.7: a statement after an `if` or `either` that contains a goto, call or return must be labeled.
    case plusCalStatementAfterTransfer
    /// PlusCal manual 3.5: a macro body contains no while, call, return or goto statement.
    case plusCalMacroControlTransfer
    /// PlusCal manual 3.4: a procedure's local variable is initialized only with `=`.
    case plusCalProcedureLocalChoice

    package var nextSafeAction: String {
        switch self {
        case .plusCalRepeatedAssignment:
            "Compute the new value and assign it once to keep the update atomic. Use separate steps only if other actions may interleave."
        case .plusCalStatementAfterTransfer:
            "Move the statement after the control transfer to a separate labeled step."
        case .plusCalMacroControlTransfer:
            "Move the control transfer out of the macro into the Do step that calls it."
        case .plusCalProcedureLocalChoice:
            "Initialize the local with one value, and choose among values with With in the procedure's first step."
        default:
            "Correct the Algorithm declaration at the reported path."
        }
    }

    /// The PlusCal rule that a code names, quoted for the diagnostic.
    package var plusCalRule: String? {
        switch self {
        case .plusCalRepeatedAssignment:
            "PlusCal rule (manual 3.7): on any control path, a label must come between two assignments to one variable"
        case .plusCalStatementAfterTransfer:
            "PlusCal rule (manual 3.7): a statement that follows an if or either containing a goto, call or return must be labeled"
        case .plusCalMacroControlTransfer:
            "PlusCal rule (manual 3.5): a macro body may contain no while, call, return or goto statement"
        case .plusCalProcedureLocalChoice:
            "PlusCal rule (manual 3.4): a procedure's local variables are initialized only in the form variable = expression"
        default: nil
        }
    }
}

package enum AlgorithmDiagnosticAnchor: Sendable, Hashable {
    case algorithm
    case process(Int)
    case step(process: Int, label: String)
}

package struct AlgorithmDiagnostic: Sendable, Hashable, CustomStringConvertible {
    package let code: AlgorithmDiagnosticCode
    package let anchor: AlgorithmDiagnosticAnchor

    package init(_ code: AlgorithmDiagnosticCode, at anchor: AlgorithmDiagnosticAnchor) {
        self.code = code
        self.anchor = anchor
    }

    package var description: String {
        "\(code.rawValue) at \(anchor)"
    }

    package func compilationDiagnostic(algorithmName: String) -> CompilationDiagnostic {
        CompilationDiagnostic(
            code: .invalidAlgorithm,
            stage: .validation,
            path: "algorithms[\(algorithmName)]" + anchor.pathSuffix,
            expected: code.plusCalRule ?? "a valid authored Algorithm declaration",
            actual: code.rawValue,
            nextSafeAction: code.nextSafeAction
        )
    }
}

private extension AlgorithmDiagnosticAnchor {
    var pathSuffix: String {
        switch self {
        case .algorithm:
            ""
        case .process(let index):
            ".processes[\(index)]"
        case .step(let process, let label):
            ".processes[\(process)].steps[\(label)]"
        }
    }
}

package enum AlgorithmPlacementValidator {
    package static func validate(_ model: AlgorithmModel) throws {
        for (index, component) in model.components.enumerated() {
            try validate(component, path: ["algorithm", "components[\(index)]"])
        }
    }

    private static func validate(
        _ component: AlgorithmComponentModel,
        path: [String]
    ) throws {
        switch component {
        case .invalidPlacement(let component):
            throw diagnostic(for: component, path: path)
        case .process(let process):
            for (index, component) in process.components.enumerated() {
                try validate(component, path: path + ["components[\(index)]"])
            }
        case .procedure(let procedure):
            for (index, component) in procedure.components.enumerated() {
                try validate(component, path: path + ["procedure", "components[\(index)]"])
            }
        case .shared, .invariant, .reachable, .temporal, .formalOperator,
             .stateConstraint, .actionConstraint, .local, .step:
            return
        }
    }

    private static func diagnostic(
        for component: InvalidAlgorithmComponent,
        path: [String]
    ) -> CompilationDiagnostic {
        switch component {
        case .genericFairness:
            .init(
                code: .invalidAlgorithmFairnessPlacement,
                stage: .validation,
                path: path.joined(separator: "."),
                expected: component.expectedPlacement,
                actual: component.actualPlacement,
                nextSafeAction: component.nextSafeAction
            )
        case .assumption:
            .init(
                code: .invalidAlgorithmAssumptionPlacement,
                stage: .validation,
                path: path.joined(separator: "."),
                expected: component.expectedPlacement,
                actual: component.actualPlacement,
                nextSafeAction: component.nextSafeAction
            )
        case .parameterizedStep, .nestedCheckSelection:
            .init(
                code: .invalidAlgorithm,
                stage: .validation,
                path: path.joined(separator: "."),
                expected: component.expectedPlacement,
                actual: component.actualPlacement,
                nextSafeAction: component.nextSafeAction
            )
        }
    }
}
