import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLAGateCore

/// Lowers the continuation of an authored process to the same labeled steps used by Algorithm.
/// Each await owns one existing label. Swift control between awaits selects the next label.
enum ProcessFlow {
    enum ResultKind: Equatable {
        case unit
        case boolean
        case value
        case optional
        case progressUnit
        case progressBoolean
        case progressValue

        var mayPend: Bool {
            switch self {
            case .progressUnit, .progressBoolean, .progressValue: true
            case .unit, .boolean, .value, .optional: false
            }
        }
    }

    struct Value {
        let expression: StateExpr
        let type: CompiledValueType
    }

    struct Continuations {
        let pending: [AlgorithmStatementModel]
        let completed: [AlgorithmStatementModel]
        let onTrue: [AlgorithmStatementModel]
        let onFalse: [AlgorithmStatementModel]
        let onNil: [AlgorithmStatementModel]?
    }

    struct Step {
        let label: AlgorithmLabelModel
        let parameterLabels: [String?]
        let parameterTypes: [CompiledValueType]
        let kind: ResultKind
        /// The step decoder establishes that this post-turn read supplies the completed result.
        let forwarded: Value?
        let lower: (FunctionCallExprSyntax, [StateExpr], Continuations) throws -> [AlgorithmStatementModel]
    }

    /// A procedure that a process or another procedure awaits. The call ends the step awaited just before it.
    struct Callee {
        /// The formal name the `call` statement uses.
        let name: String
        let parameterLabels: [String?]
        let parameterTypes: [CompiledValueType]
    }

    static func immediateBooleanResultSteps(in statements: CodeBlockItemListSyntax) -> Set<String> {
        guard let control = try? Control(statements) else { return [] }
        return Set(control.sites.compactMap { $0.immediate == nil ? nil : $0.invocation.name })
    }

    static func lower(
        _ statements: CodeBlockItemListSyntax,
        processParameter: String?,
        steps: [String: Step],
        procedures: [String: Callee] = [:],
        procedureParameters: [String: Value] = [:],
        returnsFromProcedure: Bool = false
    ) throws -> [AlgorithmStepModel] {
        let control = try Control(statements)
        if case .site(let index) = control.entry, procedures[control.sites[index].invocation.name] != nil {
            throw SourceParseDiagnostic(message: "Await a step before the first procedure call.", source: control.sites[index].invocation.call)
        }
        let exit: Endpoint = returnsFromProcedure ? .returning : .done
        var lowerer = Lowerer(steps: steps, processParameter: processParameter, procedures: procedures,
            procedureParameters: procedureParameters, exit: exit)
        let result = try lowerer.lower(control)
        guard !result.isEmpty else {
            throw SourceParseDiagnostic(message: "A @Process body needs an awaited step.", source: statements)
        }
        // A call returns to the step listed right after the step that makes it, or to the end after the last step.
        // So the step the source awaits after the call must come next in that list.
        for (index, step) in result.enumerated() {
            for target in calledProcedures(in: step.statements) {
                guard let call = lowerer.calls[target] else { continue }
                let resumes = switch call.then {
                case .step(let label): result.indices.contains(index + 1) && result[index + 1].label == label
                case .done: index + 1 == result.count
                case .returning, .call: false
                }
                guard resumes else {
                    throw SourceParseDiagnostic(message: "A procedure call must return to the next awaited step in source order.",
                        source: call.source)
                }
            }
        }
        return result
    }

    private static func calledProcedures(in statements: [AlgorithmStatementModel]) -> [String] {
        statements.flatMap { statement -> [String] in
            switch statement {
            case .call(let target, _): [target]
            case .letBinding(_, _, let body), .with(_, _, let body), .choose(_, _, let body): calledProcedures(in: body)
            case .ifElse(_, let yes, let no), .either(let yes, let no): calledProcedures(in: yes) + calledProcedures(in: no)
            default: []
            }
        }
    }

    private typealias Invocation = Gate.AwaitedCall

    private struct Site {
        let invocation: Invocation
        let kept: Gate.ProcessBinding?
        let exit: Gate.ProcessExit

