import SwiftTLA
import SwiftTLAMacros

@TLAModel struct RenamedLinkedService {
    private(set) var consumed = 0

    @TLAName("RecordSample") @Action mutating func measure(@In(2...4) sample: Int) -> Int {
        consumed += sample
        return sample * 2
    }
}

@TLAModel struct RenamedDirectCaller {
    @Linked var endpoint = RenamedLinkedService()
    private(set) var recorded = 0
    private(set) var answered = false

    @TLAName("ReadDirect") @Process private mutating func read() async throws {
        recorded = try await endpoint.measure(sample: 3)
        answered = true
    }
}

@TLAModel struct RenamedForwardedClient {
    @Linked var endpoint: RenamedLinkedService
    private(set) var recorded = 0
    private(set) var answered = false

    @TLAName("ReadMeasurement") @Process private static func read() async throws {
        let response = try await endpoint.measure(sample: 3)
        try await finish(value: response)
    }

    @TLAName("PublishReading") @Step private mutating func finish(value: Int) {
        recorded = value
        answered = true
    }
}

@TLAModel struct RenamedLinkedOwner {
    @Linked var device = RenamedLinkedService()
    @Owned private(set) var client = RenamedForwardedClient(endpoint: \Self.$device)

    @Invariant var consistent: Bool { !client.answered || client.recorded == 6 }
}
