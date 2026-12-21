import Foundation
import SwiftTLACompilerSupport
import Testing
import TLAPlusParser
import TLAPlusSyntax
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct NestedInstanceExportTests {
    @Test("Linking rejects names that cannot define a formal refinement",
          arguments: [ModelBehavior.specification, .initialAndNext], ["TRUE", "WF_Claim", "_1"])
    func linkingRejectsInvalidRefinementName(behavior: ModelBehavior, name: String) throws {
        let source = try program().render(validation: nil)
        let target = try mappingTarget()
        do {
            _ = try source.linkingGeneratedRefinement(name, instance: "Linked", target: target, behavior: behavior,
                parameters: [], state: [("left", "primary"), ("right", "secondary")])
            Issue.record("Linking returned a generated formal declaration named '\(name)'")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidFormalDeclaration)
            #expect(diagnostic.stage == .rendering)
            #expect(diagnostic.path.hasSuffix(".\(name)"))
            #expect(diagnostic.actual.contains(name))
        }
    }

    @Test("The renderer rejects invalid names on a compiler-owned instance", arguments: [
        ("bad alias", "Reference", "Operand"),
        ("Ref", "bad module", "Operand"),
        ("Ref", "Reference", "IF")
    ])
    func rejectsInvalidResolvedInstanceNames(alias: String, module: String, parameter: String) throws {
        do {
            _ = try TLAModuleSource.Section.instance(alias, of: module, bindings: [(parameter, .literal(.int(1)))])
            Issue.record("The renderer must reject invalid compiler-owned names")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.stage == .rendering)
            #expect(diagnostic.code == .invalidFormalDeclaration)
            #expect(diagnostic.path == "instance.\(alias)")
        }
    }

    @Test("An external formal bundle preserves the original files and records their origin")
    func externalBundlePreservesOrigin() throws {
        let root = TLAModuleFile(name: "ExternalRoot",
            tla: "---- MODULE ExternalRoot ----\n\\* original formatting\nEXTENDS ExternalMath\n====\n",
            cfg: "\\* external settings\nCHECK_DEADLOCK FALSE\n")
        let dependency = TLAModuleFile(name: "ExternalMath",
            tla: "---- MODULE ExternalMath ----\nDouble(x) == x+x\n====\n")
        let edge = TLAModuleBundle.ModuleDependency(importingModule: root.name, importedModule: dependency.name,
            structuralPath: ["ExternalMath"])
        let bundle = TLAModuleBundle.external(root: root, imports: [dependency], dependencies: [edge])
        try bundle.validateDeclaredClosure()
        #expect(bundle.provenance == .external(dependencies: [edge]))
        #expect(bundle.files == [dependency, root])
        let selected = bundle.replacingConfiguration("CHECK_DEADLOCK TRUE\n")
        #expect(selected.provenance == bundle.provenance)
        #expect(selected.root.tla.utf8.elementsEqual(root.tla.utf8))
        #expect(selected.imports == bundle.imports)
    }

    private func program() throws -> IRProgram {
        let left = Var<Int>("left")
        let right = Var<Int>("right")
        let leaf = TLASpec("Leaf") {
            Variable(left, 2)
            Variable(right, 5)
            Action("Stay") { left.stays && right.stays }
        }
        let inner = Instance("Inner", of: leaf)
        let middle = TLASpec("Middle") {
            Variable(left, 2)
            Variable(right, 5)
            Action("Stay") { left.stays && right.stays }
            inner
            RefinementDecl(name: "InnerClaim", instance: inner.reference, operator: .spec,
                mappings: [.init(left, from: left), .init(right, from: right)])
        }
        let outer = Instance("Outer", of: middle)
        let primary = Var<Int>("primary")
        let secondary = Var<Int>("secondary")
        let source = TLASpec("NestedInstance") {
            Variable(primary, 2)
            Variable(secondary, 5)
            Action("Stay") {
                primary.becomes(primary + (secondary / secondary - 1)) && secondary.stays
            }
            outer
            RefinementDecl(name: "OuterClaim", instance: outer.reference, operator: .spec,
                mappings: [.init(left, from: primary), .init(right, from: secondary)])
        }
        return try IRProgram(inputs: SourceTypeResolver().resolve(in: source.compile()))
    }

    private func mappingTarget() throws -> RenderedSpecification {
        let left = Var<Int>("left")
        let right = Var<Int>("right")
        let target = TLASpec("QualifiedMappingTarget") {
            Variable(left, 2)
            Variable(right, 5)
            Action("Stay") { left.stays && right.stays }
        }
        return try target.compile().productExport()
    }

    @Test("Nested INSTANCE exports keep qualified properties, the ordered closure and the action failure invariant")
    func productionBundle() throws {
        let program = try program()
        let module = try program.renderModule()
        let rendered = try program.render(validation: nil)
        let bundle = rendered.tlaBundle
        try bundle.validateDeclaredClosure()
        let middle = "NestedInstance__Refinement0"
        let leaf = middle + "__Refinement0"
        #expect(bundle.imports.map(\.name) == [middle, leaf])
        #expect(module.importedOwnership.map(\.structuralPath) == [["Outer"], ["Outer", "Inner"]])
        #expect(module.dependencies == [
            .init(importingModule: bundle.root.name, importedModule: middle, structuralPath: ["Outer"]),
            .init(importingModule: middle, importedModule: leaf, structuralPath: ["Outer", "Inner"])
        ])
        #expect(bundle.tla.contains("\nOuter == INSTANCE \(middle) WITH left <- primary, right <- secondary\n"))
        #expect(bundle.tla.contains("\nOuterClaim == Outer!Spec\n"))
        let middleSource = try #require(bundle.imports.first?.tla)
        #expect(middleSource.contains("\nInner == INSTANCE \(leaf) WITH left <- left, right <- right\n"))
        #expect(middleSource.contains("\nInnerClaim == Inner!Spec\n"))
        #expect(bundle.cfg.split(whereSeparator: \.isNewline).contains("PROPERTY OuterClaim"))
        #expect(rendered.actions.map(\.sourceName) == ["Stay"])
        let lines = bundle.tla.split(whereSeparator: \.isNewline)
        #expect(lines.contains { $0.hasPrefix("__SwiftTLAAnyEvaluationFailure0 == ") && $0.contains("secondary") })
        #expect(lines.contains("__SwiftTLAEvaluationOK == ~(__SwiftTLAAnyEvaluationFailure0)"))
    }

    @Test("Pinned TLC rejects a legal swap of distinct refinement operands", .enabled(if: pinnedTLCIsInstalled))
    func swappedNestedInstanceOperandsChangeBehavior() throws {
        let rendered = try program().render(validation: nil)
        let bundle = rendered.tlaBundle
        let original = try pinnedTLCRun(bundle: bundle, id: "nested-instance-original")
        try #require(original.outcome == .completed, "\(original.output)")

        let line = "Outer == INSTANCE NestedInstance__Refinement0 WITH left <- primary, right <- secondary"
        let wrong = "Outer == INSTANCE NestedInstance__Refinement0 WITH left <- secondary, right <- primary"
        var lines = bundle.tla.components(separatedBy: "\n")
        let index = try #require(lines.firstIndex(of: line), "\(bundle.tla)")
        lines[index] = wrong
        let mutated = TLAModuleBundle(root: .init(name: bundle.root.name, tla: lines.joined(separator: "\n"), cfg: bundle.cfg),
            imports: bundle.imports, provenance: bundle.provenance)
        let result = try pinnedTLCRun(bundle: mutated, id: "nested-instance-swapped")
        #expect(result.outcome == .safetyViolation || result.outcome == .livenessViolation, "\(result.output)")
        #expect(result.output.contains("property") || result.output.contains("Temporal properties"), "\(result.output)")
    }

    private static let qualifiedLeft = "IF Outer!Init THEN primary ELSE secondary"
    private static let qualifiedRight = "IF Outer!Init THEN secondary ELSE primary"

    private func qualifiedMappingBundle() throws -> TLAModuleBundle {
        let source = try program().render(validation: nil)
        let linked = try source.linkingGeneratedRefinement("QualifiedClaim", instance: "QualifiedCopy",
            target: mappingTarget(), behavior: .specification, parameters: [],
            state: [("left", Self.qualifiedLeft), ("right", Self.qualifiedRight)])
        return try linked.tlaBundle(checking: ["QualifiedClaim"], checkDeadlock: false)
    }

    private func qualifiedSubstitutions(_ source: String) throws -> [SubstitutionSyntax] {
        let module = TLAPlusParser.Parser.parse(source: source)
        try #require(!module.hasError)
        let instance = try #require(module.module.units.lazy.compactMap { $0.as(ModuleDefinitionDeclSyntax.self) }
            .first { $0.instantiation.moduleName.text == "QualifiedMappingTarget" })
        return Array(instance.instantiation.withClause?.substitutions ?? [])
    }

    @Test("The linked refinement renders qualified references inside ordered conditional operands")
    func nestedQualifiedWithOperands() throws {
        let bundle = try qualifiedMappingBundle()
        try bundle.validateDeclaredClosure()
        #expect(bundle.imports.map(\.name) == [
            "NestedInstance__Refinement0", "NestedInstance__Refinement0__Refinement0", "QualifiedMappingTarget"
        ])
        #expect(bundle.cfg.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("PROPERTY ") } == ["PROPERTY QualifiedClaim"])
        #expect(bundle.tla.contains("\nQualifiedClaim == QualifiedCopy!Spec\n"))
        let substitutions = try qualifiedSubstitutions(bundle.tla)
        #expect(substitutions.map(\.target.text) == ["left", "right"])
        try #require(substitutions.count == 2)
        for (binding, expected) in zip(substitutions, [Self.qualifiedLeft, Self.qualifiedRight]) {
            #expect(binding.replacement.is(ParenExprSyntax.self))
            let body = try #require(binding.replacement.operands.first)
            #expect(body.is(IfExprSyntax.self))
            #expect(body.trimmedDescription == expected)
            let condition = try #require(body.operands.first)
            #expect(condition.as(GeneralIdentifierExprSyntax.self)?.prefixElements.isEmpty == false)
            #expect(condition.trimmedDescription == "Outer!Init")
        }
    }

    @Test("TLC rejects swapping two well-formed qualified conditional mappings", .enabled(if: pinnedTLCIsInstalled))
    func swappingNestedQualifiedWithOperandsChangesObservedProperty() throws {
        let bundle = try qualifiedMappingBundle()
        let original = try pinnedTLCRun(bundle: bundle, id: "qualified-conditional-original")
        try #require(original.outcome == .completed, "\(original.output)")

        let prefix = "QualifiedCopy == INSTANCE QualifiedMappingTarget WITH "
        let left = "(\(Self.qualifiedLeft))", right = "(\(Self.qualifiedRight))"
        var lines = bundle.tla.components(separatedBy: "\n")
        let index = try #require(lines.firstIndex(of: prefix + "left <- \(left), right <- \(right)"), "\(bundle.tla)")
        lines[index] = prefix + "left <- \(right), right <- \(left)"
        let mutatedSource = lines.joined(separator: "\n")
        let substitutions = try qualifiedSubstitutions(mutatedSource)
        #expect(substitutions.map(\.target.text) == ["left", "right"])
        #expect(substitutions.map(\.replacement.trimmedDescription) == [right, left])
        let mutated = TLAModuleBundle(root: .init(name: bundle.root.name, tla: mutatedSource, cfg: bundle.cfg),
            imports: bundle.imports, provenance: bundle.provenance)
        let rejected = try pinnedTLCRun(bundle: mutated, id: "qualified-conditional-swapped")
        #expect(rejected.outcome == .safetyViolation || rejected.outcome == .livenessViolation, "\(rejected.output)")
        #expect(rejected.output.contains("property") || rejected.output.contains("Temporal properties"), "\(rejected.output)")
    }
}
