import SwiftTLAExport
import SwiftTLACompilerSupport
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct RefinementExportTests {
    @Test("imported concrete constants and model values receive explicit substitutions", arguments: [
        ("ConcreteConstants", "v_1", "Limit"), ("v_1", "v_1_1", "Limit"),
        ("ConcreteConstants", "v_1", "WF_Limit"), ("ConcreteConstants", "v_1", "SF_Limit"),
        ("ConcreteConstants", "v_1", "TRUE"), ("ConcreteConstants", "v_1", "Len")
    ])
    func bindsImportedConstants(rootName: String, expectedImport: String, constantName: String) throws {
        enum Step: String, CaseIterable { case stay }
        let marker = constantName == "WF_Limit" ? "_WF_Limit" : "Token"
        let value = Var<Int>("value")
        let abstract = TLASpec("AbstractConstants") {
            Import(TLASpec("_1") {})
            Constant(constantName, -2)
            Constant("Marker", TLAValue.constant(marker))
            Variable(value, 0)
            Action("stay") { value.stays }
        }
        let target = """
        @TLAName("\(expectedImport)") @TLAModel struct Support {
            private(set) var value = 0
            @Action mutating func stay() {}
        }
        @TLAModel struct AbstractConstants {
            enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
                case \(marker)
                static let finiteValues = allCases
                var tlaValue: TLAValue { .constant(rawValue) }
                init?(formalValue: TLAValue) {
                    guard case .constant(let name) = formalValue else { return nil }
                    self.init(rawValue: name)
                }
            }
            let \(constantName): Int
            let Marker: Member
            private(set) var value = 0
            @Action mutating func stay() {}
            @Refinement var dependency: Support { Support(value: value) }
        }
        """
        let direct = try checkedModel(source: target, declaration: "AbstractConstants",
            values: [constantName: "-2", "Marker": ".\(marker)"]).exported()
        #expect(abstract.constants.first?.name == constantName)
        let definition = try #require(direct.tla.split(separator: "\n").first { $0.hasSuffix(" == -2") })
        let limitDefinition = definition.prefix { !$0.isWhitespace }
        let limitBinding = try #require(direct.configuration.split(separator: "\n").first {
            $0.hasPrefix("CONSTANT ") && $0.hasSuffix(" <- \(limitDefinition)")
        })
        let limitName = String(limitBinding.dropFirst("CONSTANT ".count).prefix { !$0.isWhitespace })
        #expect(constantName == "Limit" ? limitName == constantName : limitName != constantName)
        #expect(!limitName.hasPrefix("WF_") && !limitName.hasPrefix("SF_"))
        #expect(!["TRUE", "Len"].contains(limitName))
        #expect(direct.tla.contains("\(limitDefinition) == -2\n"))
        #expect(!direct.configuration.contains("CONSTANT \(limitName) ="))
        let instance = Instance("Abstract", of: abstract)
        let source = TLASpec(rootName) {
            if constantName == "WF_Limit" { Constant(constantName, 3) }
            Algorithm("Loop") {
                While(Step.stay, true) { Assign(value, to: value) }
            }.withFormalDeclarations([Variable(value, 0)])
            instance
            RefinementDecl(name: "Refines", instance: instance.reference, operator: .spec, mappings: [.init(value, from: value)])
        }
        let compilation = try source.compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let importedNames = try #require(program.refinements.first).abstract.moduleImports.names(
            for: ["_1"], rootName: "AbstractConstants", namespace: true, configured: false, reserving: [rootName])
        #expect(importedNames["_1"] == expectedImport)
        let collision = constantName == "WF_Limit"
        let turn = try checkedBundle(target + """

        @TLAModel struct \(rootName) {
            \(collision ? "@In([3]) let WF_Limit: Int" : "")
            private(set) var value = 0
            @Action mutating func stay() {}
            @Refinement var Refines: AbstractConstants { AbstractConstants(\(constantName): -2, Marker: .\(marker), value: value) }
        }
        """, program, values: collision ? [constantName: "3"] : [:])
        let bundle = turn.bundle
        let cfgLines = bundle.cfg.split(separator: "\n").map(String.init)
        // The module identifier can move aside. The formal value in the configuration must not.
        let token = collision ? marker + "_" : marker
        if collision {
            #expect(source.constants == [ConstantDecl(constantName, .int(3))])
            #expect(cfgLines.contains("CONSTANT \(limitName) = 3"))
            #expect(bundle.tla.contains("ASSUME \(limitName) \\in {3}\n"))
            #expect(token != limitName)
        }
        #expect(bundle.imports.contains { $0.name == expectedImport })
        let imported = try #require(bundle.imports.first { $0.name == "AbstractConstants" })
        #expect(imported.tla.contains("dependency_target == INSTANCE \(expectedImport) WITH value <- value\n"))
        #expect(bundle.tla.contains("\nCONSTANT \(token)\n"))
        #expect(bundle.tla.contains("Refines_target == INSTANCE AbstractConstants WITH \(limitName) <- -2, "
            + "Marker <- \(token), value <- value, \(token) <- \(token)\n"))
        #expect(cfgLines.contains("CONSTANT \(token) = \(marker)"))
        #expect(imported.tla.contains("\nCONSTANTS \(limitName), Marker\n"))
        #expect(imported.tla.contains("\nCONSTANT \(token)\n"))
    }

    @Test("specialization substitutes parameters through nested refinement mappings")
    func specializesNestedMappings() throws {
        let value = Var<Int>("value")
        let limit = Var<Int>("Limit")
        let leaf = TLASpec("Leaf") {
            FormalModuleParameter("Limit")
            Variable(value, limit)
            Action("stay") { value.stays }
        }
        let inner = Instance("Inner", of: leaf)
        let middle = TLASpec("Middle") {
            FormalModuleParameter("Limit")
            Variable(value, limit)
            Action("stay") { value.stays }
            inner
            RefinementDecl(name: "InnerClaim", instance: inner.reference, operator: .spec,
                mappings: [.init(value, from: value), .init(FormalModuleParameter("Limit"), from: limit)])
        }
        let outer = Instance("Outer", of: middle)
        let root = TLASpec("Root") {
            Variable(value, 3)
            Action("stay") { value.stays }
            outer
            RefinementDecl(name: "OuterClaim", instance: outer.reference, operator: .spec,
                mappings: [.init(value, from: value), .init(FormalModuleParameter("Limit"), from: 3)])
        }
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: root.compile()))
        let turn = try checkedBundle("""
        @TLAModel struct Leaf {
            let Limit: Int
            private(set) var value: Int
            init(Limit: Int) { self.Limit = Limit; value = Limit }
            @Action mutating func stay() {}
        }
        @TLAModel struct Middle {
            let Limit: Int
            private(set) var value: Int
            init(Limit: Int) { self.Limit = Limit; value = Limit }
            @Action mutating func stay() {}
            @Refinement var InnerClaim: Leaf { Leaf(Limit: Limit, value: value) }
        }
        @TLAModel struct Root {
            private(set) var value = 3
            @Action mutating func stay() {}
            @Refinement var OuterClaim: Middle { Middle(Limit: 3, value: value) }
        }
        """, program)
        let bundle = turn.bundle
        #expect(bundle.imports.map(\.name) == ["Leaf", "Middle"])
        #expect(bundle.tla.contains("OuterClaim_target == INSTANCE Middle WITH Limit <- 3, value <- value\n"))
        let middleSource = try #require(bundle.imports.first { $0.name == "Middle" })
        #expect(middleSource.tla.contains("InnerClaim_target == INSTANCE Leaf WITH Limit <- Limit, value <- value\n"))
        for imported in bundle.imports {
            #expect(imported.tla.contains("\nCONSTANT Limit\n"))
            #expect(imported.tla.contains("\nInit == value = Limit\n"))
        }
    }

    @Test("typed export preserves distinct instances of one abstract module")
    func exportsDistinctInstances() throws {
        let value = Var<Int>("value")
        let abstract = TLASpec("AbstractTarget") {
            Variable(value, 0)
            Action("stay") { value.stays }
        }
        let first = Instance("First", of: abstract)
        let second = Instance("Second", of: abstract)
        let count = Var<Int>("count")
        let source = TLASpec("ConcreteTargets") {
            Variable(count, 0)
            Action("stay") { count.stays }
            first
            second
            RefinementDecl(name: "SecondClaim", instance: second.reference, operator: .spec, mappings: [.init(value, from: count + 1)])
            RefinementDecl(name: "FirstClaim", instance: first.reference, operator: .spec, mappings: [.init(value, from: count)])
        }
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: source.compile()))
        // The machine of the authored struct: `count` is its stored state, `stay` its @Action method.
        var surface = GeneratedSurface(typeName: "ConcreteTargets")
        surface.authoredStruct = GeneratedSurface.AuthoredStruct(actions: ["stay": .init(labels: [])])
        let swiftMembers = try SwiftBackend.members(for: MacroCompilation(program: program, surface: surface))
        let turn = try checkedBundle("""
        @TLAModel struct AbstractTarget {
            private(set) var value = 0
            @Action mutating func stay() {}
        }
        @TLAModel struct ConcreteTargets {
            private(set) var count = 0
            @Action mutating func stay() {}
            @Refinement var SecondClaim: AbstractTarget { AbstractTarget(value: count + 1) }
            @Refinement var FirstClaim: AbstractTarget { AbstractTarget(value: count) }
        }
        """, program)
        let bundle = turn.bundle
        #expect(turn.exported.configuration.contains("PROPERTY SecondClaim\nPROPERTY FirstClaim\n"))
        #expect(bundle.imports.map(\.name) == ["AbstractTarget"])
        #expect(bundle.tla.contains("SecondClaim_target == INSTANCE AbstractTarget WITH value <- count + 1\n"))
        #expect(bundle.tla.contains("FirstClaim_target == INSTANCE AbstractTarget WITH value <- count\n"))
        #expect(bundle.tla.contains("SecondClaim == SecondClaim_target!Spec\n"))
        #expect(bundle.tla.contains("FirstClaim == FirstClaim_target!Spec\n"))
        if case .compiled(_, let owners, _) = bundle.provenance {
            #expect(owners.dropFirst().map(\.structuralPath) == [["FirstClaim_target"], ["SecondClaim_target"]])
        }
        let native = swiftMembers.map(\.description).joined(separator: "\n")
        #expect(!native.contains("_generatedImports:"))
        #expect(!native.contains(".compile("))
    }

    @Test("nested refinement exports retain the complete typed dependency closure")
    func exportsNestedInstances() throws {
        let value = Var<Int>("value")
        let leaf = TLASpec("Leaf") {
            Variable(value, 0)
            Action("stay") { value.stays }
        }
        let leafInstance = Instance("Inner", of: leaf)
        let middle = TLASpec("Middle") {
            Variable(value, 0)
            Action("stay") { value.stays }
            leafInstance
            RefinementDecl(name: "InnerClaim", instance: leafInstance.reference, operator: .spec, mappings: [.init(value, from: value)])
        }
        let middleInstance = Instance("Outer", of: middle)
        let root = TLASpec("Root") {
            Variable(value, 0)
            Action("stay") { value.stays }
            middleInstance
            RefinementDecl(name: "OuterClaim", instance: middleInstance.reference, operator: .spec, mappings: [.init(value, from: value)])
        }
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: root.compile()))
        let turn = try checkedBundle("""
        @TLAModel struct Leaf {
            private(set) var value = 0
            @Action mutating func stay() {}
        }
        @TLAModel struct Middle {
            private(set) var value = 0
            @Action mutating func stay() {}
            @Refinement var InnerClaim: Leaf { Leaf(value: value) }
        }
        @TLAModel struct Root {
            private(set) var value = 0
            @Action mutating func stay() {}
            @Refinement var OuterClaim: Middle { Middle(value: value) }
        }
        """, program)
        #expect(turn.bundle.imports.map(\.name) == ["Leaf", "Middle"])
        if case .compiled(_, let ownership, let edges) = turn.bundle.provenance {
            #expect(ownership.dropFirst().map(\.structuralPath) == [["OuterClaim_target"], ["OuterClaim_target", "InnerClaim_target"]])
            #expect(edges.map(\.importingModule) == ["Root", "Middle"])
        }
    }

    @Test("refinement substitutions follow the concrete actions used for enabledness")
    func ordersEnablednessDependencies() throws {
        let available = Var<Bool>("available")
        let abstract = TLASpec("Availability") {
            Variable(available, true)
            Action("stay") { available.stays }
        }
        let count = Var<Int>("count")
        let action = Action("advance") { count.becomes(count + 1).when(count < 2) }
        let instance = Instance("Availability", of: abstract)
        let source = TLASpec("EnabledMapping") {
            Variable(count, 0)
            action
            instance
            RefinementDecl(name: "Refines", instance: instance.reference, operator: .spec, mappings: [.init(available, from: StateExpr.enabled(action))])
        }
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: source.compile()))
        let turn = try checkedBundle("""
        @TLAModel struct Availability {
            private(set) var available = true
            @Action mutating func stay() {}
        }
        @TLAModel struct EnabledMapping {
            private(set) var count = 0
            @Action mutating func advance() { #when(count < 2); count += 1 }
            @Refinement var Refines: Availability { Availability(available: isEnabled(.action(.advance))) }
        }
        """, program)
        let actionPosition = try #require(turn.bundle.tla.range(of: "\nadvance =="))
        let instancePosition = try #require(turn.bundle.tla.range(of: "Refines_target == INSTANCE Availability WITH available <- ENABLED advance\n"))
        #expect(actionPosition.lowerBound < instancePosition.lowerBound)
    }

    private func checkedBundle(_ source: String, _ program: IRProgram, values: [String: String] = [:]) throws -> CheckedTurn {
        let turn = try CheckedTurn(source: source, declaration: program.moduleName, identity: program.identity, values: values)
        try turn.bundle.validateDeclaredClosure()
        guard case .compiled(let linked, let ownership, let edges) = turn.bundle.provenance else {
            Issue.record("The checked model must own its refinement targets")
            return turn
        }
        #expect(linked != program.identity)
        #expect(ownership.dropFirst().map(\.moduleName) == edges.map(\.importedModule))
        #expect(Set(turn.bundle.imports.map(\.name)) == Set(edges.map(\.importedModule)))
        return turn
    }
}
