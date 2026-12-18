import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct NestedConditionals {
    private(set) var depth: Int = #anyOf(0...18)
    private(set) var value = 0

    @Process("nested") private static func nested() async throws { try await advance() }

    @Step private mutating func advance() {
        if depth >= 1 {
            if depth >= 2 {
                if depth >= 3 {
                    if depth >= 4 {
                        if depth >= 5 {
                            if depth >= 6 {
                                if depth >= 7 {
                                    if depth >= 8 {
                                        if depth >= 9 {
                                            if depth >= 10 {
                                                if depth >= 11 {
                                                    if depth >= 12 {
                                                        if depth >= 13 {
                                                            if depth >= 14 {
                                                                if depth >= 15 {
                                                                    if depth >= 16 {
                                                                        if depth >= 17 {
                                                                            if depth >= 18 {
                                                                                value = 42
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
