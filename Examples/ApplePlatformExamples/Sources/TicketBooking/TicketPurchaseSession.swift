extension TicketOffice {
    /// Application-side ownership of an asynchronous authorization. The generated machine owns the seat and holds.
    public actor PurchaseSession {
        private final class Authorization: Sendable {}

        private var machine: Machine
        private var authorizations: [Int: Authorization] = [:]

        public init(configuration: Configuration) throws {
            machine = try Machine.makeMachine(configuration: configuration)
        }

        public var state: State { machine.state }

        public func send(_ action: Action) throws {
            try machine.send(action)
            switch action {
            case .begin(let buyer), .approve(let buyer), .decline(let buyer):
                authorizations[buyer] = nil
            }
        }

        public func purchase(for buyer: Int, authorize: @Sendable () async throws -> Bool) async throws {
            try send(.begin(buyer: buyer))
            let request = Authorization()
            authorizations[buyer] = request
            defer {
                if authorizations[buyer] === request { authorizations[buyer] = nil }
            }

            let approved: Bool
            do {
                approved = try await authorize()
            } catch {
                if authorizations[buyer] === request {
                    // A cleanup error must not replace the error from the authorization callback.
                    try? send(.decline(buyer: buyer))
                }
                throw error
            }
            guard authorizations[buyer] === request else { throw CancellationError() }
            try send(approved ? .approve(buyer: buyer) : .decline(buyer: buyer))
        }
    }
}