        var immediate: (yes: Gate.ProcessNext, no: Gate.ProcessNext, absent: Gate.ProcessNext)? {
            guard let kept, case .decision(.test(let name, let yes, let no), let absent) = exit,
                  name.text == kept.name else { return nil }
            return (yes, no, absent)
        }
    }

    /// Calls in one physical frame, before the frame writer substitutes calls and returns.
    /// The gate has already linked branches, guards, breaks and back edges.
    private struct Control: Gate.ProcessControl {
        typealias Failure = SourceParseDiagnostic
        var loops: [Gate.ProcessNext?] = []
        var sites: [Site] = []
        var entry = Gate.ProcessNext.finished

        init(_ statements: CodeBlockItemListSyntax) throws {
            entry = try sequence(Array(statements), then: .finished, breakTo: nil)
        }

        /// A legacy result in an authored field is safe to read only when
        /// every path entering the consumer comes directly from its producer.
        var arrivals: [Int: Int] {
            var counts: [Int: Int] = [:]
            func follow(_ next: Gate.ProcessNext) {
                switch resolve(next) {
                case .site(let index): counts[index, default: 0] += 1
                case .test(_, let yes, let no): follow(yes); follow(no)
                default: break
                }
            }
            follow(entry)
            for site in sites {
                switch site.exit {
                case .plain(let next): follow(next)
                case .decision(let yes, let no): follow(yes); follow(no)
                }
            }
            return counts
        }

        func refuse(_ node: some SyntaxProtocol, _ message: String) -> SourceParseDiagnostic {
            .init(message: message, source: node)
        }

        func returnedPosition(_ returned: ReturnStmtSyntax) throws(SourceParseDiagnostic) -> Gate.ProcessNext {
            guard returned.expression == nil else { throw refuse(returned, "A procedure frame returns without a value.") }
            return .finished
        }

        func afterRange(_ index: Int) -> Gate.ProcessNext { .finished }

        func orderedLoop(_ loop: ForStmtSyntax, then next: Gate.ProcessNext) throws(SourceParseDiagnostic) -> Gate.ProcessNext {
            throw refuse(loop, "An ordered range needs a checked process with storage for its counter.")
        }

        mutating func awaitedPosition(_ value: ExprSyntax, kept: Gate.ProcessBinding?, exit: Gate.ProcessExit)
            throws(SourceParseDiagnostic) -> Gate.ProcessNext {
            guard let invocation = Invocation(value) else { throw refuse(value, "A process awaits a step or procedure.") }
            sites.append(Site(invocation: invocation, kept: kept, exit: exit))
            return .site(sites.count - 1)
        }
    }

    private enum Endpoint {
        case step(AlgorithmLabelModel)
        case done
        case returning
        /// A procedure call. The machine resumes at the step that follows the calling step.
        case call(target: String, arguments: [StateExpr])

        var statements: [AlgorithmStatementModel] {
            switch self {
            case .step(let label): [.goto(label)]
            case .done: [.stop]
            case .returning: [.return]
            case .call(let target, let arguments): [.call(target: target, arguments: arguments)]
            }
        }
    }

    /// A carrier may be read by the next turn. Keep expired names in the lexical scope
    /// so a later use cannot silently resolve to a model property with the same spelling.
    private struct Bindings {
        var values: [String: Value] = [:]
        var available: Set<String> = []
        var controlOnly: Set<String> = []

        mutating func receive(_ value: Value, as name: String) {
            controlOnly.remove(name)
            values[name] = value
            available.insert(name)
        }

        mutating func receiveControl(as name: String) {
            values.removeValue(forKey: name)
            available.remove(name)
            controlOnly.insert(name)
        }
    }

    private struct Lowerer {
        let steps: [String: Step]
        let processParameter: String?
        let procedures: [String: Callee]
        let procedureParameters: [String: Value]
        let exit: Endpoint
        private var usedLabels: Set<AlgorithmLabelModel> = []
        /// Where each awaited procedure, by formal name, returns to, and the call that awaits it.
        private(set) var calls: [String: (then: Endpoint, source: FunctionCallExprSyntax)] = [:]

        init(
            steps: [String: Step], processParameter: String?, procedures: [String: Callee], procedureParameters: [String: Value],
            exit: Endpoint
        ) {
            self.steps = steps
            self.processParameter = processParameter
            self.procedures = procedures
            self.procedureParameters = procedureParameters
            self.exit = exit
        }

