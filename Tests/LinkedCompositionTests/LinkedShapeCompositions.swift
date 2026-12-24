@testable import SwiftTLA

// Each shape's wiring, as the macro will write it from the holders' `@Linked` members and requirements: member 0 is
// the top model, and each port of a model says which mailbox that link leads to and what message the receiver takes.
// Built the way the shape generator builds the shapes' Swift: a top (T_L1's holder, WL_L1's wrapper around a linked
// holder, or AW's awaiter), Svc beside the member when the member has a link, the member, and its linked Bell.

/// A port's route for a case the port never carries (`_port` sends only its own cases there).
func notOnThisPort() -> Never { preconditionFailure("A model said something on a port that does not carry it.") }

/// A link the model has no use for in this variant (it never sends there: its `_sends` is 0 on it).
func unusedPort<Said>() -> LinkedPort<Said> {
    LinkedPort(box: nil) { _ in preconditionFailure("A model said something on a link it does not have.") }
}

enum LinkedShapes {
    /// The member variants, by the shape name's last three letters.
    static let variants: [String: any MemberShape.Type] = [
        "NNN": NNN.self, "NNS": NNS.self, "NON": NON.self, "NOS": NOS.self, "NLN": NLN.self, "NLS": NLS.self,
        "PNN": PNN.self, "PNS": PNS.self, "PNA": PNA.self, "PON": PON.self, "POS": POS.self, "POA": POA.self,
        "PLN": PLN.self, "PLS": PLS.self, "PLA": PLA.self,
    ]

    static func composition(_ name: String) -> LinkedComposition {
        guard let shape = variants[String(name.suffix(3))] else { preconditionFailure("No member for \(name).") }
        switch name.dropLast(4) {
        case "T_L1": return top(shape)
        case "WL_L1": return wrapped(shape)
        case "AW": return awaited(shape)
        default: preconditionFailure("No wiring for \(name).")
        }
    }

    /// T_L1_xyz: the one-member holder at the top.
    static func top<Shape: MemberShape>(_ shape: Shape.Type) -> LinkedComposition {
        var composition = LinkedComposition(Holder<Shape>(), inputs: [.ring], ports: holderPorts(
            own: .leaves, member: memberNumber(Shape.self, after: 1)))
        linkMember(Shape.self, into: &composition, heldBy: 0, holderSvc: HolderInput.svc,
                   output: { LinkedMessage(to: 0, HolderInput.m($0)) }, answer: nil, route: 0)
        return composition
    }

    /// WL_L1_xyz: the wrapper at the top holds the linked one-member holder `p` (1).
    static func wrapped<Shape: MemberShape>(_ shape: Shape.Type) -> LinkedComposition {
        var composition = LinkedComposition(Wrapper(), inputs: [.ring], ports: [
            .to(.inbox(of: 1)) { LinkedMessage(to: 1, $0) }
        ])
        composition.link(Holder<Shape>(), role: "p", heldBy: 0, outputsHandler: "parentSaid", ports: holderPorts(
            own: .to(.outbox(of: 1)) { said in
                guard case .output(let heard) = said else { notOnThisPort() }
                return LinkedMessage(to: 0, Wrapper.Input.p(heard))
            }, member: memberNumber(Shape.self, after: 2)))
        linkMember(Shape.self, into: &composition, heldBy: 1, holderSvc: HolderInput.svc,
                   output: { LinkedMessage(to: 1, HolderInput.m($0)) }, answer: nil, route: 0)
        return composition
    }

    /// AW_xyz: the awaiter's process awaits `m.ask()`; m's answer leaves by m's outbox, to the top.
    static func awaited<Shape: MemberShape>(_ shape: Shape.Type) -> LinkedComposition {
        let m = memberNumber(Shape.self, after: 1)
        var composition = LinkedComposition(Awaiter(), inputs: [], ports: [
            .to(.inbox(of: m)) { LinkedMessage(to: m, $0) }
        ])
        linkMember(Asking<Shape>.self, into: &composition, heldBy: 0, holderSvc: Awaiter.Input.svc,
                   output: { LinkedMessage(to: 0, Awaiter.Input.m($0)) },
                   answer: { LinkedMessage(to: 0, Awaiter.Input.mAnsweredAsk($0, $1)) }, route: 1)
        return composition
    }

