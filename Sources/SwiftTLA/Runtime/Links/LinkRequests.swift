/// A message in a linked member's inbox, as the app carries it: one its holder (or a model given its link) sent, or a
/// request whose sender awaits the answer, as the checker's composer carries a `LinkedRequest`.
public enum LinkIncoming<Input: Sendable>: Sendable {
    case message(Input)
    case request(Input, LinkAnswerRoute)
}

/// Where an answer goes: the caller's return address, and the caller's number among the receivers of the answering
/// member's outbox (its holder is 0).
public struct LinkAnswerRoute: Sendable {
    public let address: LinkedReturnAddress
    public let caller: Int

    @inlinable public init(address: LinkedReturnAddress, caller: Int) {
        self.address = address
        self.caller = caller
    }
}

/// A message in a linked member's outbox, as the app carries it: an output, already its holder's input, or the answer
/// to a request, for the caller its route names. The outbox is taken by its holder and by each caller, each under its
/// number (`receiver`).
public enum LinkOutgoing<HolderInput: Sendable>: Sendable {
    case output(HolderInput)
    case answer(TransitionEffectObservation, LinkAnswerRoute)

    /// The number of the model that takes the message: the holder, 0, takes outputs.
    @inlinable public var receiver: Int {
        switch self {
        case .output: 0
        case .answer(_, let route): route.caller
        }
    }
}

/// An inbox that carries requests as well as messages (`LinkIncoming`): a model answers a request with `_answer`, and
/// its answer leaves by its outbox, link 0, after what the step said there, as the composer's does.
public struct LinkRequests<Model: _LinkedModel>: Sendable {
    @usableFromInline let mailbox: Mailbox<LinkIncoming<Model._Input>>
    /// Puts an answer in the model's outbox; the observed version hands back the message put.
    @usableFromInline let answer: @Sendable (TransitionEffectObservation, LinkAnswerRoute, inout LinkWoken) -> any Sendable

    /// The inbox `mailbox`, whose model's outbox is `outbox`.
    @inlinable public init<HolderInput>(_ mailbox: Mailbox<LinkIncoming<Model._Input>>,
                                        answeringInto outbox: Mailbox<LinkOutgoing<HolderInput>>) {
        precondition(mailbox.addressee == nil, "A model alone takes from its inbox.")
        self.mailbox = mailbox
        answer = { reply, route, woken in
            let message = LinkOutgoing<HolderInput>.answer(reply, route)
            outbox.commitShared(message, into: &woken)
            return message
        }
    }

    /// The messages, without the requests: the front, when it is not a request.
    @usableFromInline var messages: Messages { Messages(mailbox: mailbox) }

    @usableFromInline struct Messages: LinkTaken {
        @usableFromInline let mailbox: Mailbox<LinkIncoming<Model._Input>>
        @inlinable init(mailbox: Mailbox<LinkIncoming<Model._Input>>) { self.mailbox = mailbox }
        @inlinable func front() -> Model._Input? {
            guard case .message(let input)? = mailbox.front() else { return nil }
            return input
        }
        @inlinable func pop(into woken: inout LinkWoken) { mailbox.pop(into: &woken) }
        @inlinable func popNumbered(into woken: inout LinkWoken, by numbering: LinkCounter) -> Int {
            mailbox.popNumbered(into: &woken, by: numbering)
        }
        @inlinable var id: ObjectIdentifier { ObjectIdentifier(mailbox) }
        @inlinable var system: LinkSystem { mailbox.system }
    }
}
