// Nodes sample their peers and change color when enough replies agree.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SlushProtocol/Slush.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum SlushModel {
    package enum ID: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case n1, n2, n3, n4, l1, l2, l3, l4, q1, q2, q3, q4
        case client = "ClientRequest"
        package var tlaValue: TLAValue {
            switch self {
            case .client: .string(rawValue)
            case .n1, .n2, .n3, .n4, .l1, .l2, .l3, .l4, .q1, .q2, .q3, .q4: .constant(rawValue)
            }
        }
    }

    package enum Color: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case red = "Red", blue = "Blue", none = "NoColor"
        package static var defaultValue: Self { .none }
        package var tlaValue: TLAValue {
            switch self {
            case .red, .blue: .string(rawValue)
            case .none: .constant(rawValue)
            }
        }
    }

    package enum MissingMessage: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case none = "NoMessage"
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum MessageKind: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case query = "QueryMessageType", reply = "QueryReplyMessageType", termination = "TerminationMessageType"
        package var tlaValue: TLAValue { .string(rawValue) }
    }

    package struct Exchange: Hashable, Sendable, FormalCollectionElement {
        package let type: MessageKind
        package let src: ID
        package let dst: ID
        package let color: Color
    }

    package struct Termination: Hashable, Sendable, FormalCollectionElement {
        package let type: MessageKind
        package let pid: ID
    }

    package typealias Message = OneOf<Exchange, Termination>

    package struct Configuration {
        @TLAName("SlushIterationCount") package let slushIterationCount: Int
        @TLAName("SampleSetSize") package let sampleSetSize: Int
        @TLAName("PickFlipThreshold") package let pickFlipThreshold: Int
        @TLAName("Node") @TLADomain(Subsets(of: FormalSet<ID>([.n1, .n2, .n3, .n4]))) package let node: FormalSet<ID>
        @TLAName("SlushLoopProcess") @TLADomain(Subsets(of: FormalSet<ID>([.l1, .l2, .l3, .l4]))) package let slushLoopProcess: FormalSet<ID>
        @TLAName("SlushQueryProcess") @TLADomain(Subsets(of: FormalSet<ID>([.q1, .q2, .q3, .q4]))) package let slushQueryProcess: FormalSet<ID>
        @TLAName("HostMapping")
        @TLADomain(FormalSet<FormalSet<FormalSet<ID>>>([
            FormalSet<FormalSet<ID>>([[ID.n1, ID.l1, ID.q1], [ID.n2, ID.l2, ID.q2], [ID.n3, ID.l3, ID.q3]]),
            FormalSet<FormalSet<ID>>([[ID.n1, ID.l1, ID.q1], [ID.n2, ID.l2, ID.q2], [ID.n3, ID.l3, ID.q3], [ID.n4, ID.l4, ID.q4]])
        ]))
        package let hostMapping: FormalSet<FormalSet<ID>>
        @TLAName("NoColor") @TLADomain(FormalSet<Color>([.none])) package let noColor: Color
        @TLAName("NoMessage") @TLADomain(FormalSet<MissingMessage>([.none])) package let noMessage: MissingMessage
    }

    package struct State {
        package var pick: FormalDictionary<ID, Color>
        package var message: FormalSet<Message> = FormalSet<Message>()
    }

    package enum Action: Hashable, Sendable {
        @TLAName("QueryReplyLoop") case queryLoop(process: ID)
        @TLAName("WaitForQueryMessageOrTermination") case wait(process: ID)
        @TLAName("RespondToQueryMessage") case respond(process: ID)
        @TLAName("RequireColorAssignment") case requireColor(process: ID)
        @TLAName("ExecuteSlushLoop") case execute(process: ID)
        @TLAName("QuerySampleSet") case sample(process: ID)
        @TLAName("TallyQueryReplies") case tally(process: ID)
        @TLAName("SlushLoopTermination") case terminate(process: ID)
        @TLAName("ClientRequestLoop") case clientLoop
        @TLAName("AssignColorToNode") case assign
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Slush") { (scope: SpecificationScope, config: Configuration.Fields) in
            let slushIterationCount = config.slushIterationCount
            let sampleSetSize = config.sampleSetSize
            let pickFlipThreshold = config.pickFlipThreshold
            let members = config.node
            let loopProcesses = config.slushLoopProcess
            let queryProcesses = config.slushQueryProcess
            let hostGroups = config.hostMapping
            let noColorValue = config.noColor
            Assume(members.count == loopProcesses.count && members.count == queryProcesses.count)
            Assume(slushIterationCount >= 0 && sampleSetSize >= 0 && pickFlipThreshold >= 0)
            let HostMappingType = members.count == hostGroups.count && hostGroups.allSatisfy { group in
                group.count == 3 && group.contains { member in members.contains(member) }
                    && group.contains { member in loopProcesses.contains(member) }
                    && group.contains { member in queryProcesses.contains(member) }
            }
            Assume(HostMappingType)
            let hostOf = FormalDictionary<ID, ID>.mapping(over: loopProcesses.union(queryProcesses)) { pid in
                Select(from: members) { node in hostGroups.contains { group in group.contains(node) && group.contains(pid) } }
            }
            let colors = SetExpr<Color>.literal(.red, .blue)
            let finished = loopProcesses.mapping { pid in
                Message.second(Termination.expression(type: MessageKind.termination, pid: pid))
            }

            let state = State.initially(in: scope,
                pick: .value(FormalDictionary<ID, Color>.mapping(over: members) { _ in noColorValue }))
            Algorithm("Slush") {

                let envelopes = state.message.filter { m in m.recordFields == Set<String>(["type", "src", "dst", "color"]) }

                Each(queryProcesses) { pid in
                    let requests = envelopes.filter { m in m.assuming(Exchange.self).type == MessageKind.query && m.assuming(Exchange.self).dst == pid }
                    Do(Action.Label.queryLoop) {
                        If(state.message == finished) { Stop() } else: { Goto(Action.Label.wait) }
                    }
                    Do(Action.Label.wait) {
                        Guard(!requests.isEmpty || state.message == finished)
                        If(state.message == finished) { Goto(Action.Label.queryLoop) } else: { Goto(Action.Label.respond) }
                    }
                    Do(Action.Label.respond) {
                        With(requests) { envelope in
                            let msg = envelope.assuming(Exchange.self)
                            Let(If(state.pick[hostOf[pid]] == noColorValue, then: msg.color, else: state.pick[hostOf[pid]])) { color in
                                state.pick[hostOf[pid]].set(color)
                                // A step assigns `message` once, as a PlusCal label does.
                                state.message.set(state.message.removing(envelope).inserting(
                                    Message.first(Exchange.expression(type: MessageKind.reply, src: pid, dst: msg.src, color: color))))
                            }
                        }
                        Goto(Action.Label.queryLoop)
                    }
                }

                Each(loopProcesses) { pid, process in
                    let sampleSet = process.localVar(initial: FormalSet<ID>())
                    let loopVariant = process.localVar(initial: 0)
                    let replyEnvelopes = envelopes.filter { m in
                        m.assuming(Exchange.self).type == MessageKind.reply && m.assuming(Exchange.self).dst == pid && sampleSet.contains(m.assuming(Exchange.self).src)
                    }
                    Do(Action.Label.requireColor) {
                        Guard(state.pick[hostOf[pid]] != noColorValue)
                    }
                    Do(Action.Label.execute) {
                        If(loopVariant < slushIterationCount) { Goto(Action.Label.sample) } else: { Goto(Action.Label.terminate) }
                    }
                    Do(Action.Label.sample) {
                        let others = queryProcesses.filter { other in hostOf[other] != hostOf[pid] }
                        With(Subsets(of: others).filter { group in group.count == sampleSetSize }) { group in
                            sampleSet.set(group)
                            state.message.formUnion(group.mapping { dst in
                                Message.first(Exchange.expression(type: MessageKind.query, src: pid, dst: dst, color: state.pick[hostOf[pid]]))
                            })
                        }
                    }
                    Do(Action.Label.tally) {
                        Let(replyEnvelopes) { received in
                            let replies = received.mapping { m in m.assuming(Exchange.self) }
                            Guard(sampleSet.allSatisfy { src in replies.contains { m in m.src == src } })
                            If(replies.filter { m in m.color == Color.red }.count >= pickFlipThreshold) {
                                state.pick[hostOf[pid]].set(Color.red)
                            }.ElseIf(replies.filter { m in m.color == Color.blue }.count >= pickFlipThreshold) {
                                state.pick[hostOf[pid]].set(Color.blue)
                            }
                            state.message.set(state.message.subtracting(received))
                        }
                        sampleSet.set(FormalSet<ID>())
                        loopVariant += 1
                        Goto(Action.Label.execute)
                    }
                    Do(Action.Label.terminate) {
                        state.message.insert(Message.second(Termination.expression(type: MessageKind.termination, pid: pid)))
                        Stop()
                    }
                }

                Process(id: ID.client) {
                    Do(Action.Label.clientLoop) {
                        If(members.contains { node in state.pick[node] == noColorValue }) { Goto(Action.Label.assign) } else: { Stop() }
                    }
                    Do(Action.Label.assign) {
                        With(members, colors) { node, color in
                            If(state.pick[node] == noColorValue) { state.pick[node].set(color) }
                        }
                        Goto(Action.Label.clientLoop)
                    }
                }

                Invariant("TypeInvariant") {
                    Functions(from: members, to: colors.inserting(noColorValue)).contains(state.pick)
                    state.message.allSatisfy { m in
                        finished.contains(m) || (envelopes.contains(m) && colors.contains(m.assuming(Exchange.self).color) &&
                            ((m.assuming(Exchange.self).type == MessageKind.query && loopProcesses.contains(m.assuming(Exchange.self).src) && queryProcesses.contains(m.assuming(Exchange.self).dst)) ||
                             (m.assuming(Exchange.self).type == MessageKind.reply && queryProcesses.contains(m.assuming(Exchange.self).src) && loopProcesses.contains(m.assuming(Exchange.self).dst))))
                    }
                }
            }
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
