@testable import SwiftTLA

// Each shape's wiring, as the macro will write it from the holders' `@Linked` members and requirements: member 0 is
// the top model, and each port of a model says which mailbox that link leads to and what message the receiver takes.
// Built the way the shape generator builds the shapes' Swift: a top (T_L1's holder, WL_L1's wrapper around a linked
// holder), Svc beside the member when the member has a link, the member, and its linked Bell. One
// wiring makes both the composer's composition and the actors' running system (`ShapeSystem`).

/// A port's route for a case the port never carries (`_port` sends only its own cases there).
func notOnThisPort() -> Never { preconditionFailure("A model said something on a port that does not carry it.") }

/// A link the model has no use for in this variant (it never sends there: its `_sends` is 0 on it).
func unusedPort<Said>() -> ShapePort<Said> { .unused }

enum LinkedShapes {
    /// The member variants, by the shape name's last three letters.
    static let variants: [String: any MemberShape.Type] = [
        "NNN": NNN.self, "NNS": NNS.self, "NON": NON.self, "NOS": NOS.self, "NLN": NLN.self, "NLS": NLS.self,
        "PNN": PNN.self, "PNS": PNS.self, "PNA": PNA.self, "PON": PON.self, "POS": POS.self, "POA": POA.self,
        "PLN": PLN.self, "PLS": PLS.self, "PLA": PLA.self,
    ]

    static func composition(_ name: String) -> LinkedComposition { system(name).composition }

    static func system(_ name: String) -> ShapeSystem {
        guard let shape = variants[String(name.suffix(3))] else { preconditionFailure("No member for \(name).") }
        switch name.dropLast(4) {
        case "T_L1": return top(shape)
        case "WL_L1": return wrapped(shape)
        case "WO_L1": return owned(shape)
        default: preconditionFailure("No wiring for \(name).")
        }
    }

    /// T_L1_xyz: the one-member holder at the top.
    static func top<Shape: MemberShape>(_ shape: Shape.Type) -> ShapeSystem {
        var composition = ShapeSystem(Holder<Shape>(), inputs: [.ring], ports: holderPorts(
            own: .leaves, member: memberNumber(Shape.self, after: 1)))
        linkMember(Shape.self, into: &composition, heldBy: 0, holderSvc: HolderInput.svc,
                   output: { Routed(to: 0, HolderInput.m($0)) })
        return composition
    }

    /// WL_L1_xyz: the wrapper at the top holds the linked one-member holder `p` (1).
    static func wrapped<Shape: MemberShape>(_ shape: Shape.Type) -> ShapeSystem {
        var composition = ShapeSystem(Wrapper(), inputs: [.ring], ports: [
            .to(.inbox(of: 1)) { Routed(to: 1, $0) }
        ])
        composition.link(Holder<Shape>(), role: "p", heldBy: 0, outputsHandler: "parentSaid", ports: holderPorts(
            own: .to(.outbox(of: 1)) { said in
                guard case .output(let heard) = said else { notOnThisPort() }
                return Routed(to: 0, Wrapper.Input.p(heard))
            }, member: memberNumber(Shape.self, after: 2)))
        linkMember(Shape.self, into: &composition, heldBy: 1, holderSvc: HolderInput.svc,
                   output: { Routed(to: 1, HolderInput.m($0)) })
        return composition
    }

    /// WO_L1_xyz: the wrapper at the top owns the one-member holder `p`, so p's links are the top's, declared in p:
    /// their names and records sit inside p's (`p_m_receive`, `p.m`).
    static func owned<Shape: MemberShape>(_ shape: Shape.Type) -> ShapeSystem {
        var composition = ShapeSystem(OwnedWrapper<Shape>(), inputs: [.ring], ports: holderPorts(
            own: .leaves, member: memberNumber(Shape.self, after: 1)))
        linkMember(Shape.self, into: &composition, heldBy: 0, within: ["p"], holderSvc: HolderInput.svc,
                   output: { Routed(to: 0, HolderInput.m($0)) })
        return composition
    }

    /// The member's number when the members are added from `first`: Svc comes first when the member has a link.
    static func memberNumber<Shape: MemberShape>(_ shape: Shape.Type, after first: Int) -> Int {
        Shape.svc == .none ? first : first + 1
    }

