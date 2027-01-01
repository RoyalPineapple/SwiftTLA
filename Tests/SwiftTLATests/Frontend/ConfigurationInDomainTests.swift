import SwiftTLAExport
@testable import UpstreamParity
@_spi(Checking) import SwiftTLA
import SwiftTLACompiler
import enum SwiftTLAGateCore.GateRule
import Testing

@Suite("@In on a configuration field states its values as @In on a parameter does")
struct ConfigurationInDomainTests {
    @Test("@In(0...2) on a configuration field explores the graph of the same field without @In", arguments: 0...2)
    func sameGraphAsPlainField(route: Int) throws {
        let written = try InRouteCounter(configuredWith: .init(route: route))
            .checkReport(properties: [.withinRoute], checkDeadlock: false, maximumStates: 10)
        let plain = try PlainRouteCounter(configuredWith: .init(route: route))
            .checkReport(properties: [.withinRoute], checkDeadlock: false, maximumStates: 10)
        // UNVERIFIED: route + 1 states, 0 through route, by hand.
        #expect(written.context.traversal?.distinctStates == route + 1)
        #expect(written.context.traversal?.distinctStates == plain.context.traversal?.distinctStates)
        guard case .exhausted = written.outcome, case .exhausted = plain.outcome else {
            Issue.record("Expected both graphs to be exhausted without a violation")
            return
        }
    }

    @Test("a configuration value outside @In is refused; a field without @In takes any given value")
    func refusesValueOutsideDomain() {
        #expect(throws: GeneratedMachineStateDiagnostic.typeMismatch(
            path: "configuration.route", expected: "a member of the declared parameter domain", actual: "3"
        )) { _ = try InRouteCounter.Configuration(route: 3) }
        #expect(PlainRouteCounter.Configuration(route: 3).route == 3)
    }

    @Test("a configuration field without @In exports as a CONSTANT with its value and no ASSUME")
    func plainFieldExportsWithoutAssumption() throws {
        let model = try checkedModel(source: """
            @TLAModel
            struct Capacities {
                let capacity: [String: Int]
                @In(0...2) let route: Int
                private(set) var value = 0
                @Action mutating func stay() throws { try #when(value == 0) }
            }
            """, declaration: "Capacities")
        let configuration = try projection([("capacity", .function([.string("cup"): .int(3)])), ("route", .int(1))])
        let module = try model.configured(with: configuration).exported()
        let bundle = try module.comparisonBundle(checking: [], checkDeadlock: false)
        let lines = bundle.tla.split(separator: "\n").map(String.init)
        #expect(lines.contains { $0.hasPrefix("CONSTANT") && $0.contains("capacity") }, "\(bundle.tla)")
        #expect(!lines.contains { $0.hasPrefix("ASSUME capacity") }, "\(bundle.tla)")
        #expect(lines.contains("ASSUME route \\in 0..2"), "\(bundle.tla)")
    }

    @Test("A setting with no @In uses words when its supplied value exceeds TLC integers", arguments: [2, Int.max])
    func plainIntFieldUsesConfiguredInt64(limit: Int) throws {
        let model = try checkedModel(source: """
            @TLAModel
            struct PlainLimit {
                let limit: Int
                private(set) var value = 0
                @Action mutating func step() throws {
                    try #when(value < limit)
                    value += 1
                }
            }
            """, declaration: "PlainLimit")
        let configuration = try projection([("limit", .int(limit))])
        let module = try model.configured(with: configuration).exported()
        let bundle = try module.comparisonBundle(checking: [], checkDeadlock: false)
        #expect(ConfiguredInt64.isDeclared(in: bundle.tla) == (limit == Int.max), "\(bundle.tla)")
        if limit == Int.max {
            #expect(bundle.cfg.contains("CONSTANT limit <- __SwiftIntSetting0"))
            #expect(bundle.tla.contains("__SwiftIntSetting0 == \(ConfiguredInt64.literal(limit))"))
        } else {
            #expect(bundle.cfg.contains("CONSTANT limit = \(limit)"))
        }
        #expect(!bundle.tla.contains("ASSUME limit"), "\(bundle.tla)")
    }

    @Test("@In(\\Self.nodes) takes the members of an earlier configuration field")
    func keyPathToEarlierField() throws {
        let machine = try InLeaderElection(configuredWith: .init(nodes: [1, 2], leader: 2))
        let report = try machine.checkReport(properties: [.leaderIsANode], checkDeadlock: false, maximumStates: 10)
        // UNVERIFIED: not elected, then elected.
        #expect(report.context.traversal?.distinctStates == 2)
        #expect(throws: GeneratedMachineStateDiagnostic.typeMismatch(
            path: "configuration.leader", expected: "a member of the declared parameter domain", actual: "3"
        )) { _ = try InLeaderElection.Configuration(nodes: [1, 2], leader: 3) }
    }

    @Test("@In values of another type than the field are refused at the @In")
    func rejectsMistypedDomain() throws {
        let source = """
            @TLAModel
            struct Misdeclared {
                @In(["a"]) let route: Int
                private(set) var value = 0
                @Action mutating func stay() throws { try #when(value == 0) }
            }
            """
        #expect(try gateRefusals(in: source) == [GateRefusal(.domainType, line: 3)])
    }

    @Test("the reader names what is wrong with @In on a model field", arguments: [
        ("@In(\\Self.later) let route: Int\n    let later: Set<Int>", "names an earlier configuration field"),
        ("let route: Int\n    @In(0...2) private(set) var extra = 0", "A state `var` starts at its value")
    ])
    func rejectsMisplacedOrMistypedDomain(fields: String, message: String) {
        let source = """
            @TLAModel
            struct Misdeclared {
                \(fields)
                private(set) var value = 0
                @Action mutating func stay() throws { try #when(value == 0) }
            }
            """
        do {
            _ = try CompiledModel(fixtureSource: source, declarationNamed: "Misdeclared")
            Issue.record("A model with a misdeclared @In compiled")
        } catch {
            #expect(String(describing: error).contains(message), "\(error)")
        }
    }
}
