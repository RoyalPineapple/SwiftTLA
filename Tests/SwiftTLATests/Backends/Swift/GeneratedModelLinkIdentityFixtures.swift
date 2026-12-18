import SwiftTLA
import SwiftTLAMacros

enum ValidationSliceFixture {
    /// The counter steps once, from 0 to 1.
    @TLAModel(named: "SliceValidation")
    struct Counter {
        private(set) var value: Int = 0

        @Action("advance") mutating func advance() throws {
            try require(value == 0)
            value = 1
        }

        @Invariant("bounded") var bounded: Bool { value <= 1 }

        static func scenarios() throws -> [Machine.ValidationScenario] {
            [.run("safety", checking: [.bounded])]
        }
    }
}

enum LongerValidationOwner {
    enum ValidationSliceFixture {
        /// The same counter under a longer owner path.
        @TLAModel(named: "SliceValidation")
        struct Counter {
            private(set) var value: Int = 0

            @Action("advance") mutating func advance() throws {
                try require(value == 0)
                value = 1
            }

            @Invariant("bounded") var bounded: Bool { value <= 1 }

            static func scenarios() throws -> [Machine.ValidationScenario] {
                [.run("safety", checking: [.bounded])]
            }
        }
    }
}
