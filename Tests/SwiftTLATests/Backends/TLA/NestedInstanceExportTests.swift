@testable import ParityModels
import Foundation
import SwiftTLAExport
import Testing
import TLAPlusParser
import TLAPlusSyntax
import UpstreamParity
@testable import SwiftTLA

struct NestedInstanceExportTests {
    @Test("Linking rejects names that cannot define a formal refinement",
          arguments: [ModelBehavior.specification, .initialAndNext], ["TRUE", "WF_Claim", "_1"])
    func linkingRejectsInvalidRefinementName(behavior: ModelBehavior, name: String) throws {
        let source = try String(contentsOf: testSourceFile("../../Sources/UpstreamParity/ValidationModels/NestedInstanceFixtures.swift"), encoding: .utf8)
        let mark = behavior == .specification ? "@Refinement" : "@Refinement(behavior: .initialAndNext)"
        let invalid = source.replacingOccurrences(of: "@TLAName(\"OuterClaim\") @Refinement", with: "@TLAName(\"\(name)\") \(mark)")
        try #require(invalid != source)
        let model = try checkedModel(source: invalid, declaration: "NestedInstanceSource")
        do {
            _ = try model.exported()
            Issue.record("Linking returned a generated formal declaration named '\(name)'")
        } catch {
            #expect(error.description.contains("`\(name)`"))
        }
    }

