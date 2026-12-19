// Nodes sample their peers and change color when enough replies agree.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SlushProtocol/Slush.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Slush") @TLAModel
package struct SlushModel {
    package enum ID: String, CaseIterable {
        case n1, n2, n3, n4, l1, l2, l3, l4, q1, q2, q3, q4
        case client = "ClientRequest"
        package var tlaValue: TLAValue {
            switch self {
            case .client: .string(rawValue)
            case .n1, .n2, .n3, .n4, .l1, .l2, .l3, .l4, .q1, .q2, .q3, .q4: .constant(rawValue)
            }
        }
    }

    package enum Color: String, CaseIterable {
        case red = "Red", blue = "Blue", none = "NoColor"
        package static var defaultValue: Self { .none }
        package var tlaValue: TLAValue {
            switch self {
            case .red, .blue: .string(rawValue)
            case .none: .constant(rawValue)
            }
        }
    }

    package enum MissingMessage: CaseIterable {
        @TLAName("NoMessage") case none
    }

    /// A message, tagged in its `type` field with upstream's message type strings.
    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("QueryMessageType") case query(src: ID, dst: ID, color: Color)
        @TLAName("QueryReplyMessageType") case reply(src: ID, dst: ID, color: Color)
        @TLAName("TerminationMessageType") case termination(pid: ID)
    }

    package enum Location: String, CaseIterable {
        case queryLoop = "QueryReplyLoop", wait = "WaitForQueryMessageOrTermination", respond = "RespondToQueryMessage"
        case requireColor = "RequireColorAssignment", execute = "ExecuteSlushLoop", sample = "QuerySampleSet"
        case tally = "TallyQueryReplies", terminate = "SlushLoopTermination"
        case clientLoop = "ClientRequestLoop", assign = "AssignColorToNode", done = "Done"
    }

    @TLAName("SlushIterationCount") package let slushIterationCount: Int
    @TLAName("SampleSetSize") package let sampleSetSize: Int
    @TLAName("PickFlipThreshold") package let pickFlipThreshold: Int
    @TLAName("Node") package let node: Set<ID>
    @TLAName("SlushLoopProcess") package let slushLoopProcess: Set<ID>
    @TLAName("SlushQueryProcess") package let slushQueryProcess: Set<ID>
    @TLAName("HostMapping")
    package let hostMapping: Set<Set<ID>>
    @TLAName("NoColor") package let noColor: Color
    @TLAName("NoMessage") package let noMessage: MissingMessage

    private(set) package var pick: TotalMap<ID, Color>
    private(set) package var message: Set<Message> = []
    private(set) package var sampleSet: TotalMap<ID, Set<ID>>
    private(set) package var loopVariant: TotalMap<ID, Int>
    @TLAName("pc") private(set) package var locations: TotalMap<ID, Location>

    static let colors = Set([Color.red, Color.blue])
    var processes: Set<ID> { slushQueryProcess.union(slushLoopProcess).union([ID.client]) }
    var hostOf: TotalMap<ID, ID> { Self.hosts(slushLoopProcess.union(slushQueryProcess), node, hostMapping) }

    static func hosts(_ processes: Set<ID>, _ nodes: Set<ID>, _ mapping: Set<Set<ID>>) -> TotalMap<ID, ID> {
        TotalMap(keys: processes) { pid in
            #choose(from: nodes) { host in mapping.contains { group in group.contains(host) && group.contains(pid) } }
        }
    }
    var finished: Set<Message> {
        Set(slushLoopProcess.map { pid in Message.termination(pid: pid) })
    }

    init(slushIterationCount: Int, sampleSetSize: Int, pickFlipThreshold: Int, node: Set<ID>,
         slushLoopProcess: Set<ID>, slushQueryProcess: Set<ID>, hostMapping: Set<Set<ID>>, noColor: Color, noMessage: MissingMessage) {
        self.slushIterationCount = slushIterationCount
        self.sampleSetSize = sampleSetSize
        self.pickFlipThreshold = pickFlipThreshold
        self.node = node
        self.slushLoopProcess = slushLoopProcess
        self.slushQueryProcess = slushQueryProcess
        self.hostMapping = hostMapping
        self.noColor = noColor
        self.noMessage = noMessage
        pick = TotalMap(keys: node) { member in noColor }
        sampleSet = TotalMap(keys: slushLoopProcess) { pid in Set<ID>() }
        loopVariant = TotalMap(keys: slushLoopProcess) { pid in 0 }
        locations = TotalMap(keys: slushQueryProcess.union(slushLoopProcess).union([ID.client])) { pid in
            slushQueryProcess.contains(pid) ? Location.queryLoop
                : (slushLoopProcess.contains(pid) ? Location.requireColor : Location.clientLoop)
        }
    }

    @Assumption var equalPopulations: Bool { node.count == slushLoopProcess.count && node.count == slushQueryProcess.count }
    @Assumption var validParameters: Bool { slushIterationCount >= 0 && sampleSetSize >= 0 && pickFlipThreshold >= 0 }
    @Assumption var hostMappingType: Bool {
        node.count == hostMapping.count && hostMapping.allSatisfy { group in
            group.count == 3 && group.contains { member in node.contains(member) }
                && group.contains { member in slushLoopProcess.contains(member) }
                && group.contains { member in slushQueryProcess.contains(member) }
        }
    }

    @TLAName("QueryReplyLoop") @Action mutating func queryLoop(@In(\Self.slushQueryProcess) process: ID) throws {
        try #when(locations[process] == .queryLoop)
        locations[process] = message == finished ? Location.done : Location.wait
    }

    @TLAName("WaitForQueryMessageOrTermination") @Action mutating func wait(@In(\Self.slushQueryProcess) process: ID) throws {
        try #when(locations[process] == .wait)
        let requested = message.contains { entry in
            if case .query(_, let dst, _) = entry, dst == process { return true }
            return false
        }
        try #when(requested || message == finished)
        locations[process] = message == finished ? Location.queryLoop : Location.respond
    }

    @TLAName("RespondToQueryMessage") @Action mutating func respond(@In(\Self.slushQueryProcess) process: ID) throws {
        try #when(locations[process] == .respond)
        let request = try #oneOf(message.filter { entry in
            if case .query(_, let dst, _) = entry, dst == process { return true }
            return false
        })
        // `request` is a query, so the `default` arms below are never taken.
        let requester = switch request {
        case .query(let src, _, _): src
        default: process
        }
        let requestedColor = switch request {
        case .query(_, _, let color): color
        default: noColor
        }
        let host = hostOf[process]
        let color = pick[host] == noColor ? requestedColor : pick[host]
        pick[host] = color
        message.remove(request)
        message.insert(Message.reply(src: process, dst: requester, color: color))
        locations[process] = .queryLoop
    }

    @TLAName("RequireColorAssignment") @Action mutating func requireColor(@In(\Self.slushLoopProcess) process: ID) throws {
        try #when(locations[process] == .requireColor && pick[hostOf[process]] != noColor)
        locations[process] = .execute
    }

    @TLAName("ExecuteSlushLoop") @Action mutating func execute(@In(\Self.slushLoopProcess) process: ID) throws {
        try #when(locations[process] == .execute)
        locations[process] = loopVariant[process] < slushIterationCount ? Location.sample : Location.terminate
    }

    @TLAName("QuerySampleSet") @Action mutating func sample(@In(\Self.slushLoopProcess) process: ID) throws {
        try #when(locations[process] == .sample)
        let hosts = hostOf
        let host = hosts[process]
        let others = slushQueryProcess.filter { other in hosts[other] != host }
        let group = try #oneOf(Set.all(subsetsOf: others).filter { candidate in candidate.count == sampleSetSize })
        sampleSet[process] = group
        let color = pick[host]
        message.formUnion(Set(group.map { destination in
            Message.query(src: process, dst: destination, color: color)
        }))
        locations[process] = .tally
    }

    @TLAName("TallyQueryReplies") @Action mutating func tally(@In(\Self.slushLoopProcess) process: ID) throws {
        try #when(locations[process] == .tally)
        let received = message.filter { entry in
            if case .reply(let src, let dst, _) = entry, dst == process, sampleSet[process].contains(src) { return true }
            return false
        }
        try #when(sampleSet[process].allSatisfy { sender in
            received.contains { entry in
                if case .reply(let src, _, _) = entry, src == sender { return true }
                return false
            }
        })
        let host = hostOf[process]
        let redReplies = received.filter { entry in
            if case .reply(_, _, let color) = entry, color == .red { return true }
            return false
        }
        let blueReplies = received.filter { entry in
            if case .reply(_, _, let color) = entry, color == .blue { return true }
            return false
        }
        if redReplies.count >= pickFlipThreshold {
            pick[host] = .red
        } else if blueReplies.count >= pickFlipThreshold {
            pick[host] = .blue
        }
        message = message.subtracting(received)
        sampleSet[process] = Set<ID>()
        loopVariant[process] += 1
        locations[process] = .execute
    }

    @TLAName("SlushLoopTermination") @Action mutating func terminate(@In(\Self.slushLoopProcess) process: ID) throws {
        try #when(locations[process] == .terminate)
        message.insert(Message.termination(pid: process))
        locations[process] = .done
    }

    @TLAName("ClientRequestLoop") @Action mutating func clientLoop() throws {
        try #when(locations[.client] == .clientLoop)
        locations[.client] = node.contains { member in pick[member] == noColor } ? Location.assign : Location.done
    }

    @TLAName("AssignColorToNode") @Action mutating func assign() throws {
        try #when(locations[.client] == .assign)
        let member = try #oneOf(node)
        let color = try #oneOf(Self.colors)
        if pick[member] == noColor { pick[member] = color }
        locations[.client] = .clientLoop
    }

    @TLAName("Terminating") @Action mutating func terminating() throws {
        try #when(processes.allSatisfy { pid in locations[pid] == .done })
    }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        Set(pick.keys) == node && node.allSatisfy { id in Self.colors.union([noColor]).contains(pick[id]) }
            && message.allSatisfy { entry in
                switch entry {
                case .query(let src, let dst, let color):
                    Self.colors.contains(color) && slushLoopProcess.contains(src) && slushQueryProcess.contains(dst)
                case .reply(let src, let dst, let color):
                    Self.colors.contains(color) && slushQueryProcess.contains(src) && slushLoopProcess.contains(dst)
                case .termination:
                    finished.contains(entry)
                }
            }
    }
}

