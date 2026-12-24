import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct InjectedOneWayTLCTests {
    enum Owner: String, CaseIterable, Sendable {
        case injected = "InjectedOneWayOwner"
        case mixed = "MixedServiceOwner"

        var capacity: Int { self == .injected ? 2 : 1 }
        var inputs: Set<String> { self == .injected ? ["refreshDirect", "refreshForwarded"] : ["refresh"] }
        var fields: Set<String> {
            self == .injected ? ["$service", "direct", "forwarded", "$service.inbox"] : ["$service", "$service.inbox"]
        }
        var goals: [String] { self == .injected ? ["bothRequested", "service_refreshed"] : ["service_refreshed"] }
    }

    static func model(_ owner: Owner) throws -> Model {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures")
        let fixture = folder.appendingPathComponent("InjectedOneWayFixtures.swift")
        let service = try String(contentsOf: folder.appendingPathComponent("MixedServiceFixtures.swift"), encoding: .utf8)
        let source = service + "\n" + (try String(contentsOf: fixture, encoding: .utf8))
        let result = Gate.check(source: source, file: fixture.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == owner.rawValue })
    }

    @Test(arguments: Owner.allCases)
    func onlyTheServiceOwnsAnInbox(_ owner: Owner) throws {
        let model = try Self.model(owner)
        let module = try model.exported()
        #expect(Set(model.fields.map(\.name.swift)) == owner.fields)
        #expect(Set(model.actions.map(\.name.swift)) == owner.inputs.union(["$service.receive"]))
        let take = try #require(model.takes.first)
        #expect(model.takes.count == 1)
        #expect(model.fields[take.field.index].name.swift == "$service.inbox")
        #expect(take.path.isEmpty && take.address == nil)
        #expect(module.tla.contains("NoQueueOverfill == Len(service_inbox) <= \(owner.capacity)"))
        #expect(module.tla.contains("WF_vars(service_receive)"))
        #expect(!module.tla.contains("service_outbox"))
        #expect(!module.tla.contains("_return_reserve"))
        #expect(!module.tla.contains("forwarded_supplied_receive"))
        #expect(!module.tla.contains("direct_endpoint_receive"))
        #expect(Set(module.reachability.keys) == Set(owner.goals))
        #expect(model.claims.contains { $0.name.swift == "service.refreshed" && $0.role == .reachable })
    }
}

extension CheckedOutputTLCTests {
    private static func refreshQueue(_ count: Int) -> String {
        "<<" + Array(repeating: "[refresh|-><<>>]", count: count).joined(separator: ",") + ">>"
    }

    @Test func bothInjectedSendersShareOneFIFO() throws {
        func state(direct: Bool, forwarded: Bool, available: Bool, pending: Int) -> String {
            "direct=[requested|->\(direct ? "TRUE" : "FALSE")],"
                + "forwarded=[client|->[requested|->\(forwarded ? "TRUE" : "FALSE")]],"
                + "service=[available|->\(available ? "TRUE" : "FALSE")],service_inbox=\(Self.refreshQueue(pending))"
        }
        let start = state(direct: false, forwarded: false, available: false, pending: 0)
        let direct = state(direct: true, forwarded: false, available: false, pending: 1)
        let forwarded = state(direct: false, forwarded: true, available: false, pending: 1)
        let directServed = state(direct: true, forwarded: false, available: true, pending: 0)
        let forwardedServed = state(direct: false, forwarded: true, available: true, pending: 0)
        let bothWaiting = state(direct: true, forwarded: true, available: false, pending: 2)
        let oneWaiting = state(direct: true, forwarded: true, available: true, pending: 1)
        let drained = state(direct: true, forwarded: true, available: true, pending: 0)
        // Both sender orders reach the same two-message queue without a delivery.
        // A service turn consumes exactly one refresh and neither caller changes.
        let expected: Set<String> = [start,
            "\(start) -refreshDirect-> \(direct)", "\(start) -refreshForwarded-> \(forwarded)",
            "\(direct) -refreshForwarded-> \(bothWaiting)", "\(forwarded) -refreshDirect-> \(bothWaiting)",
            "\(direct) -service_receive-> \(directServed)", "\(forwarded) -service_receive-> \(forwardedServed)",
            "\(directServed) -refreshForwarded-> \(oneWaiting)", "\(forwardedServed) -refreshDirect-> \(oneWaiting)",
            "\(bothWaiting) -service_receive-> \(oneWaiting)", "\(oneWaiting) -service_receive-> \(drained)"]
        #expect(try graph(InjectedOneWayTLCTests.model(.injected), count: 8) == expected)
    }

    @Test func theUnusedReturningActionDoesNotCreateAnotherWire() throws {
        func state(available: Bool, pending: Int) -> String {
            "service=[available|->\(available ? "TRUE" : "FALSE")],service_inbox=\(Self.refreshQueue(pending))"
        }
        let start = state(available: false, pending: 0)
        let sent = state(available: false, pending: 1)
        let served = state(available: true, pending: 0)
        let sentAgain = state(available: true, pending: 1)
        let expected: Set<String> = [start, "\(start) -refresh-> \(sent)", "\(sent) -service_receive-> \(served)",
            "\(served) -refresh-> \(sentAgain)", "\(sentAgain) -service_receive-> \(served)"]
        #expect(try graph(InjectedOneWayTLCTests.model(.mixed), count: 4) == expected)
    }

    @Test(arguments: InjectedOneWayTLCTests.Owner.allCases)
    func oneWayReachabilityUsesActualServiceAndCallerState(_ owner: InjectedOneWayTLCTests.Owner) throws {
        let model = try InjectedOneWayTLCTests.model(owner)
        for goal in owner.goals {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, log, _) = try runTLC(model, in: directory, reaching: goal)
            try #require(status != 0 && log.contains("Invariant \(goal)_unreached is violated"), "\(log)")
            let last = try #require(log.range(of: "State 3:"), "\(log)")
            let witness = log[last.upperBound...].filter { !$0.isWhitespace }
            #expect(!witness.contains("State4:"))
            if goal == "bothRequested" {
                #expect(witness.contains("direct=[requested|->TRUE]"))
                #expect(witness.contains("forwarded=[client|->[requested|->TRUE]]"))
                #expect(witness.contains("service_inbox=\(Self.refreshQueue(2))"))
            } else {
                #expect(witness.contains("service=[available|->TRUE]"))
                #expect(witness.contains("service_inbox=<<>>"))
            }
        }
    }
}
