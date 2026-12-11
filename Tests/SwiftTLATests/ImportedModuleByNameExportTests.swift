import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

private func call(_ name: String, _ arguments: [StateExpr]) -> StateExpr {
    .operatorApplication(.reference(name, arity: arguments.count), arguments.map { .value($0) })
}

/// The expected text in this suite is written by hand from the models declared here.
struct ImportedModuleByNameExportTests {
    private let value = Var<Int>("value", 3)

    private func export(_ spec: TLASpec) throws -> RenderedModule {
        try CompiledProgram(inputs: SourceTypeResolver().resolve(in: spec.compile())).renderModule()
    }

    private func arithmetic(_ name: String, kind: FormalModuleParameterKind = .constant) -> TLASpec {
        TLASpec(name) {
            Parameter("Base", kind: kind)
            DefineRecursive("AddBase", params: ["number"]) {
                StateExpr.variable("number") + StateExpr.variable("Base")
            }
        }
    }

    @Test("two instances of one module with different substitutions are written as INSTANCE lines")
    func writesInstancesWithSubstitutions() throws {
        let arithmetic = arithmetic("ParameterizedArithmetic")
        let value = value
        let module = try export(TLASpec("TwoInstances") {
            let math = Instance("Math", of: arithmetic, with: [ModuleArgument("Base", value: 2)])
            let other = Instance("Other", of: arithmetic, with: [ModuleArgument("Base", value: 5)])
            math
            other
            Variable(value, 3)
            Action("Stay") { value.stateExpr == 3 }
            Invariant("AddsBase") { math.call("AddBase", value.stateExpr) == 5 }
            Invariant("AddsOther") { other.call("AddBase", value.stateExpr) == 8 }
        })
        let source = module.renderedModuleSource
        #expect(source.contains("\nVARIABLES value\n\nMath == INSTANCE ParameterizedArithmetic WITH Base <- 2\n\n"
            + "Other == INSTANCE ParameterizedArithmetic WITH Base <- 5\n\n"))
        #expect(source.contains("\nAddsBase == (Math!AddBase(value) = 5)\n"))
        #expect(source.contains("\nAddsOther == (Other!AddBase(value) = 8)\n"))
        #expect(!source.contains("resolvedFunction"))
        #expect(!source.contains("RECURSIVE"))
        #expect(module.imports.map(\.name) == ["ParameterizedArithmetic"])
        #expect(module.imports.first?.tla.contains("\nCONSTANTS Base\n") == true)
        #expect(module.imports.first?.tla.contains("\nAddBase(number) == (number + Base)\n") == true)
    }

    @Test("an instance that substitutes a state variable is written as an INSTANCE line")
    func writesInstanceWithStateSubstitution() throws {
        let arithmetic = arithmetic("VariableArithmetic", kind: .variable)
        let value = value
        let module = try export(TLASpec("StateInstance") {
            let math = Instance("Math", of: arithmetic, with: [ModuleArgument("Base", value: value.stateExpr)])
            math
            Variable(value, 3)
            Action("Stay") { value.stateExpr == 3 }
            Invariant("AddsItsState") { math.call("AddBase", value.stateExpr) == 6 }
        })
        let source = module.renderedModuleSource
        #expect(source.contains("\nMath == INSTANCE VariableArithmetic WITH Base <- value\n"))
        #expect(source.contains("\nAddsItsState == (Math!AddBase(value) = 6)\n"))
        #expect(!source.contains("resolvedFunction"))
        #expect(module.imports.first?.tla.contains("\nVARIABLES Base\n") == true)
    }

    @Test("an operator of an extended module is called by its name")
    func callsExtendedOperatorByName() throws {
        let plain = TLASpec("PlainArithmetic") {
            DefineRecursive("Twice", params: ["number"]) { StateExpr.variable("number") * 2 }
        }
        let value = value
        let source = try export(TLASpec("Extended") {
            Import(plain)
            Variable(value, 3)
            Action("Stay") { value.stateExpr == 3 }
            Invariant("Doubles") { .equal(call("Twice", [value.stateExpr]), .int(6)) }
        }).renderedModuleSource
        #expect(source.contains("\nEXTENDS Integers, FiniteSets, Sequences, PlainArithmetic\n"))
        #expect(source.contains("\nDoubles == (Twice(value) = 6)\n"))
        #expect(!source.contains("resolvedFunction"))
    }

    @Test("an instance whose substitution calls a definition keeps the root's own definitions")
    func keepsCopyForSubstitutionWithCall() throws {
        let arithmetic = arithmetic("CalledArithmetic")
        let value = value
        let source = try export(TLASpec("CalledBase") {
            FormalDefinition("Two", parameters: [], body: StateExpr.int(2))
            let math = Instance("Math", of: arithmetic, with: [ModuleArgument("Base", value: call("Two", []))])
            math
            Variable(value, 3)
            Action("Stay") { value.stateExpr == 3 }
            Invariant("AddsBase") { math.call("AddBase", value.stateExpr) == 5 }
        }).renderedModuleSource
        #expect(!source.contains("INSTANCE"))
        #expect(!source.contains("Math!"))
        // The copy takes the operator's name with a suffix: an imported module declares the bare name.
        #expect(source.contains("\nAddBase_1(number) == (number + Two)\n"))
        #expect(source.contains("\nAddsBase == (AddBase_1(value) = 5)\n"))
    }

    @Test("an operator of a module with a CommunityModules name keeps the root's own definition")
    func keepsCopyForCommunityModuleName() throws {
        let functions = TLASpec("Functions") {
            DefineRecursive("Twice", params: ["number"]) { StateExpr.variable("number") * 2 }
        }
        let value = value
        let source = try export(TLASpec("Community") {
            Import(functions)
            Variable(value, 3)
            Action("Stay") { value.stateExpr == 3 }
            Invariant("Doubles") { .equal(call("Twice", [value.stateExpr]), .int(6)) }
        }).renderedModuleSource
        #expect(source.contains("\nTwice_1(number) == (number * 2)\n"))
        #expect(source.contains("\nDoubles == (Twice_1(value) = 6)\n"))
    }
}
