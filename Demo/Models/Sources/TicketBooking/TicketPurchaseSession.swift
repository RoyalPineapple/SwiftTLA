// Runs one ticket office machine for the app. Each purchase begins a hold, waits for an asynchronous payment
// authorization, and then approves or declines it; a failed or cancelled authorization releases the hold.

import SwiftTLA

extension TicketOffice {
    /// Application-side ownership of an asynchronous authorization. The generated machine owns the seat and holds.
    public actor PurchaseSession {
        /// Both failures are available if the machine refuses to release the request's own hold.
        public struct CleanupFailure: Error {
            public let authorization: any Error
            public let release: any Error
        }

        private final class Authorization: Sendable {}

        private var machine: Machine
        private var authorizations: [Int: Authorization] = [:]

        public init(configuration: Configuration) throws {
            machine = try Machine.makeMachine(configuration: configuration)
        }

        public var state: State { machine.state }

        func display() throws -> Display {
            .init(snapshot: machine.snapshot, enabled: try machine.enabledActions())
        }

        public func send(_ action: Action) throws {
            try machine.send(action)
            switch action {
            case .begin(let buyer), .approve(let buyer), .decline(let buyer):
                authorizations[buyer] = nil
            }
        }

        public func purchase(for buyer: Int, authorize: @Sendable () async throws -> Bool) async throws {
            try Task.checkCancellation()
            try send(.begin(buyer: buyer))
            let request = Authorization()
            authorizations[buyer] = request
            defer {
                if authorizations[buyer] === request { authorizations[buyer] = nil }
            }

            let approved: Bool
            do {
                approved = try await authorize()
                try Task.checkCancellation()
            } catch let authorization {
                if authorizations[buyer] === request {
                    do {
                        try send(.decline(buyer: buyer))
                    } catch let release {
                        throw CleanupFailure(authorization: authorization, release: release)
                    }
                }
                throw authorization
            }
            guard authorizations[buyer] === request else { throw CancellationError() }
            try send(approved ? .approve(buyer: buyer) : .decline(buyer: buyer))
        }
    }
}
