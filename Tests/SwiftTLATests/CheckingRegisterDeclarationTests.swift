import SwiftTLACompilerSupport
import Testing
import SwiftParser
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct CheckingRegisterDeclarationTests {
    @Test("Effectful action identity preserves whether a write runs once or for each branch")
    func preservesEffectEvaluationIdentity() {
        let register = CheckingRegisterReference(name: "visits")
        let write = ActionExpr.guard_(.setCheckingRegister(register,
            .add(.checkingRegister(register), .value(.int(1)))))
        let first = ActionExpr.guard_(.value(.bool(true)))
        let second = ActionExpr.guard_(.value(.bool(false)))
        let shared = ActionExpr.and(write, .or(first, second))
        let repeated = ActionExpr.or(.and(write, first), .and(write, second))
        #expect(alphaKey(shared, bindingNames: [], preservingEvaluation: true)
            != alphaKey(repeated, bindingNames: [], preservingEvaluation: true))
    }

    @Test("Register declarations retain typed identities and symbolic initializers")
    func retainsDeclarations() throws {
        let spec = try checkingRegisterDeclarationSpec()
        #expect(spec.checkingRegisters.map { $0.reference.name } == ["firstFreeze", "found"])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        let freeze = try #require(program.layout.checkingRegisters.first)
        let parameter = try #require(program.layout.parameters.first)
        #expect(freeze.reference == spec.checkingRegisters[0].reference)
        #expect(freeze.reference.sourceSpan.location != .unavailable)
        #expect(program.checkingRegisterTypes[freeze.id] == .int)
        #expect(program.behavior.checkingRegisterInitializations[freeze.id]?.operation == .boundValue(parameter.binder))
        #expect(program.layout.variables.map { $0.declaration.name } == ["value"])
        let module = try program.renderModule().renderedModuleSource
        #expect(module.contains("TLC"))
        #expect(module.contains("ASSUME TLCSet(0, \(program.binderNames[parameter.binder]!))"))
        #expect(module.contains("ASSUME TLCSet(1, FALSE)"))
    }

    @Test("Native generation emits typed register storage and configuration-based initialization")
    func emitsTypedStorage() throws {
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: checkingRegisterDeclarationSpec().compile()))
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "InitializedCheckingRegisters")))
        let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        #expect(generated.contains("public var firstFreeze: \(nativeIntType)"))
        #expect(generated.contains("public var found: \(nativeBoolType)"))
        #expect(generated.contains("firstFreeze: configuration.`initialFreeze`"))
        #expect(generated.contains("found: false"))
        #expect(!Parser.parse(source: "struct InitializedCheckingRegisters {\n\(generated)\n}").hasError)
    }

    @Test("A typed register registers its own reference and initial value")
    func declaresTypedHandles() throws {
        let scope = SpecificationScope()
        let register = scope.checkingRegister(as: Int.self, initial: 999, _name: "freeze")
        let declaration = try #require(scope.checkingRegisters.first)
        #expect(scope.checkingRegisters.count == 1)
        #expect(declaration.reference == register.reference)
        #expect(declaration.initial == .value(.int(999)))
    }

    @Test("Register initializer types are checked before native generation")
    func rejectsWrongType() throws {
        var spec = TLASpec("WrongRegisterType") {}
        spec.checkingRegisters = [.init(reference: .init(name: "freeze"), swiftType: "Int", initial: .value(.bool(false)))]
        #expect(throws: CompilationDiagnostic.self) {
            try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        }
    }

    @Test("Run initialization cannot depend on a model state")
    func rejectsStateDependentInitialization() throws {
        var spec = TLASpec(name: "MutableRegisterInitial", variables: [.init(name: "value", initial: .int(0))],
            actions: [], invariants: [])
        spec.checkingRegisters = [.init(reference: .init(name: "freeze"), swiftType: "Int", initial: .variable("value"))]
        #expect(throws: CompilationDiagnostic.self) {
            try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        }
    }

    @Test("Distinct models own distinct register identities even when names match")
    func ownsIdentity() {
        #expect(CheckingRegisterReference(name: "freeze") != CheckingRegisterReference(name: "freeze"))
    }
}