    @Test("Instance aliases, modules and operands preserve valid names and reject malformed names and keywords",
          arguments: [("Ref", "bad alias"), ("Reference", "bad module"), ("Operand", "IF")])
    func rejectsInvalidResolvedInstanceNames(valid: String, invalid: String) {
        #expect(TLAName(valid)?.text == valid)
        #expect(TLAName(invalid) == nil)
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

    private func program() throws -> any GraphSpecification {
        let scenario = CheckRequest<NestedInstanceSource.Machine>("outer", checking: [.OuterClaim], deadlock: nil)
        return try checkedScenario(scenario, in: "../../Sources/UpstreamParity/ValidationModels/NestedInstanceFixtures.swift")
    }

    @Test("Nested INSTANCE exports keep qualified properties, the ordered closure and the action failure invariant")
    func productionBundle() throws {
        let rendered = try program()
        let bundle = rendered.tlaBundle
        try bundle.validateDeclaredClosure()
        #expect(bundle.imports.map(\.name) == ["Leaf", "Middle"])
        guard case .compiled(_, let ownership, let dependencies) = bundle.provenance else {
            Issue.record("A generated selection must own its transitive modules")
            return
        }
        #expect(ownership.dropFirst().map(\.structuralPath) == [["OuterClaim_target"], ["OuterClaim_target", "InnerClaim_target"]])
        #expect(dependencies == [
            .init(importingModule: bundle.root.name, importedModule: "Middle", structuralPath: ["OuterClaim_target"]),
            .init(importingModule: "Middle", importedModule: "Leaf", structuralPath: ["OuterClaim_target", "InnerClaim_target"])
        ])
        #expect(bundle.tla.contains("\nOuterClaim_target == INSTANCE Middle WITH left <- primary, right <- secondary\n"))
        #expect(bundle.tla.contains("\nOuterClaim == OuterClaim_target!Spec\n"))
        let middleSource = try #require(bundle.imports.first { $0.name == "Middle" }?.tla)
        #expect(middleSource.contains("\nInnerClaim_target == INSTANCE Leaf WITH left <- left, right <- right\n"))
        #expect(middleSource.contains("\nInnerClaim == InnerClaim_target!Spec\n"))
        #expect(bundle.cfg.split(whereSeparator: \.isNewline).contains("PROPERTY OuterClaim"))
        #expect(rendered.actions.map(\.sourceName) == ["Stay"])
        let parsed = TLAPlusParser.Parser.parse(source: bundle.tla)
        try #require(!parsed.hasError)
        let operators = parsed.module.units.compactMap { $0.as(OperatorDeclSyntax.self) }
        let stay = try #require(operators.first { $0.definedName == "Stay" }?.body.as(IfExprSyntax.self))
        let safety = try #require(operators.first { $0.definedName == stay.condition.trimmedDescription })
        #expect(safety.body.trimmedDescription == "secondary /= 0")
        #expect(stay.elseBody.trimmedDescription == "FALSE")
        #expect(bundle.tla.contains("Stay_defined == secondary /= 0"))
        #expect(bundle.cfg.split(whereSeparator: \.isNewline).contains("INVARIANT Stay_defined"))
    }

    @Test("Pinned TLC rejects a legal swap of distinct refinement operands", .enabled(if: pinnedTLCIsInstalled))
    func swappedNestedInstanceOperandsChangeBehavior() throws {
        let rendered = try program()
        let bundle = rendered.tlaBundle
        let original = try pinnedTLCRun(bundle: bundle, id: "nested-instance-original")
        try #require(original.outcome == .completed, "\(original.output)")

        let line = "OuterClaim_target == INSTANCE Middle WITH left <- primary, right <- secondary"
        let wrong = "OuterClaim_target == INSTANCE Middle WITH left <- secondary, right <- primary"
        var lines = bundle.tla.components(separatedBy: "\n")
        let index = try #require(lines.firstIndex(of: line), "\(bundle.tla)")
        lines[index] = wrong
        let mutated = TLAModuleBundle(root: .init(name: bundle.root.name, tla: lines.joined(separator: "\n"), cfg: bundle.cfg),
            imports: bundle.imports, provenance: bundle.provenance)
        let result = try pinnedTLCRun(bundle: mutated, id: "nested-instance-swapped")
        #expect(result.outcome == .safetyViolation || result.outcome == .livenessViolation, "\(result.output)")
        #expect(result.output.contains("property") || result.output.contains("Temporal properties"), "\(result.output)")
    }

    private static let qualifiedLeft = "IF OuterClaim_target!Init THEN primary ELSE secondary"
    private static let qualifiedRight = "IF OuterClaim_target!Init THEN secondary ELSE primary"

    private func qualifiedMappingBundle() throws -> TLAModuleBundle {
        // A qualified TLA+ reference has no Swift spelling. Build the two
        // substitutions with the same typed instance writer as a checked mapping.
        let source = try program().tlaBundle(checking: [], checkDeadlock: false)
        let text = try String(contentsOf: testSourceFile("../../Sources/UpstreamParity/ValidationModels/NestedInstanceFixtures.swift"), encoding: .utf8)
        let target = try checkedModel(source: text, declaration: "QualifiedMappingTarget").exported()
        let test = TLA.name(TLAName("Init")!, in: TLAName("OuterClaim_target")!)
        let primary = TLA.name(TLAName("primary")!)
        let secondary = TLA.name(TLAName("secondary")!)
        let copy = TLAName("QualifiedCopy")!
        let claim = TLAName("QualifiedClaim")!
        let module = target.identifiers.module
        let extra = TLAModule(name: TLAName(source.root.name)!, extending: [], [
            .instance(copy, of: module, with: [
                (TLAName("left")!, .ifThenElse(test, primary, secondary)),
                (TLAName("right")!, .ifThenElse(test, secondary, primary))
            ]),
            .define(claim, as: .name(TLAName("Spec")!, in: copy))
        ])
        var root = TLAPlusParser.Parser.parse(source: source.tla).module
        root.units.append(contentsOf: extra.syntax.units)
        guard case .compiled(_, _, let dependencies) = source.provenance else { throw CancellationError() }
        let edge = TLAModuleBundle.ModuleDependency(importingModule: source.root.name, importedModule: module.text,
            structuralPath: [copy.text])
        return .external(root: .init(name: source.root.name, tla: root.description, cfg: source.cfg + "PROPERTY \(claim.text)\n"),
            imports: source.imports + [.init(name: module.text, tla: target.tla)], dependencies: dependencies + [edge])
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
            "Leaf", "Middle", "QualifiedMappingTarget"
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
            #expect(condition.trimmedDescription == "OuterClaim_target!Init")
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
