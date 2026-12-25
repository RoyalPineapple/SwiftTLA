/// A holder of linked members running in an app: one actor for each model, wired from the links the model declares
/// (`_compose`), as the checker's composer wires the same links. Each member has an inbox, which carries what its holder
/// and the models given its link send it and the requests they await (`LinkIncoming`), and an outbox, which carries its
/// outputs to its holder and its answers to its callers (`LinkOutgoing`). A holder's copies run as `LinkCopies` runs
/// them, each copy given the links its holder gives it.
///
/// The links are read through `_LinkWiring`, the composer's reading of `_compose`, so the app and the check read one
/// declaration. A model whose links the app can't wire yet (an owned member with links of its own, a copy that holds
/// members) is not started: `start` returns nil and names it.
struct LinkedApp<Top: _LinkedComposable>: Sendable {
    let system: LinkSystem
    let top: LinkedActor<Top>
    /// The app's inputs to the top model.
    let inputs: Mailbox<Top._Input>
    /// The top model's outputs, which leave the system.
    let outputs: Mailbox<Top._Said>
    /// Every model's actor, in the composer's numbering of members (the top is 0), with its name and its value now.
    let members: [LinkAppMember]
    /// Each member's inbox and outbox, for members 1 and up, in the composer's numbering of mailboxes.
    let boxes: [ObjectIdentifier]

    /// Wires `top` and every model it links, in `system`, with room for `inputCapacity` app inputs. Nil, with the
    /// roles it can't wire, when some link can't run in an app yet.
    static func wire(_ top: Top, name: String = "top", inputCapacity: Int = 16,
                     in system: LinkSystem) async -> Result<LinkedApp, LinkAppUnwired> {
        var build = LinkAppBuild(system: system)
        let inputs = Mailbox<Top._Input>(capacity: inputCapacity, in: system)
        let outputs = Mailbox<Top._Said>(capacity: 4096, in: system)
        let actor = build.add(top, name: name, given: [:], inboxes: [LinkInbox(inputs)],
                              outbox: LinkPort(outputs) { $0 }, requests: [])
        guard build.unwired.isEmpty else { return .failure(LinkAppUnwired(roles: build.unwired)) }
        for connect in build.connects { await connect() }
        return .success(LinkedApp(system: system, top: actor, inputs: inputs, outputs: outputs,
                                  members: build.members, boxes: build.boxes))
    }

    /// Starts every actor.
    func start() { for member in members { member.start() } }

    /// Puts an input for the top model, before the system starts or while it runs.
    func send(_ input: Top._Input) {
        var woken = LinkWoken()
        inputs.commit(input, into: &woken)
        for waker in woken.list { waker.wake() }
    }
}

/// The roles of the links the app can't wire yet.
struct LinkAppUnwired: Error, Equatable {
    let roles: [String]
}

/// One model running in an app.
struct LinkAppMember: Sendable {
    let name: String
    let start: @Sendable () -> Void
    let value: @Sendable () async -> any Sendable
}

/// A member a link reaches in a running app: its inbox, and its outbox, from which each caller takes its answers under
/// a number of its own (its holder's is 0).
struct LinkAppTarget: Sendable {
    /// `Mailbox<LinkIncoming<Member._Input>>`, which the sender's link knows the type of.
    let inbox: any Sendable
    let outbox: any LinkAppOutbox
    /// The next caller number on the outbox.
    let callers: LinkCounter

    /// The inbox, as a link to a `Member` reads it.
    func inbox<Member: _LinkedModel>(of _: Member.Type) -> Mailbox<LinkIncoming<Member._Input>> {
        guard let inbox = inbox as? Mailbox<LinkIncoming<Member._Input>> else {
            preconditionFailure("A link reaches a member of its own type.")
        }
        return inbox
    }

    /// A caller number of its own on the member's outbox.
    func caller() -> Int { callers.add(1) &+ 1 }
}

