import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import UpstreamParity
@testable import SwiftTLA

struct RefinementExportTests {
    @Test("imported concrete constants and model values receive explicit substitutions", arguments: [
        ("ConcreteConstants", "v_1", "Limit"), ("v_1", "v_1_1", "Limit"),
        ("ConcreteConstants", "v_1", "WF_Limit"), ("ConcreteConstants", "v_1", "SF_Limit"),
        ("ConcreteConstants", "v_1", "TRUE"), ("ConcreteConstants", "v_1", "Len")
    ])
    func bindsImportedConstants(rootName: String, expectedImport: String, constantName: String) throws {
        let marker = constantName == "WF_Limit" ? "_WF_Limit" : "Token"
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
        let collision = constantName == "WF_Limit"
        let turn = try checkedBundle(target + """

        @TLAModel struct \(rootName) {
            \(collision ? "@In([3]) let WF_Limit: Int" : "")
            private(set) var value = 0
            @Action mutating func stay() {}
            @Refinement var Refines: AbstractConstants { AbstractConstants(\(constantName): -2, Marker: .\(marker), value: value) }
        }
        """, declaration: rootName, values: collision ? [constantName: "3"] : [:])
        let bundle = turn.bundle
        let cfgLines = bundle.cfg.split(separator: "\n").map(String.init)
        // The module identifier can move aside. The formal value in the configuration must not.
        let token = collision ? marker + "_" : marker
        if collision {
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
        """, declaration: "Root")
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
        """, declaration: "ConcreteTargets")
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
    }

    @Test("nested refinement exports retain the complete typed dependency closure")
    func exportsNestedInstances() throws {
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
        """, declaration: "Root")
        #expect(turn.bundle.imports.map(\.name) == ["Leaf", "Middle"])
        if case .compiled(_, let ownership, let edges) = turn.bundle.provenance {
            #expect(ownership.dropFirst().map(\.structuralPath) == [["OuterClaim_target"], ["OuterClaim_target", "InnerClaim_target"]])
            #expect(edges.map(\.importingModule) == ["Root", "Middle"])
        }
    }

    @Test("refinement substitutions follow the concrete actions used for enabledness")
    func ordersEnablednessDependencies() throws {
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
        """, declaration: "EnabledMapping")
        let actionPosition = try #require(turn.bundle.tla.range(of: "\nadvance =="))
        let instancePosition = try #require(turn.bundle.tla.range(of: "Refines_target == INSTANCE Availability WITH available <- ENABLED advance\n"))
        #expect(actionPosition.lowerBound < instancePosition.lowerBound)
    }

    @Test("The instance line names the target by its formal name",
        arguments: ["C", "TRUE_1", "BOOLEAN_1", "STRING_1", "Len_1", "_WF_C", "v_1"])
    func namesTarget(_ name: String) throws {
        let checked = try checkedModel(source: """
            @TLAName("\(name)") @TLAModel struct Abstract {
                private(set) var state = 0
                @Action mutating func stay() {}
            }
            @TLAModel struct Concrete {
                private(set) var count = 0
                @Action mutating func hold() {}
                @Refinement var Refines: Abstract { Abstract(state: 0) }
            }
            """, declaration: "Concrete")
        let bundle = try checked.exported().comparisonBundle(checking: [TLAName("Refines")!], checkDeadlock: false)
        let instance = try #require(bundle.root.tla.range(of: "\nRefines_target == INSTANCE \(name) WITH state <- 0\n"))
        let refinement = try #require(bundle.root.tla.range(of: "\nRefines == Refines_target!Spec\n"))
        #expect(instance.lowerBound < refinement.lowerBound)
        #expect(bundle.imports.map(\.name) == [name])
        #expect(bundle.cfg.contains("PROPERTY Refines"))
    }

    @Test("A library declares no model that a refinement can name")
    func refusesLibraryTarget() {
        let result = Gate.check(source: """
            @TLALibrary enum Abstract { static func spec() -> Bool { true } }
            @TLAModel struct Concrete {
                private(set) var count = 0
                @Action mutating func hold() {}
                @Refinement var Refines: Abstract { Abstract() }
            }
            """, file: "Concrete.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("`Abstract` is not a `@TLAModel`") })
    }

    private func checkedBundle(_ source: String, declaration: String, values: [String: String] = [:]) throws -> CheckedTurn {
        let turn = try CheckedTurn(source: source, declaration: declaration, values: values)
        try turn.bundle.validateDeclaredClosure()
        guard case .compiled(_, let ownership, let edges) = turn.bundle.provenance else {
            Issue.record("The checked model must own its refinement targets")
            return turn
        }
        #expect(ownership.dropFirst().map(\.moduleName) == edges.map(\.importedModule))
        #expect(Set(turn.bundle.imports.map(\.name)) == Set(edges.map(\.importedModule)))
        return turn
    }
}