package enum SlushChecks {
    package typealias Run = SlushModel.Machine.ValidationScenario

    private static func threeNodes(_ name: String, iterations: Int, sampleSize: Int, threshold: Int) throws -> Run {
        .run(name,
            configuration: .init(slushIterationCount: iterations, sampleSetSize: sampleSize, pickFlipThreshold: threshold,
                node: [.n1, .n2, .n3],
                slushLoopProcess: [.l1, .l2, .l3],
                slushQueryProcess: [.q1, .q2, .q3],
                hostMapping: [[.n1, .l1, .q1], [.n2, .l2, .q2], [.n3, .l3, .q3]],
                noColor: .none, noMessage: .none),
            checking: [.TypeInvariant])
    }

    package static var slushSmall: Run {
        get throws { try threeNodes("SlushSmall", iterations: 1, sampleSize: 2, threshold: 2) }
    }

    package static var slushMedium: Run {
        get throws { try threeNodes("SlushMedium", iterations: 4, sampleSize: 1, threshold: 1) }
    }

    package static var slushLarge: Run {
        get throws {
            .run("SlushLarge",
                     configuration: .init(slushIterationCount: 1, sampleSetSize: 2, pickFlipThreshold: 2,
                         node: [.n1, .n2, .n3, .n4],
                         slushLoopProcess: [.l1, .l2, .l3, .l4],
                         slushQueryProcess: [.q1, .q2, .q3, .q4],
                         hostMapping: [[.n1, .l1, .q1], [.n2, .l2, .q2], [.n3, .l3, .q3], [.n4, .l4, .q4]],
                         noColor: .none, noMessage: .none),
                     checking: [.TypeInvariant])
        }
    }

    package static var scenarios: [Run] { get throws { try [slushSmall, slushMedium, slushLarge] } }
}
