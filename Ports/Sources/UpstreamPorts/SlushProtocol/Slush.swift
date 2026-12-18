// Nodes sample their peers and change color when enough replies agree.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SlushProtocol/Slush.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "Slush")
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

    package enum MessageKind: String, CaseIterable {
        case query = "QueryMessageType", reply = "QueryReplyMessageType", termination = "TerminationMessageType"
    }

    package struct Exchange: Hashable, Sendable {
        package let type: MessageKind
        package let src: ID
        package let dst: ID
        package let color: Color
    }

    package struct Termination: Hashable, Sendable {
        package let type: MessageKind
        package let pid: ID
    }

    package typealias Message = OneOf<Exchange, Termination>

    package enum Location: String, CaseIterable {
        case queryLoop = "QueryReplyLoop", wait = "WaitForQueryMessageOrTermination", respond = "RespondToQueryMessage"
        case requireColor = "RequireColorAssignment", execute = "ExecuteSlushLoop", sample = "QuerySampleSet"
        case tally = "TallyQueryReplies", terminate = "SlushLoopTermination"
        case clientLoop = "ClientRequestLoop", assign = "AssignColorToNode", done = "Done"
    }

    @TLAName("SlushIterationCount") package let slushIterationCount: Int
    @TLAName("SampleSetSize") package let sampleSetSize: Int
    @TLAName("PickFlipThreshold") package let pickFlipThreshold: Int
    @TLAName("Node") @TLADomain(Subsets(of: Set<ID>([.n1, .n2, .n3, .n4]))) package let node: Set<ID>
    @TLAName("SlushLoopProcess") @TLADomain(Subsets(of: Set<ID>([.l1, .l2, .l3, .l4]))) package let slushLoopProcess: Set<ID>
    @TLAName("SlushQueryProcess") @TLADomain(Subsets(of: Set<ID>([.q1, .q2, .q3, .q4]))) package let slushQueryProcess: Set<ID>
    @TLAName("HostMapping")
    @TLADomain(Set<Set<Set<ID>>>([
        Set<Set<ID>>([[ID.n1, ID.l1, ID.q1], [ID.n2, ID.l2, ID.q2], [ID.n3, ID.l3, ID.q3]]),
        Set<Set<ID>>([[ID.n1, ID.l1, ID.q1], [ID.n2, ID.l2, ID.q2], [ID.n3, ID.l3, ID.q3], [ID.n4, ID.l4, ID.q4]])
    ]))
    package let hostMapping: Set<Set<ID>>
    @TLAName("NoColor") @TLADomain(Set<Color>([.none])) package let noColor: Color
    @TLAName("NoMessage") @TLADomain(Set<MissingMessage>([.none])) package let noMessage: MissingMessage

    private(set) package var pick: [ID: Color]
    private(set) package var message: Set<Message> = Set<Message>()
    private(set) package var sampleSet: [ID: Set<ID>]
    private(set) package var loopVariant: [ID: Int]
    @TLAName("pc") private(set) package var locations: [ID: Location]

    static let colors = Set([Color.red, Color.blue])
    var processes: Set<ID> { slushQueryProcess.union(slushLoopProcess).union(Set([ID.client])) }
    var hostOf: [ID: ID] { Self.hosts(slushLoopProcess.union(slushQueryProcess), node, hostMapping) }

    static func hosts(_ processes: Set<ID>, _ nodes: Set<ID>, _ mapping: Set<Set<ID>>) -> [ID: ID] {
        Dictionary(uniqueKeysWithValues: processes.map { pid in
            (pid, nodes.first(where: { host in mapping.contains { group in group.contains(host) && group.contains(pid) } })!)
        })
    }
    var finished: Set<Message> {
        Set(slushLoopProcess.map { pid in Message.second(Termination(type: .termination, pid: pid)) })
    }
    var envelopes: Set<Message> { message.filter { entry in entry.firstValue != nil } }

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
        pick = Dictionary(uniqueKeysWithValues: node.map { member in (member, noColor) })
        sampleSet = Dictionary(uniqueKeysWithValues: slushLoopProcess.map { pid in (pid, Set<ID>()) })
        loopVariant = Dictionary(uniqueKeysWithValues: slushLoopProcess.map { pid in (pid, 0) })
        locations = Dictionary(uniqueKeysWithValues: slushQueryProcess.union(slushLoopProcess).union(Set([ID.client])).map { pid in
            (pid, slushQueryProcess.contains(pid) ? Location.queryLoop
                : (slushLoopProcess.contains(pid) ? Location.requireColor : Location.clientLoop))
        })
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
        try require(locations[process]! == .queryLoop)
        locations[process] = message == finished ? Location.done : Location.wait
    }

    @TLAName("WaitForQueryMessageOrTermination") @Action mutating func wait(@In(\Self.slushQueryProcess) process: ID) throws {
        try require(locations[process]! == .wait)
        let requested = envelopes.contains { entry in entry.firstValue!.type == .query && entry.firstValue!.dst == process }
        try require(requested || message == finished)
        locations[process] = message == finished ? Location.queryLoop : Location.respond
    }

    @TLAName("RespondToQueryMessage") @Action mutating func respond(@In(\Self.slushQueryProcess) process: ID) throws {
        try require(locations[process]! == .respond)
        let request = try oneOf(envelopes.filter { entry in entry.firstValue!.type == .query && entry.firstValue!.dst == process })
        let msg = request.firstValue!
        let color = pick[hostOf[process]!]! == noColor ? msg.color : pick[hostOf[process]!]!
        pick[hostOf[process]!] = color
        message.remove(request)
        message.insert(Message.first(Exchange(type: .reply, src: process, dst: msg.src, color: color)))
        locations[process] = .queryLoop
    }

    @TLAName("RequireColorAssignment") @Action mutating func requireColor(@In(\Self.slushLoopProcess) process: ID) throws {
        try require(locations[process]! == .requireColor && pick[hostOf[process]!]! != noColor)
        locations[process] = .execute
    }

    @TLAName("ExecuteSlushLoop") @Action mutating func execute(@In(\Self.slushLoopProcess) process: ID) throws {
        try require(locations[process]! == .execute)
        locations[process] = loopVariant[process]! < slushIterationCount ? Location.sample : Location.terminate
    }

    @TLAName("QuerySampleSet") @Action mutating func sample(@In(\Self.slushLoopProcess) process: ID) throws {
        try require(locations[process]! == .sample)
        let others = slushQueryProcess.filter { other in hostOf[other]! != hostOf[process]! }
        let group = try oneOf(Set.all(subsetsOf: others).filter { candidate in candidate.count == sampleSetSize })
        sampleSet[process] = group
        message.formUnion(Set(group.map { destination in
            Message.first(Exchange(type: .query, src: process, dst: destination, color: pick[hostOf[process]!]!))
        }))
        locations[process] = .tally
    }

    @TLAName("TallyQueryReplies") @Action mutating func tally(@In(\Self.slushLoopProcess) process: ID) throws {
        try require(locations[process]! == .tally)
        let received = envelopes.filter { entry in entry.firstValue!.type == .reply
            && entry.firstValue!.dst == process && sampleSet[process]!.contains(entry.firstValue!.src) }
        let replies = Set(received.map { entry in entry.firstValue! })
        try require(sampleSet[process]!.allSatisfy { sender in replies.contains { reply in reply.src == sender } })
        if replies.filter({ reply in reply.color == .red }).count >= pickFlipThreshold {
            pick[hostOf[process]!] = .red
        } else if replies.filter({ reply in reply.color == .blue }).count >= pickFlipThreshold {
            pick[hostOf[process]!] = .blue
        }
        message = message.subtracting(received)
        sampleSet[process] = Set<ID>()
        loopVariant[process] = loopVariant[process]! + 1
        locations[process] = .execute
    }

    @TLAName("SlushLoopTermination") @Action mutating func terminate(@In(\Self.slushLoopProcess) process: ID) throws {
        try require(locations[process]! == .terminate)
        message.insert(Message.second(Termination(type: .termination, pid: process)))
        locations[process] = .done
    }

    @TLAName("ClientRequestLoop") @Action mutating func clientLoop() throws {
        try require(locations[.client]! == .clientLoop)
        locations[.client] = node.contains { member in pick[member]! == noColor } ? Location.assign : Location.done
    }

    @TLAName("AssignColorToNode") @Action mutating func assign() throws {
        try require(locations[.client]! == .assign)
        let member = try oneOf(node)
        let color = try oneOf(Self.colors)
        if pick[member]! == noColor { pick[member] = color }
        locations[.client] = .clientLoop
    }

    @TLAName("Terminating") @Action mutating func terminating() throws {
        try require(processes.allSatisfy { pid in locations[pid]! == .done })
    }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        Dictionary.all(from: node, to: Self.colors.union(Set([noColor]))).contains(pick)
            && message.allSatisfy { entry in
                finished.contains(entry) || (envelopes.contains(entry) && Self.colors.contains(entry.firstValue!.color)
                    && ((entry.firstValue!.type == .query && slushLoopProcess.contains(entry.firstValue!.src)
                        && slushQueryProcess.contains(entry.firstValue!.dst))
                        || (entry.firstValue!.type == .reply && slushQueryProcess.contains(entry.firstValue!.src)
                            && slushLoopProcess.contains(entry.firstValue!.dst))))
            }
    }
}

package enum SlushChecks {
    package typealias Run = SlushModel.Machine.ValidationScenario

    private static func threeNodes(_ name: String, iterations: Int, sampleSize: Int, threshold: Int) throws -> Run {
        try .run(name,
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
            try .run("SlushLarge",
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
