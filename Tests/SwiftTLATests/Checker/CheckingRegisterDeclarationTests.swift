import CompilerFixtures
import SwiftTLACompilerSupport
import Testing
import SwiftParser
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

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

    @Test("Register initializer types are checked before native generation")
    func rejectsWrongType() throws {
        var spec = TLASpec(name: "WrongRegisterType", variables: [], actions: [], invariants: [])
        spec.checkingRegisters = [.init(reference: .init(name: "freeze"), swiftType: "Int", initial: .value(.bool(false)))]
        #expect(throws: CompilationDiagnostic.self) {
            try IRProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        }
    }

    @Test("Run initialization cannot depend on a model state")
    func rejectsStateDependentInitialization() throws {
        var spec = TLASpec(name: "MutableRegisterInitial", variables: [.init(name: "value", initial: .int(0))],
            actions: [], invariants: [])
        spec.checkingRegisters = [.init(reference: .init(name: "freeze"), swiftType: "Int", initial: .variable("value"))]
        #expect(throws: CompilationDiagnostic.self) {
            try IRProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
        }
    }

    @Test("Distinct models own distinct register identities even when names match")
    func ownsIdentity() {
        #expect(CheckingRegisterReference(name: "freeze") != CheckingRegisterReference(name: "freeze"))
    }
}