    /// The one-member holder's ports: its outputs (out of the system, or to its own outbox when it is linked), and its
    /// sends to `member`'s inbox.
    static func holderPorts(own outbox: ShapePort<HolderSaid>, member: Int) -> [ShapePort<HolderSaid>] {
        [outbox, .to(.inbox(of: member)) { said in
            guard case .member(let input) = said else { notOnThisPort() }
            return Routed(to: member, input)
        }]
    }

    /// A request with the system's call route written into its caller.
    static func routed(_ input: Svc.Input, route: Int) -> Svc.Input {
        guard case .ask(var caller) = input else { return input }
        caller.route = route
        return .ask(caller)
    }

    /// Adds Svc (when the member has a link), the member `m`, and its linked Bell `inner` (when it has one), held by
    /// `holder`.
    static func linkMember<Shape: MemberShape, HolderSvc: Hashable & Sendable>(
        _ shape: Shape.Type, into composition: inout ShapeSystem, heldBy holder: Int, within: [String] = [],
        holderSvc: @escaping @Sendable (Svc.Output) -> HolderSvc, output: @escaping @Sendable (Done) -> Routed
    ) {
        let first = composition.members.count
        let m = memberNumber(Shape.self, after: first)
        if Shape.svc != .none {
            composition.link(Svc(), role: "svc", heldBy: holder, within: within, outputsHandler: "svcSaid", ports: [
                .to(.outbox(of: first)) { said in
                    switch said {
                    case .output(let pong): return Routed(to: holder, holderSvc(pong))
                    case .answerAsk(let caller, let result):
                        // The answer goes to its caller, m, not to Svc's holder.
                        guard Shape.svc == .await, caller.route == 0 else { notOnThisPort() }
                        return Routed(to: m, MemberInput.svcAnsweredAsk(caller, result))
                    }
                }
            ])
        }
        let svcPort: ShapePort<MemberSaid> = Shape.svc == .none ? unusedPort() : .to(.inbox(of: first)) { said in
            guard case .svc(let input) = said else { notOnThisPort() }
            return Routed(to: first, input)
        }
        let innerPort: ShapePort<MemberSaid> = Shape.inner != .linked ? unusedPort() : .to(.inbox(of: m + 1)) { said in
            guard case .inner(let input) = said else { notOnThisPort() }
            return Routed(to: m + 1, input)
        }
        composition.link(Member<Shape>(), role: "m", heldBy: holder, within: within, outputsHandler: "memberSaid", ports: [
            .to(.outbox(of: m)) { said in
                guard case .output(let done) = said else { notOnThisPort() }
                return output(done)
            },
            svcPort, innerPort,
        ])
        if Shape.inner == .linked {
            composition.link(Bell(), role: "inner", heldBy: m, outputsHandler: "innerSaid", ports: [
                .to(.outbox(of: m + 1)) { Routed(to: m, MemberInput.inner($0)) }
            ])
        }
    }
}

extension LinkedShapes {
    /// Two callers of one service: the one-member holder at the top holds Svc (1) and two M_PNA members, `a` (2) and
    /// `b` (3), each awaiting `svc.ask()` on its own call route (0 and 1). Svc's outbox, of `capacity`, carries each
    /// answer back to the caller its route names, so with room for two it holds answers for two receivers at once.
    /// The top's `ring` goes to `a`; both members' outputs go to the top. Not a TLC shape: the composer is the
    /// reference here.
    static func twoCallers(capacity: Int) -> ShapeSystem {
        var system = ShapeSystem(Holder<PNA>(), inputs: [.ring], ports: holderPorts(own: .leaves, member: 2))
        system.link(Svc(), role: "svc", heldBy: 0, capacity: capacity, outputsHandler: "svcSaid", ports: [
            .to(.outbox(of: 1)) { said in
                switch said {
                case .output(let pong): return Routed(to: 0, HolderInput.svc(pong))
                case .answerAsk(let caller, let result):
                    return Routed(to: caller.route == 0 ? 2 : 3, MemberInput.svcAnsweredAsk(caller, result))
                }
            }
        ])
        for (route, role) in ["a", "b"].enumerated() {
            system.link(Member<PNA>(), role: role, heldBy: 0, capacity: capacity, outputsHandler: "memberSaid", ports: [
                .to(.outbox(of: 2 + route)) { said in
                    guard case .output(let done) = said else { notOnThisPort() }
                    return Routed(to: 0, HolderInput.m(done))
                },
                .to(.inbox(of: 1)) { said in
                    guard case .svc(let input) = said else { notOnThisPort() }
                    return Routed(to: 1, routed(input, route: route))
                },
                unusedPort(),
            ])
        }
        return system
    }
}