    /// The member's number when the members are added from `first`: Svc comes first when the member has a link.
    static func memberNumber<Shape: MemberShape>(_ shape: Shape.Type, after first: Int) -> Int {
        Shape.svc == .none ? first : first + 1
    }

    /// The one-member holder's ports: its outputs (out of the system, or to its own outbox when it is linked), and its
    /// sends to `member`'s inbox.
    static func holderPorts(own outbox: LinkedPort<HolderSaid>, member: Int) -> [LinkedPort<HolderSaid>] {
        [outbox, .to(.inbox(of: member)) { said in
            guard case .member(let input) = said else { notOnThisPort() }
            return LinkedMessage(to: member, input)
        }]
    }

    /// A request with the system's call route written into its caller.
    static func routed(_ input: Svc.Input, route: Int) -> Svc.Input {
        guard case .ask(var caller) = input else { return input }
        caller.route = route
        return .ask(caller)
    }

    /// Adds Svc (when the member has a link), the member `m`, and its linked Bell `inner` (when it has one), held by
    /// `holder`. `output` and `answer` route what m's outbox carries to its holder. `route` is the export's number of
    /// m's own call route (its `try await svc.ask()`): 1 when the top's process awaits m first (AW), else 0.
    static func linkMember<Shape: MemberShape, HolderSvc: Hashable>(
        _ shape: Shape.Type, into composition: inout LinkedComposition, heldBy holder: Int,
        holderSvc: @escaping (Svc.Output) -> HolderSvc, output: @escaping (Done) -> LinkedMessage,
        answer: ((Caller, Bool) -> LinkedMessage)?, route: Int
    ) {
        let first = composition.members.count
        let m = memberNumber(Shape.self, after: first)
        if Shape.svc != .none {
            composition.link(Svc(), role: "svc", heldBy: holder, outputsHandler: "svcSaid", ports: [
                .to(.outbox(of: first)) { said in
                    switch said {
                    case .output(let pong): return LinkedMessage(to: holder, holderSvc(pong))
                    case .answerAsk(let caller, let result):
                        // The answer goes to its caller, m, not to Svc's holder.
                        guard Shape.svc == .await, caller.route == route else { notOnThisPort() }
                        return LinkedMessage(to: m, MemberInput.svcAnsweredAsk(caller, result))
                    }
                }
            ])
        }
        let svcPort: LinkedPort<MemberSaid> = Shape.svc == .none ? unusedPort() : .to(.inbox(of: first)) { said in
            guard case .svc(let input) = said else { notOnThisPort() }
            return LinkedMessage(to: first, routed(input, route: route))
        }
        let innerPort: LinkedPort<MemberSaid> = Shape.inner != .linked ? unusedPort() : .to(.inbox(of: m + 1)) { said in
            guard case .inner(let input) = said else { notOnThisPort() }
            return LinkedMessage(to: m + 1, input)
        }
        composition.link(Member<Shape>(), role: "m", heldBy: holder, outputsHandler: "memberSaid", ports: [
            .to(.outbox(of: m)) { said in
                switch said {
                case .output(let done): return output(done)
                case .answerAsk(let caller, let result):
                    guard let answer else { notOnThisPort() }
                    return answer(caller, result)
                case .svc, .inner: notOnThisPort()
                }
            },
            svcPort, innerPort,
        ])
        if Shape.inner == .linked {
            composition.link(Bell(), role: "inner", heldBy: m, outputsHandler: "innerSaid", ports: [
                .to(.outbox(of: m + 1)) { LinkedMessage(to: m, MemberInput.inner($0)) }
            ])
        }
    }
}