/// A member's outbox, as a caller takes its answers from it.
protocol LinkAppOutbox: Sendable {
    /// The answers for caller `number`, each made the caller's input by `take`.
    func answers<Input: Sendable>(
        as number: Int, _ take: @escaping @Sendable (TransitionEffectObservation, LinkedReturnAddress) -> Input
    ) -> LinkInbox<Input>
}

extension Mailbox: LinkAppOutbox {
    func answers<Input: Sendable>(
        as number: Int, _ take: @escaping @Sendable (TransitionEffectObservation, LinkedReturnAddress) -> Input
    ) -> LinkInbox<Input> {
        LinkInbox(self, as: number) { message in
            guard let outgoing = message as? any LinkAppAnswer, let (reply, address) = outgoing.answered else {
                preconditionFailure("A caller takes only answers from a member's outbox.")
            }
            return take(reply, address)
        }
    }
}

/// An outbox message that may be an answer.
protocol LinkAppAnswer {
    var answered: (TransitionEffectObservation, LinkedReturnAddress)? { get }
}

extension LinkOutgoing: LinkAppAnswer {
    var answered: (TransitionEffectObservation, LinkedReturnAddress)? {
        guard case .answer(let reply, let route) = self else { return nil }
        return (reply, route.address)
    }
}

/// The app being wired: its actors, in the composer's numbering, and how to connect each once all are made.
struct LinkAppBuild {
    let system: LinkSystem
    var members: [LinkAppMember] = []
    var boxes: [ObjectIdentifier] = []
    var connects: [@Sendable () async -> Void] = []
    var unwired: [String] = []

    init(system: LinkSystem) { self.system = system }

    /// Adds `model`'s actor, named `name`, and the members it links, after it. `given` are the members the links its
    /// holder gives it reach, by its label; `inboxes`, `outbox` and `requests` are its holder's side of its link.
    mutating func add<Model: _LinkedComposable>(
        _ model: Model, name: String, given: [String: LinkAppTarget], inboxes: [LinkInbox<Model._Input>],
        outbox: LinkPort<Model._Said>, requests: [LinkRequests<Model>]
    ) -> LinkedActor<Model> {
        var wiring = _LinkWiring<Model>()
        model._compose(&wiring)
        unwired += wiring.appUnwired
        let actor = LinkedActor(model, name: name, system: system)
        members.append(LinkAppMember(name: name, start: { actor.start() }, value: { await actor.model }))
        var taking = inboxes
        var ports = [outbox]
        var copies: [LinkCopies<Model>] = []
        var reached: [String: LinkAppTarget] = [:]
        for link in wiring.app {
            let wired = link.wire(&self, name, given, reached, ports.count)
            taking += wired.inboxes
            ports.append(wired.port)
            if let target = wired.target { reached[link.role] = target }
            if let family = wired.copies { copies.append(family) }
        }
        let inboxes = taking
        let links = ports
        let families = copies
        connects.append { await actor.connect(inboxes: inboxes, ports: links, copies: families, requests: requests) }
        return actor
    }
}

/// One link a model declares, as the app wires it (`_LinkWiring.app`).
struct LinkAppLink<Holder: _LinkedComposable> {
    struct Wired {
        let port: LinkPort<Holder._Said>
        /// What the holder takes on the link: the member's outbox, or the answers to what it awaits there.
        let inboxes: [LinkInbox<Holder._Input>]
        /// The member the link reaches, for the links the holder gives the members it declares after it.
        let target: LinkAppTarget?
        let copies: LinkCopies<Holder>?
    }

