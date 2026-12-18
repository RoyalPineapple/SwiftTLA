import SwiftTLA
import SwiftTLAMacros

enum ValidationSliceFixture {
    /// The counter steps once, from 0 to 1.
    @TLAName("SliceValidation") @TLAModel
    struct Counter {
        private(set) var value: Int = 0

        @Action mutating func advance() throws {
            try #when(value == 0)
            value = 1
        }

        @Invariant var bounded: Bool { value <= 1 }

        static func scenarios() throws -> [Machine.ValidationScenario] {
            [.run("safety", checking: [.bounded])]
        }
    }
}

enum LongerValidationOwner {
    enum ValidationSliceFixture {
        /// The same counter under a longer owner path.
        @TLAName("SliceValidation") @TLAModel
        struct Counter {
            private(set) var value: Int = 0

            @Action mutating func advance() throws {
                try #when(value == 0)
                value = 1
            }

            @Invariant var bounded: Bool { value <= 1 }

            static func scenarios() throws -> [Machine.ValidationScenario] {
                [.run("safety", checking: [.bounded])]
            }
        }
    }
}