        mutating func lower(_ control: Control) throws -> [AlgorithmStepModel] {
            var results: [(binding: Gate.ProcessBinding, value: Value?, consumer: Gate.ProcessNext)] = []
            var steps: [AlgorithmStepModel] = []
            let arrivals = control.arrivals
            let ordered = control.sites.indices.sorted {
                control.sites[$0].invocation.call.position < control.sites[$1].invocation.call.position
            }
            for index in ordered {
                let site = control.sites[index]
                let invocation = site.invocation
                if procedures[invocation.name] != nil { continue }
                let offset = invocation.call.positionAfterSkippingLeadingTrivia.utf8Offset
                var bindings = Bindings()
                for result in results where result.binding.visible.contains(offset) {
                    let name = result.binding.identifier.sourceIdentifierName
                    if let value = result.value {
                        bindings.receive(value, as: name)
                        if result.consumer != .site(index) || arrivals[index] != 1 { bindings.available.remove(name) }
                    } else {
                        bindings.receiveControl(as: name)
                    }
                }
                let step = try step(for: invocation)
                let paths: Continuations
                switch site.exit {
                case .plain(let next):
                    let end = try endpoint(next, in: control, at: invocation)
                    paths = continuations(for: step, completed: end, otherwise: end)
                    if let value = try resultBinding(site.kept?.identifier, of: invocation, step: step), let kept = site.kept {
                        results.append((kept, value.value, control.resolve(next)))
                    }
                case .decision(let yes, let no):
                    if let immediate = site.immediate, let kept = site.kept {
                        try checkShadow(kept.identifier)
                        guard step.kind == .optional, step.forwarded == nil else {
                            throw SourceParseDiagnostic(message: "Use a step returning `Bool?` for an immediate process result test.",
                                source: invocation.call)
                        }
                        let whenTrue = try endpoint(immediate.yes, in: control, at: invocation)
                        let whenFalse = try endpoint(immediate.no, in: control, at: invocation)
                        let onNil = try endpoint(immediate.absent, in: control, at: invocation)
                        paths = continuations(for: step, completed: whenTrue, otherwise: whenFalse, onNil: onNil)
                        results.append((kept, nil, .finished))
                    } else {
                        try checkCondition(step, invocation: invocation, binding: site.kept?.identifier)
                        let whenTrue = try endpoint(yes, in: control, at: invocation)
                        let whenFalse = try endpoint(no, in: control, at: invocation)
                        paths = continuations(for: step, completed: whenTrue, otherwise: whenFalse)
                        if let kept = site.kept {
                            let value = try forwardedValue(of: invocation, step: step, binding: kept.identifier)
                            results.append((kept, value, control.resolve(yes)))
                        }
                    }
                }
                steps.append(try lower(invocation, step: step, bindings: bindings, continuations: paths))
            }
            return steps
        }

        private mutating func endpoint(_ next: Gate.ProcessNext, in control: Control, at source: Invocation) throws -> Endpoint {
            switch control.resolve(next) {
            case .finished: return exit
            case .site(let index):
                let site = control.sites[index]
                let invocation = site.invocation
                guard let callee = procedures[invocation.name] else { return try .step(step(for: invocation).label) }
                guard case .plain(let after) = site.exit else {
                    throw SourceParseDiagnostic(message: "A procedure returns nothing. Await it on its own line.", source: invocation.call)
                }
                if case .site(let other) = control.resolve(after), procedures[control.sites[other].invocation.name] != nil {
                    throw SourceParseDiagnostic(message: "Await a step between two procedure calls.", source: invocation.call)
                }
                let then = try endpoint(after, in: control, at: invocation)
                return try call(invocation, binding: site.kept?.identifier, callee: callee, then: then)
            case .loop, .test, .advance, .enter:
                throw SourceParseDiagnostic(message: "This control path needs a checked process with saved values.", source: source.call)
            }
        }