    let role: String
    /// For a link the holder's holder gives it: wires it to the member it reaches (a copy's links are wired so, as the
    /// copy starts).
    var givenWire: ((LinkAppTarget) -> (port: LinkPort<Holder._Said>, inboxes: [LinkInbox<Holder._Input>]))?
    /// Wires the link of the holder named `holder`: `given` are what the holder's own given links reach, `reached`
    /// what its earlier links reach, by role; `port` is the link's number among the holder's ports.
    let wire: (_ build: inout LinkAppBuild, _ holder: String, _ given: [String: LinkAppTarget],
               _ reached: [String: LinkAppTarget], _ port: Int) -> Wired

    init(role: String,
         wire: @escaping (_ build: inout LinkAppBuild, _ holder: String, _ given: [String: LinkAppTarget],
                          _ reached: [String: LinkAppTarget], _ port: Int) -> Wired) {
        self.role = role
        self.wire = wire
    }

    /// A link to a member the holder holds: the member's mailboxes, its actor and the members it links.
    static func member<Member: _LinkedComposable>(
        _ member: Member, role: String, capacity: Int, bindings: [String: String],
        delivers: @escaping @Sendable (Member._Output) -> Holder._Input,
        carries: @escaping @Sendable (Holder._Said) -> Member._Action?,
        asks: @escaping @Sendable (Holder._Said) -> (Member._Action, LinkedReturnAddress)?
    ) -> LinkAppLink {
        LinkAppLink(role: role) { build, holder, _, reached, _ in
            let system = build.system
            let inbox = Mailbox<LinkIncoming<Member._Input>>(capacity: capacity, in: system)
            let outbox = Mailbox<LinkOutgoing<Holder._Input>>(capacity: capacity, in: system) { $0.receiver }
            let name = holder == "top" ? role : "\(holder)_\(role)"
            var given: [String: LinkAppTarget] = [:]
            for (label, target) in bindings {
                guard let reached = reached[target] else {
                    build.unwired.append(role)
                    continue
                }
                given[label] = reached
            }
            build.boxes += [ObjectIdentifier(inbox), ObjectIdentifier(outbox)]
            _ = build.add(member, name: name, given: given, inboxes: [],
                          outbox: LinkPort(outbox) { said in
                              guard let output = Member._linkedOutput(said) else {
                                  preconditionFailure("A member's outbox carries only its outputs.")
                              }
                              return .output(delivers(output))
                          },
                          requests: [LinkRequests(inbox, answeringInto: outbox)])
            // The holder is caller 0 on the member's outbox: it takes the member's outputs and its own answers there.
            let taken = LinkInbox(outbox, as: 0) { outgoing -> Holder._Input in
                switch outgoing {
                case .output(let input): return input
                case .answer(let reply, let route):
                    guard let input = Holder._linkedAnswered(reply, to: route.address) else {
                        preconditionFailure("An answer goes only to a model that awaits it.")
                    }
                    return input
                }
            }
            let port = LinkPort(inbox) { said -> LinkIncoming<Member._Input> in
                if let (action, address) = asks(said) {
                    return .request(Member._linkedInput(action), LinkAnswerRoute(address: address, caller: 0))
                }
                guard let action = carries(said) else { preconditionFailure("A model says on a link only that link's messages.") }
                return .message(Member._linkedInput(action))
            }
            return Wired(port: port, inboxes: [taken], target: LinkAppTarget(inbox: inbox, outbox: outbox, callers: LinkCounter(0)),
                         copies: nil)
        }
    }

    /// A link the holder's own holder gives it: it sends into that member's inbox, and, if its process awaits there,
    /// takes its answers from that member's outbox under a caller number of its own.
    static func given<Member: _LinkedComposable>(
        to _: Member.Type, role: String,
        carries: @escaping @Sendable (Holder._Said) -> Member._Action?,
        asks: @escaping @Sendable (Holder._Said) -> (Member._Action, LinkedReturnAddress)?
    ) -> LinkAppLink {
        var link = LinkAppLink(role: role) { build, _, given, _, _ in
            guard let target = given[role] else {
                build.unwired.append(role)
                return Wired(port: LinkPort(Mailbox<Holder._Said>(capacity: 1, in: build.system)) { $0 }, inboxes: [],
                             target: nil, copies: nil)
            }
            let link = givenLink(to: Member.self, target, carries: carries, asks: asks)
            return Wired(port: link.port, inboxes: link.inboxes, target: target, copies: nil)
        }
        link.givenWire = { givenLink(to: Member.self, $0, carries: carries, asks: asks) }
        return link
    }

