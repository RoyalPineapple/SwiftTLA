import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ChildOnlyWorker {
    @Owned private(set) var lamp = OS_OwnLamp()

    @Process private static func run() async throws {
        while true { try await tick() }
    }

    @Step private mutating func tick() throws {
        try #when(!lamp.on)
        lamp.toggle()
    }

    @Process private static func wait() async throws {
        while true { try await blocked() }
    }

    @Step private mutating func blocked() throws { try #when(false) }
}

@TLAModel
struct ChildOnlyRoom {
    @Owned private(set) var worker = ChildOnlyWorker()
    private(set) var accepted = false

    @Action mutating func accept() throws {
        try #when(!accepted)
        accepted = true
    }
}
