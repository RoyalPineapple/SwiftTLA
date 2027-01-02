import Testing

/// An optional `var` written with no value starts as nil, as it does in Swift. The macro reads it as `= nil`.
@Suite struct OptionalStartTests {
    @Test("An optional var with no value starts as nil, with and without a configuration")
    func optionalStartsNil() throws {
        let client = try runExternalGeneratedConsumer("""
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Opt {
                private(set) var o: Int?
                @Action mutating func set() throws { try #when(o == nil); o = 1 }
            }

            @TLAModel
            struct Configured {
                let limit: Int
                private(set) var last: Int?
                @Action mutating func take() throws { try #when(last == nil); last = limit }
            }

            @main struct Client {
                static func main() throws {
                    var plain = Opt()
                    print("plain", plain.o == nil)
                    try plain.send(.set)
                    print("plain", plain.o == 1)
                    var configured = try Configured(configuredWith: .init(limit: 2))
                    print("configured", configured.last == nil)
                    try configured.send(.take)
                    print("configured", configured.last == 2)
                }
            }
            """)
        #expect(client.status == 0, "\(client.output)")
        #expect(client.output.contains("plain true\nplain true\nconfigured true\nconfigured true"), "\(client.output)")
    }
}