        private mutating func call(_ invocation: Invocation, binding: TokenSyntax?, callee: Callee, then: Endpoint) throws -> Endpoint {
            guard binding == nil else {
                throw SourceParseDiagnostic(message: "A procedure returns nothing. Await it without `let`.", source: invocation.call)
            }
            switch then {
            case .call:
                throw SourceParseDiagnostic(message: "Await a step between two procedure calls.", source: invocation.call)
            case .returning:
                throw SourceParseDiagnostic(message: "Await a step after the last procedure call of a procedure.", source: invocation.call)
            case .step, .done:
                break
            }
            if let earlier = calls[callee.name], earlier.source.id != invocation.call.id {
                throw SourceParseDiagnostic(message: "Await each procedure at one place.", source: invocation.call)
            }
            let arguments = invocation.call.arguments
            guard arguments.map({ $0.label?.sourceIdentifierName }) == callee.parameterLabels,
                  arguments.count == callee.parameterTypes.count else {
                throw SourceParseDiagnostic(message: "Await '\(invocation.name)' with its declared argument labels.", source: invocation.call)
            }
            let values = try zip(arguments, callee.parameterTypes).map { argument, type in
                try procedureArgument(argument, type: type)
            }
            calls[callee.name] = (then, invocation.call)
            return .call(target: callee.name, arguments: values)
        }

        /// What a call passes: the process identifier, a parameter of the calling procedure, or a literal.
        /// The process function does not read the state, so these are all the values it has.
        private func procedureArgument(_ argument: LabeledExprSyntax, type: CompiledValueType) throws -> StateExpr {
            let expression = argument.expression
            if let name = ProcessFlow.referenceName(in: expression) {
                if name == processParameter { return .currentProcess }
                if let parameter = procedureParameters[name], parameter.type == type { return parameter.expression }
            } else if type == .int, let literal = expression.as(IntegerLiteralExprSyntax.self),
                      let value = Int(literal.literal.text.replacingOccurrences(of: "_", with: "")) {
                return .value(.int(value))
            } else if type == .bool, let literal = expression.as(BooleanLiteralExprSyntax.self) {
                return .value(.bool(literal.literal.tokenKind == .keyword(.true)))
            } else if type == .string, let literal = expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
                return .value(.string(literal))
            }
            throw SourceParseDiagnostic(message: "Pass the process identifier, a procedure parameter or a literal to a procedure.",
                source: argument)
        }

        private func step(for invocation: Invocation) throws -> Step {
            guard let step = steps[invocation.name] else {
                throw SourceParseDiagnostic(message: "'\(invocation.name)' does not name a process step.", source: invocation.call)
            }
            return step
        }

        private func checkCondition(_ step: Step, invocation: Invocation, binding: TokenSyntax?) throws {
            let allowed: [ResultKind] = binding == nil ? [.boolean, .progressBoolean] : [.optional]
            guard allowed.contains(step.kind) else {
                let expected = binding == nil ? "Bool or Progress<Bool>" : "an optional value"
                throw SourceParseDiagnostic(message: "This awaited condition must return \(expected).", source: invocation.call)
            }
        }

        private func resultBinding(_ binding: TokenSyntax?, of invocation: Invocation, step: Step)
            throws -> (name: String, value: Value)? {
            guard let binding else {
                guard step.kind == .unit || step.kind == .progressUnit else {
                    throw SourceParseDiagnostic(message: "Use the result of '\(invocation.name)' in a process condition or a `let`.",
                        source: invocation.call)
                }
                return nil
            }
            guard step.kind == .value || step.kind == .progressValue || step.kind == .boolean else {
                throw SourceParseDiagnostic(message: "Bind a value-returning step with `let` or unwrap an optional step with `while let`.",
                    source: binding)
            }
            return (binding.sourceIdentifierName, try forwardedValue(of: invocation, step: step, binding: binding))
        }

        private func checkShadow(_ binding: TokenSyntax) throws {
            guard binding.sourceIdentifierName != processParameter else {
                throw SourceParseDiagnostic(message: "A process result cannot shadow its process identifier.", source: binding)
            }
            guard procedureParameters[binding.sourceIdentifierName] == nil else {
                throw SourceParseDiagnostic(message: "A process result cannot shadow a procedure parameter.", source: binding)
            }
        }

