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
        let direct = try abstract.compile().productExport().tlaBundle
        #expect(abstract.constants.first?.name == constantName)
        let definition = try #require(direct.tla.split(separator: "\n").first { $0.hasSuffix(" == -2") })
        let limitDefinition = definition.prefix { !$0.isWhitespace }
        let limitBinding = try #require(direct.cfg.split(separator: "\n").first {
            $0.hasPrefix("CONSTANT ") && $0.hasSuffix(" <- \(limitDefinition)")
        })
        let limitName = String(limitBinding.dropFirst("CONSTANT ".count).prefix { !$0.isWhitespace })
        #expect(constantName == "Limit" ? limitName == constantName : limitName != constantName)
        #expect(!limitName.hasPrefix("WF_") && !limitName.hasPrefix("SF_"))
        #expect(!["TRUE", "Len"].contains(limitName))
        #expect(limitName != marker)
        #expect(direct.tla.contains("\(limitDefinition) == -2\n"))
        #expect(!direct.cfg.contains("CONSTANT \(limitName) ="))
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
        let module = try program.renderModule()
        let cfgLines = try module.configuration.render(usesSymmetryReduction: false).split(separator: "\n").map(String.init)
        var rootConstantNames = [marker]
        if constantName == "WF_Limit" {
            #expect(source.constants == [ConstantDecl(constantName, .int(3))])
            let binding = try #require(cfgLines.first {
                $0.hasPrefix("CONSTANT ") && $0.hasSuffix(" = 3")
            })
            let rootName = String(binding.dropFirst("CONSTANT ".count).prefix { !$0.isWhitespace })
            #expect(rootName != marker)
            #expect(module.renderedModuleSource.contains("ASSUME \(rootName) = 3"))
            rootConstantNames.append(rootName)
        }
        let rootDeclaration = "CONSTANTS \(rootConstantNames.sorted().joined(separator: ", "))\n"
        #expect(module.imports.contains { $0.name == expectedImport })
        let imported = try #require(module.imports.first { $0.name == "\(rootName)__Refinement0" })
        #expect(imported.tla.contains("EXTENDS Integers, FiniteSets, Sequences, \(expectedImport)\n"))
        #expect(module.renderedModuleSource.contains(rootDeclaration))
        #expect(module.renderedModuleSource.contains("\(limitName) <- -2"))
        #expect(module.renderedModuleSource.contains("Marker <- \(marker)"))
        #expect(module.renderedModuleSource.contains("\(marker) <- \(marker)"))
        #expect(cfgLines.contains("CONSTANT \(marker) = \(marker)"))
        #expect(try #require(module.imports.first).tla.contains("CONSTANTS \([limitName, "Marker", marker].sorted().joined(separator: ", "))\n"))
        let plusCalSource = try #require(try program.renderAuthoredPlusCal(declarations: module))
        let plusCal = plusCalSource.text
        #expect(plusCal.contains(rootDeclaration))
        #expect(plusCal.contains("Abstract == INSTANCE \(rootName)__Refinement0"))
        #expect(plusCal.contains("\(limitName) <- -2"))
        #expect(plusCal.contains("Marker <- \(marker)"))
        #expect(plusCal.contains("\(marker) <- \(marker)"))
        let instancePosition = try #require(plusCal.range(of: "Abstract == INSTANCE"))
        let claimPosition = try #require(plusCal.range(of: "Refines == Abstract!Spec"))
        #expect(instancePosition.lowerBound < claimPosition.lowerBound)
        try validateBundle(module, name: program.moduleName, identity: program.identity, plusCal: plusCalSource)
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
        let module = try program.renderModule()
        #expect(module.imports.count == 2)
        let expectedInit = #"""
        Init ==
          /\ value = 3
          /\ (IF (value >= (-2 * 1000000000 - 147483648) /\ value <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE value \in ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)..((9 * 1000000000 + 223372036) * 1000000000 + 854775807))
        """#
        for imported in module.imports {
            let initial = try #require(imported.tla.components(separatedBy: "\n\n").first {
                $0.hasPrefix("Init ==")
            })
            #expect(initial == expectedInit)
            #expect(!imported.tla.contains("CONSTANTS Limit"))
        }
        try validateBundle(module, name: program.moduleName, identity: program.identity)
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
        surface.authoredStruct = GeneratedSurface.AuthoredStruct(inputs: [], state: ["count"], actions: ["stay": .init(labels: [])])
        let swiftMembers = try SwiftBackend.members(for: MacroCompilation(program: program, surface: surface))
        let module = try program.renderModule()
        #expect(module.configuration.refinements == ["SecondClaim", "FirstClaim"])
        #expect(module.imports.map(\.name) == ["ConcreteTargets__Refinement1", "ConcreteTargets__Refinement0"])
        #expect(module.renderedModuleSource.contains("Second == INSTANCE ConcreteTargets__Refinement1 WITH value <- (count + 1)"))
        #expect(module.renderedModuleSource.contains("First == INSTANCE ConcreteTargets__Refinement0 WITH value <- count"))
        #expect(module.renderedModuleSource.contains("SecondClaim == Second!Spec"))
        #expect(module.importedOwnership.map(\.structuralPath) == [["Second"], ["First"]])
        try validateBundle(module, name: program.moduleName, identity: program.identity)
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
        let module = try program.renderModule()
        #expect(module.imports.map(\.name) == ["Root__Refinement0", "Root__Refinement0__Refinement0"])
        #expect(module.importedOwnership.map(\.structuralPath) == [["Outer"], ["Outer", "Inner"]])
        #expect(module.dependencies.map(\.importingModule) == ["Root", "Root__Refinement0"])
        try validateBundle(module, name: program.moduleName, identity: program.identity)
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
        let module = try program.renderModule()
        let actionPosition = try #require(module.renderedModuleSource.range(of: "advance =="))
        let instancePosition = try #require(module.renderedModuleSource.range(of: "Availability == INSTANCE"))
        #expect(actionPosition.lowerBound < instancePosition.lowerBound)
        try validateBundle(module, name: program.moduleName, identity: program.identity)
    }

    private func validateBundle(_ module: RenderedModule, name: String, identity: CompilationIdentity, plusCal: TLAModuleSource? = nil) throws {
        let configuration = module.configuration
        let rendered = try RenderedSpecification(_generatedModule: module.source,
            compilationIdentity: identity.value, declarations: configuration.declarations,
            _generatedConstants: module.constantValues,
            checkDeadlock: configuration.checkDeadlock,
            _generatedIntegerBitWidth: Int.bitWidth,
            _generatedIntrinsicInvariants: configuration.intrinsicInvariants,
            invariants: configuration.invariants,
            reachabilityProperties: configuration.reachabilityProperties, properties: configuration.properties,
            refinements: configuration.refinements, symmetry: configuration.symmetry, actions: module.renderedActions,
            _generatedPlusCal: plusCal.map { .success($0) },
            _generatedImports: try module.imports.map { imported in
                let owner = try #require(module.importedOwnership.first { $0.moduleName == imported.name })
                return (imported.name, imported.tla, owner.structuralPath)
            },
            _generatedDependencies: module.dependencies.map { ($0.importingModule, $0.importedModule, $0.structuralPath) })
        try rendered.tlaBundle.validateDeclaredClosure()
        #expect(rendered.tlaBundle.imports == module.imports)
        if plusCal != nil {
            let authored = try rendered.plusCalBundle()
            try authored.validateDeclaredClosure()
            #expect(authored.imports == module.imports)
            #expect(authored.root.cfg == rendered.tlaBundle.root.cfg)
        }
    }
}
