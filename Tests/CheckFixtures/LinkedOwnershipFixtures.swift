import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CountRelay {
    @Outputs enum Output: Hashable, Sendable { case counted(value: Int) }

    @Linked var chime = FiniteChime()
    private(set) var sent = false
    private(set) var debug = 0

    @Action mutating func begin() throws {
        try #when(!sent)
        let bit = try #oneOf(0...1)
        debug = bit
        sent = true
        try $chime.send(.ring)
    }

    @Outputs(of: \Self.$chime)
    private mutating func receive(_ reply: FiniteChime.Output) {
        switch reply {
        case .counted(let value): outputs.counted(value: value)
        }
    }
}

@TLAModel
struct ThreeLevels {
    @Linked var relay = CountRelay()
    private(set) var started = false
    private(set) var answer = 0

    @Action mutating func start() throws {
        try #when(!started)
        started = true
        try $relay.send(.begin)
    }

    @Outputs(of: \Self.$relay)
    private mutating func receive(_ reply: CountRelay.Output) {
        switch reply {
        case .counted(let value): answer = value
        }
    }

    @Reachable var replied: Bool { answer == 1 }
    @Invariant var noExtraAnswer: Bool { answer <= 1 }
}

@TLAModel
struct StockClient {
    @Outputs enum Output: Hashable, Sendable { case claim }

    private(set) var waiting = false
    private(set) var result = 0

    @Action mutating func request() throws {
        try #when(!waiting && result == 0)
        waiting = true
        outputs.claim()
    }

    @Action mutating func finish(@In(1...2) result: Int) throws {
        try #when(waiting)
        self.result = result
        waiting = false
    }
}

@TLAModel
struct LastUnit {
    @Outputs enum Output: Hashable, Sendable {
        case reserved(result: Int)
        case removed(result: Int)
    }

    private(set) var available = true
    private(set) var debug = 0

    @Action mutating func reserve() throws {
        let bit = try #oneOf(0...1)
        debug = bit
        if available {
            outputs.reserved(result: 1)
        } else {
            outputs.reserved(result: 2)
        }
        available = false
    }

    @Action mutating func remove() throws {
        let bit = try #oneOf(0...1)
        debug = bit
        if available {
            outputs.removed(result: 1)
        } else {
            outputs.removed(result: 2)
        }
        available = false
    }
}

@TLAModel
struct SharedStock {
    @Owned private(set) var checkout = StockClient()
    @Owned private(set) var warehouse = StockClient()
    @Linked(capacity: 2) var inventory = LastUnit()

    @Action mutating func order() throws { try checkout.request() }
    @Action mutating func damage() throws { try warehouse.request() }

    @Outputs(of: \Self.checkout)
    private mutating func fromCheckout(_ message: StockClient.Output) throws {
        switch message {
        case .claim: try $inventory.send(.reserve)
        }
    }

    @Outputs(of: \Self.warehouse)
    private mutating func fromWarehouse(_ message: StockClient.Output) throws {
        switch message {
        case .claim: try $inventory.send(.remove)
        }
    }

    @Outputs(of: \Self.$inventory)
    private mutating func dispatch(_ reply: LastUnit.Output) throws {
        switch reply {
        case .reserved(let result): try checkout.finish(result: result)
        case .removed(let result): try warehouse.finish(result: result)
        }
    }

    @Invariant var oneUnit: Bool { checkout.result != 1 || warehouse.result != 1 }
    @Reachable var sold: Bool { checkout.result == 1 && warehouse.result == 2 }
    @Reachable var damaged: Bool { checkout.result == 2 && warehouse.result == 1 }
}

@TLAModel
struct SeparateStock {
    @Linked var first = LastUnit()
    @Linked var second = LastUnit()
    private(set) var requested = false
    private(set) var checkout = 0
    private(set) var warehouse = 0

    @Action mutating func orderAndDamage() throws {
        try #when(!requested)
        requested = true
        try $first.send(.reserve)
        try $second.send(.remove)
    }

    @Outputs(of: \Self.$first)
    private mutating func reserved(_ reply: LastUnit.Output) {
        switch reply {
        case .reserved(let result): checkout = result
        case .removed: break
        }
    }

    @Outputs(of: \Self.$second)
    private mutating func removed(_ reply: LastUnit.Output) {
        switch reply {
        case .reserved: break
        case .removed(let result): warehouse = result
        }
    }

    @Reachable var both: Bool { checkout == 1 && warehouse == 1 }
}

@TLAModel
struct AddressedStock {
    @Linked var stock: [MemberID<LastUnit>: LastUnit] = [:]
    private(set) var granted = 0

    @Action mutating func order(_ id: MemberID<LastUnit>) throws {
        try #when($stock[id] == nil)
        $stock.insert(LastUnit(), forKey: id)
        try $stock[id]?.send(.reserve)
    }

    @Outputs(of: \Self.$stock)
    private mutating func dispatch(_ reply: LastUnit.Output, from id: MemberID<LastUnit>) {
        switch reply {
        case .reserved(let result):
            if result == 1 && $stock[id] != nil { granted += 1 }
        case .removed: break
        }
    }

    @Reachable var both: Bool { granted == 2 }
}

@TLAModel
struct RetryAndCount {
    @Linked var client = RetryingClient()
    @Linked var server = ReplyingServer()
    @Linked var counter = FiniteChime()
    private(set) var started = false
    private(set) var answer = 0

    @Action mutating func begin() throws {
        try #when(!started)
        started = true
        try $client.send(.begin)
        try $counter.send(.ring)
    }

    @Outputs(of: \Self.$client)
    private mutating func ask(_ request: RetryingClient.Output) throws {
        switch request {
        case .ping: try $server.send(.reply)
        }
    }

    @Outputs(of: \Self.$server)
    private mutating func again(_ reply: ReplyingServer.Output) throws {
        switch reply {
        case .pong: try $client.send(.acknowledge)
        }
    }

    @Outputs(of: \Self.$counter)
    private mutating func receive(_ reply: FiniteChime.Output) {
        switch reply {
        case .counted(let value): answer = value
        }
    }

    @Reachable var counted: Bool { answer == 1 }
    @Invariant var oneRequest: Bool { answer <= 1 }
}

@TLAModel
struct IndexReader {
    private(set) var value = 0

    @Action mutating func read(@In(0...1) index: Int) {
        value = [13][index]
    }
}

@TLAModel
struct SafeReaderFamily {
    @Linked var readers: [MemberID<IndexReader>: IndexReader] = [:]

    @Action mutating func add(_ id: MemberID<IndexReader>) throws {
        try #when($readers[id] == nil)
        $readers.insert(IndexReader(), forKey: id)
        try $readers[id]?.send(.read(index: 0))
    }
}
