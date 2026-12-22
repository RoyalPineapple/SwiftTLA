// Nodes sample their peers and change color when enough replies agree.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SlushProtocol/Slush.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Slush") @TLAModel
package struct SlushModel {
    package enum ID: CaseIterable {
        case n1, n2, n3, n4, l1, l2, l3, l4, q1, q2, q3, q4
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

    static let colors = Set([Color.red, Color.blue])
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

    /// Answers queries until every loop process has sent its termination message.
    @TLAName("SlushQuery") @Process
    private static func slushQuery(@In(\Self.slushQueryProcess) id: ID) async throws {
        while try await queryLoop(id) {
            if try await wait(id) {
                try await respond(id)
            }
        }
    }

    /// Waits for a color, runs the sampling rounds and then announces its termination.
    @TLAName("SlushLoop") @Process
    private static func slushLoop(@In(\Self.slushLoopProcess) id: ID) async throws {
        try await requireColor(id)
        while try await execute(id) {
            try await sample(id)
            try await tally(id)
        }
        try await terminate(id)
    }

    /// Colors nodes until every node has a color.
    @TLAName("ClientRequest") @Process
    private static func clientRequest() async throws {
        while try await clientLoop() {
            try await assign()
        }
    }

    @TLAName("QueryReplyLoop") @Unfair @Step private func queryLoop(_ id: ID) -> Bool {
        message != finished
    }

    /// Waits for a query or termination. Returns whether to respond: on termination it goes back to the loop test.
    @TLAName("WaitForQueryMessageOrTermination") @Unfair @Step private func wait(_ id: ID) throws -> Bool {
        let requested = message.contains { entry in
            if case .query(_, let dst, _) = entry { dst == id } else { false }
        }
        try #when(requested || message == finished)
        return message != finished
    }

    @TLAName("RespondToQueryMessage") @Unfair @Step private mutating func respond(_ id: ID) throws {
        let request = try #oneOf(message.filter { entry in
            if case .query(_, let dst, _) = entry { dst == id } else { false }
        })
        // `request` is a query, so the `default` arms below are never taken.
        let requester = switch request {
        case .query(let src, _, _): src
        default: id
        }
        let requestedColor = switch request {
        case .query(_, _, let color): color
        default: noColor
        }
        let host = hostOf[id]
        let color = pick[host] == noColor ? requestedColor : pick[host]
        pick[host] = color
        message.remove(request)
        message.insert(Message.reply(src: id, dst: requester, color: color))
    }

    @TLAName("RequireColorAssignment") @Unfair @Step private func requireColor(_ id: ID) throws {
        try #when(pick[hostOf[id]] != noColor)
    }

    @TLAName("ExecuteSlushLoop") @Unfair @Step private func execute(_ id: ID) -> Bool {
        loopVariant[id] < slushIterationCount
    }

    @TLAName("QuerySampleSet") @Unfair @Step private mutating func sample(_ id: ID) throws {
        let hosts = hostOf
        let host = hosts[id]
        let others = slushQueryProcess.filter { other in hosts[other] != host }
        let group = try #oneOf(Set.all(subsetsOf: others).filter { candidate in candidate.count == sampleSetSize })
        sampleSet[id] = group
        let color = pick[host]
        message.formUnion(Set(group.map { destination in
            Message.query(src: id, dst: destination, color: color)
        }))
    }

    @TLAName("TallyQueryReplies") @Unfair @Step private mutating func tally(_ id: ID) throws {
        let sample = sampleSet[id]
        let received = message.filter { entry in
            if case .reply(let src, let dst, _) = entry { dst == id && sample.contains(src) } else { false }
        }
        try #when(sample.allSatisfy { sender in
            received.contains { entry in
                if case .reply(let src, _, _) = entry { src == sender } else { false }
            }
        })
        let host = hostOf[id]
        let redReplies = received.filter { entry in
            if case .reply(_, _, let color) = entry { color == .red } else { false }
        }
        let blueReplies = received.filter { entry in
            if case .reply(_, _, let color) = entry { color == .blue } else { false }
        }
        if redReplies.count >= pickFlipThreshold {
            pick[host] = .red
        } else if blueReplies.count >= pickFlipThreshold {
            pick[host] = .blue
        }
        message = message.subtracting(received)
        sampleSet[id] = Set<ID>()
        loopVariant[id] += 1
    }

    @TLAName("SlushLoopTermination") @Unfair @Step private mutating func terminate(_ id: ID) {
        message.insert(Message.termination(pid: id))
    }

    @TLAName("ClientRequestLoop") @Unfair @Step private func clientLoop() -> Bool {
        node.contains { member in pick[member] == noColor }
    }

    @TLAName("AssignColorToNode") @Unfair @Step private mutating func assign() throws {
        let member = try #oneOf(node)
        let color = try #oneOf(Self.colors)
        if pick[member] == noColor { pick[member] = color }
    }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        Set(pick.keys) == node && pick.values.allSatisfy { $0 == noColor || Self.colors.contains($0) }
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
