@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct LexicalScopeBoundaryTests {
    @Test("Lowering reports a name that only a sibling operand declares as out of scope")
    func siblingNameIsOutOfScope() throws {
        let one = StateExpr.equal(.variable("local"), .int(1))
        func model(second: StateExpr) -> TLASpec {
            TLASpec(name: "SiblingName", variables: [.init(name: "count", initial: .int(0))], actions: [],
                invariants: [.init(name: "Local", body: .and(.letValue("local", .int(1), one), second))])
        }
        _ = try Pipeline.lower(model(second: .letValue("local", .int(1), one)))
        do {
            _ = try Pipeline.lower(model(second: one))
            Issue.record("The second operand resolved the first operand's declaration")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .outOfScopeReference)
            #expect(diagnostic.stage == .binding)
            #expect(diagnostic.actual == "unresolved name 'local'")
        }
    }

    @Test("Type checking rejects an alternative that reads the other alternative's binder")
    func checksAlternativeScope() throws {
        let lowered = try Pipeline.lower(alternativeReads)
        let (original, foreign) = try siblingScopeRead(in: lowered.semantics.behavior)
        _ = try checkedProgram(lowered)
        do {
            _ = try checkedProgram(replacing(original, with: foreign, in: lowered))
            Issue.record("The second alternative read a binder declared only in the first one")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.contains("actions.pick"))
            #expect(diagnostic.actual == "no declaration for the binder in this scope")
        }
    }

    @Test("A checked alternative that reads the other alternative's binder cannot become a program")
    func specializesAlternativeScope() throws {
        let inputs = try SourceTypeResolver().resolve(in: Pipeline.lower(alternativeReads))
        var checker = try TypeChecker(inputs: inputs)
        let checked = try checker.checkProgram()
        let (original, foreign) = try siblingScopeRead(in: checked.behavior)
        _ = try IRProgram(sealing: specialize(checked, inputs: inputs))
        let redirected = CheckedIR(behavior: checked.behavior.replacing(original, with: foreign),
            formalModuleReplacements: checked.formalModuleReplacements, authoredAlgorithm: checked.authoredAlgorithm,
            refinements: checked.refinements, generatedRefinements: checked.generatedRefinements,
            variableTypes: checked.variableTypes, bindingTypes: checked.bindingTypes)
        #expect(throws: CompilationDiagnostic.self) {
            _ = try IRProgram(sealing: specialize(redirected, inputs: inputs))
        }
    }

    @Test("Sealing rejects an alternative that reads the other alternative's binder")
    func sealsAlternativeScope() throws {
        var storage = try specialized(alternativeReads)
        _ = try IRProgram(sealing: storage)
        let (original, foreign) = try siblingScopeRead(in: storage.behavior)
        storage.behavior = storage.behavior.replacing(original, with: foreign)
        let redirected = storage
        #expect(throws: CompilationDiagnostic.self) { _ = try IRProgram(sealing: redirected) }
    }

    @Test("Sealing rejects an operand that reads its sibling operand's binder")
    func sealsOperandScope() throws {
        func local(_ name: String) -> StateExpr {
            .letValue(name, .int(1), .equal(.variable(name), .int(1)))
        }
        var storage = try specialized(TLASpec(name: "SiblingOperand", variables: [.init(name: "count", initial: .int(0))],
            actions: [], invariants: [.init(name: "Local", body: .and(local("first"), local("second")))]))
        _ = try IRProgram(sealing: storage)
        let root = try #require(storage.behavior.invariants.first?.predicate.expression)
        guard root.children.count == 2, case .letValue(let first, _) = root.children[0].operation,
              case .letValue(let second, _) = root.children[1].operation, first != second else {
            Issue.record("Expected two sibling operands with their own binders")
            return
        }
        storage.behavior = storage.behavior.replacing(root, with: reading(first, insteadOf: second, in: root))
        let redirected = storage
        #expect(throws: CompilationDiagnostic.self) { _ = try IRProgram(sealing: redirected) }
    }

    private func reading(_ foreign: BinderID, insteadOf own: BinderID, in expression: IRExpr) -> IRExpr {
        .init(operation: expression.operation == .boundValue(own) ? .boundValue(foreign) : expression.operation,
            resultType: expression.resultType, children: expression.children.map { reading(foreign, insteadOf: own, in: $0) })
    }

    private func replacing(_ original: IRExpr, with foreign: IRExpr, in lowered: LoweredModule) -> LoweredModule {
        var semantics = lowered.semantics
        semantics.behavior = semantics.behavior.replacing(original, with: foreign)
        let module = lowered.module
        let redirected = CompiledModule(metadata: module.metadata, layout: module.layout, bindings: module.bindings,
            semantics: semantics, refinements: module.refinements, generatedRefinements: module.generatedRefinements,
            authoredAlgorithm: module.authoredAlgorithm, requiredStandardModules: module.requiredStandardModules,
            definitionsBeforeInstances: module.definitionsBeforeInstances,
            definitionsAfterInstances: module.definitionsAfterInstances, foldedInitializations: module.foldedInitializations)
        return .init(description: lowered.description, module: redirected, imports: lowered.imports,
            provenance: lowered.provenance)
    }

    private func checkedProgram(_ lowered: LoweredModule) throws -> CheckedIR {
        var checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: lowered))
        return try checker.checkProgram()
    }

    private func specialized(_ model: TLASpec) throws -> IRProgram.Storage {
        let inputs = try SourceTypeResolver().resolve(in: Pipeline.lower(model))
        var checker = try TypeChecker(inputs: inputs)
        return try specialize(checker.checkProgram(), inputs: inputs)
    }
}