        private func forwardedValue(of invocation: Invocation, step: Step, binding: TokenSyntax) throws -> Value {
            try checkShadow(binding)
            guard let value = step.forwarded else {
                throw SourceParseDiagnostic(message: "The result of '\(invocation.name)' needs a value available at the next process step.",
                    source: invocation.call)
            }
            return value
        }

        private func continuations(for step: Step, completed: Endpoint, otherwise: Endpoint, onNil: Endpoint? = nil) -> Continuations {
            Continuations(pending: [.goto(step.label)], completed: completed.statements,
                onTrue: completed.statements, onFalse: otherwise.statements, onNil: onNil?.statements)
        }

        private mutating func lower(
            _ invocation: Invocation,
            step: Step,
            bindings: Bindings,
            continuations: Continuations
        ) throws -> AlgorithmStepModel {
            guard usedLabels.insert(step.label).inserted else {
                throw SourceParseDiagnostic(message: "A process step label can be awaited at only one source site.", source: invocation.call)
            }
            if invocation.call.calledExpression.is(DeclReferenceExprSyntax.self),
               bindings.values[invocation.name] != nil || bindings.controlOnly.contains(invocation.name)
                || procedureParameters[invocation.name] != nil {
                throw SourceParseDiagnostic(message: "A bound process value cannot be awaited as a step.", source: invocation.call)
            }
            let arguments = invocation.call.arguments
            guard arguments.map({ $0.label?.sourceIdentifierName }) == step.parameterLabels,
                  arguments.count == step.parameterTypes.count else {
                throw SourceParseDiagnostic(message: "Await '\(invocation.name)' with its declared argument labels.", source: invocation.call)
            }
            if let processParameter {
                guard let first = arguments.first, ProcessFlow.referenceName(in: first.expression) == processParameter else {
                    throw SourceParseDiagnostic(message: "Pass the process identifier '\(processParameter)' as the first step argument.",
                        source: invocation.call)
                }
            }
            var usedResults: Set<String> = []
            let values = try zip(arguments, step.parameterTypes).enumerated().map { index, pair -> StateExpr in
                let (argument, type) = pair
                if index == 0, processParameter != nil { return .currentProcess }
                guard !Gate.AwaitedCalls(in: argument.expression).foundAwait else {
                    throw SourceParseDiagnostic(message: "Bind the awaited result before passing it to another step.", source: argument)
                }
                guard let name = ProcessFlow.referenceName(in: argument.expression) else {
                    throw SourceParseDiagnostic(message: "Pass an earlier awaited result to this step.", source: argument)
                }
                if bindings.controlOnly.contains(name) {
                    throw SourceParseDiagnostic(message: "Use the result '\(name)' only in its immediate process condition.", source: argument)
                }
                if let parameter = procedureParameters[name] {
                    guard parameter.type == type else {
                        throw SourceParseDiagnostic(message: "Match the declared procedure parameter type.", source: argument)
                    }
                    return parameter.expression
                }
                guard let value = bindings.values[name] else {
                    throw SourceParseDiagnostic(message: "Pass an earlier awaited result to this step.", source: argument)
                }
                guard bindings.available.contains(name) else {
                    throw SourceParseDiagnostic(message: "Pass the stored result '\(name)' to the next awaited step.", source: argument)
                }
                guard value.type == type else {
                    throw SourceParseDiagnostic(message: "The result '\(name)' has type \(value.type.swiftType). This step expects "
                        + "\(type.swiftType).", source: argument)
                }
                usedResults.insert(name)
                return value.expression
            }
            let statements = try step.lower(invocation.call, values, continuations)
            let carriers = Set(usedResults.compactMap { name in
                bindings.values[name].flatMap { ProcessResultStorage(expression: $0.expression)?.root }
            })
            if step.kind.mayPend, !carriers.isEmpty,
               let target = ProcessResultStorage.writes(in: statements).first(where: { carriers.contains($0.root) }) {
                throw SourceParseDiagnostic(message: "A step that consumes a stored process result cannot write '\(target.root)'. "
                    + "A pending turn must retain the result for its next attempt.", source: invocation.call)
            }
            return .init(label: step.label, statements: statements)
        }
    }

    private static func referenceName(in expression: ExprSyntax) -> String? {
        guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil else { return nil }
        return reference.baseName.sourceIdentifierName
    }
}
