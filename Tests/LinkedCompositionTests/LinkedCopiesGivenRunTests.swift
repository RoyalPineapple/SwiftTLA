@testable import SwiftTLA
import Testing

/// T_LC_NNS on actors: each copy is given the holder's `svc` at its insert (`M_NNS(svc: \Self.$svc)`) and sends it
/// `ping` when rung, so copies on their own actors share one mailbox into `svc` and wait for room in it. Every run takes
/// every message: both copies answer, and `svc` hears both pings and says `pong` twice.
@Suite("Copies given a link run on actors", .timeLimit(.minutes(1)))
struct LinkedCopiesGivenRunTests {
    /// The holder: `add(_ id:)` inserts a copy given `svc` and rings it; `memberSaid` and `svcSaid` count what returns.
    struct Holder: _LinkedModel, Hashable {
        enum Input: Hashable, Sendable { case add(CopyID), ms(CopyID, Done), svc(Svc.Output) }
        private(set) var ms: [CopyID: Member<NNS>] = [:]
        private(set) var heard: Set<CopyID> = []
        private(set) var pongs = 0
        var _said: [CopiesSaid] = []

        func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
        static var _strong: Bool { false }
        static func _sends(_ turn: Never) -> LinkSlots {}
        static func _sends(_ input: Input) -> LinkSlots {
            switch input {
            case .add: LinkSlots([0, 1])
            case .ms, .svc: .none
            }
        }
        static func _port(_ said: CopiesSaid) -> Int {
            switch said {
            case .output: 0
            case .ms, .removed: 1
            }
        }
        mutating func _take(_ turn: Never) -> Bool {}
        mutating func _apply(_ input: Input) -> Bool {
            switch input {
            case .add(let id):
                guard ms[id] == nil else { return false }
                ms[id] = Member()
                _said.append(.ms(id, .ring))
            case .ms(let id, .done): heard.insert(id)
            case .svc(.pong): pongs += 1
            }
            return true
        }
    }

    @Test func copiesSendOnTheLinkTheirHolderGaveThem() async {
        let ids = [CopyID(model: "M_NNS", number: 1), CopyID(model: "M_NNS", number: 2)]
        for _ in 0..<300 {
            let system = LinkSystem()
            let holder = LinkedActor(Holder(), name: "top", system: system)
            let service = LinkedActor(Svc(), name: "svc", system: system)
            let app = LinkChannel<Holder.Input>(capacity: ids.count, in: system)
            var woken = LinkWoken()
            for id in ids { app.commit(.add(id), into: &woken) }
            let svcInbox = LinkChannel<Svc.Input>(capacity: 1, in: system)
            let svcOutbox = LinkChannel<Holder.Input>(capacity: 1, in: system)
            let away = LinkChannel<CopiesSaid>(capacity: 4, in: system)
            let inner = LinkChannel<MemberSaid>(capacity: 4, in: system)
            let copies = LinkCopies<Holder>(
                port: 1, role: "ms", capacity: 1, in: system, held: { $0.ms },
                carries: { said in
                    switch said {
                    case .ms(let id, let input): .send(id, input)
                    case .removed(let id): .remove(id)
                    case .output: preconditionFailure("An output is not on the copies link.")
                    }
                },
                delivers: { id, said in
                    guard case .output(let done) = said else { preconditionFailure("M_NNS says only its outputs to its holder.") }
                    return .ms(id, done)
                },
                // Each copy's link 1 is the holder's `svc`; it has no inner bell (link 2).
                given: { _ in
                    LinkCopyGiven(ports: [
                        LinkPort(svcInbox) { said in
                            guard case .svc(let input) = said else { preconditionFailure("Only a ping goes to svc.") }
                            return input
                        },
                        LinkPort(inner) { $0 }
                    ])
                })
            await holder.connect(inboxes: [LinkInbox(app), LinkInbox(svcOutbox)],
                                 ports: [LinkPort(away) { $0 }, .copies(in: system)], copies: [copies])
            await service.connect(inboxes: [LinkInbox(svcInbox)], ports: [LinkPort(svcOutbox) { said in
                guard case .output(let pong) = said else { preconditionFailure("No one awaits svc here.") }
                return .svc(pong)
            }])
            holder.start()
            service.start()
            do throws(LinkStop) {
                try await system.settle()
            } catch {
                Issue.record("The run stopped: \(error)")
                return
            }
            let end = await holder.model
            #expect(end.heard == Set(ids))
            #expect(end.pongs == 2)
            #expect(await service.model.pinged)
        }
    }
}