    /// The holder's copies link: each copy runs as `LinkCopies` runs it, from the step that inserts it, its links the
    /// ones its holder gives it, wired as it starts.
    static func copies<Copy: _LinkedComposable>(
        role: String, capacity: Int, bindings: [String: String],
        held: @escaping @Sendable (Holder) -> [MemberID<Copy>: Copy],
        delivers: @escaping @Sendable (MemberID<Copy>, Copy._Output) -> Holder._Input,
        carries: @escaping @Sendable (Holder._Said) -> LinkCopyCarry<MemberID<Copy>, Copy._Action>?
    ) -> LinkAppLink {
        LinkAppLink(role: role) { build, _, _, reached, port in
            var targets: [String: LinkAppTarget] = [:]
            for (label, target) in bindings {
                guard let reached = reached[target] else {
                    build.unwired.append(role)
                    continue
                }
                targets[label] = reached
            }
            let given = targets
            let family = LinkCopies<Holder>(
                port: port, role: role, capacity: capacity, in: build.system, held: held,
                carries: { said in
                    switch carries(said) {
                    case .send(let id, let action)?: return .send(id, Copy._linkedInput(action))
                    case .remove(let id)?: return .remove(id)
                    case nil: preconditionFailure("A model says on its copies link only sends to copies and removals.")
                    }
                },
                delivers: { id, said in
                    guard let output = Copy._linkedOutput(said) else {
                        preconditionFailure("A copy's outbox carries only its outputs.")
                    }
                    return delivers(id, output)
                },
                given: { _, copy in
                    var wiring = _LinkWiring<Copy>()
                    copy._compose(&wiring)
                    var links = LinkCopyGiven<Copy>()
                    for link in wiring.app {
                        guard let wire = link.givenWire, let target = given[link.role] else {
                            preconditionFailure("A copy in an app links only the members its holder gives it.")
                        }
                        let wired = wire(target)
                        links.ports.append(wired.port)
                        links.inboxes += wired.inboxes
                    }
                    return links
                })
            return Wired(port: .copies(in: build.system), inboxes: [], target: nil, copies: family)
        }
    }

    /// The port and the answers of a given link that reaches `target`.
    static func givenLink<Member: _LinkedComposable>(
        to _: Member.Type, _ target: LinkAppTarget,
        carries: @escaping @Sendable (Holder._Said) -> Member._Action?,
        asks: @escaping @Sendable (Holder._Said) -> (Member._Action, LinkedReturnAddress)?
    ) -> (port: LinkPort<Holder._Said>, inboxes: [LinkInbox<Holder._Input>]) {
        let awaits = !Holder._linkedAwaitSites.isEmpty
        let caller = awaits ? target.caller() : 0
        let port = LinkPort(target.inbox(of: Member.self)) { said -> LinkIncoming<Member._Input> in
            if let (action, address) = asks(said) {
                precondition(awaits, "A model awaits only at its declared sites.")
                return .request(Member._linkedInput(action), LinkAnswerRoute(address: address, caller: caller))
            }
            guard let action = carries(said) else { preconditionFailure("A model says on a link only that link's messages.") }
            return .message(Member._linkedInput(action))
        }
        guard awaits else { return (port, []) }
        let answers = target.outbox.answers(as: caller) { reply, address -> Holder._Input in
            guard let input = Holder._linkedAnswered(reply, to: address) else {
                preconditionFailure("An answer goes only to a model that awaits it.")
            }
            return input
        }
        return (port, [answers])
    }
}
