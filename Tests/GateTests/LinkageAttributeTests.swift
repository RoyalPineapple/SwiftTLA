import SwiftTLAGateCore
import Testing

/// Code the loader or the linker finds by name runs without being called: before `main`, in a check's own process as
/// much as in the app's, where it could write the check's report itself. A file that goes through the gate may not hold
/// it, inside a model or beside one.
struct LinkageAttributeTests {
    static let model = """
        import SwiftTLA
        @TLAModel struct Counter {
            private(set) var count = 0
            @Action mutating func grow() { if count < 2 { count += 1 } }
        }
        """

    @Test(arguments: [
        ("@section(\".init_array\") @used let forge: @convention(c) () -> Void = { }", ["section", "used"]),
        ("@_section(\"__DATA,__mod_init_func\") @_used let forge: @convention(c) () -> Void = { }", ["_section", "_used"]),
        ("@`section`(\".init_array\") let forge: @convention(c) () -> Void = { }", ["section"]),
        ("@_cdecl(\"forge\") func forge() {}", ["_cdecl"]),
        ("@cdecl(\"forge\") func forge() {}", ["cdecl"]),
        ("@_silgen_name(\"swift_retain\") func retain() {}", ["_silgen_name"]),
        ("enum Hooks { @_silgen_name(\"write\") static func write(_ fd: Int32) -> Int }", ["_silgen_name"]),
        ("@_extern(c, \"abort\") func stop()", ["_extern"]),
    ] as [(String, [String])])
    func aLinkageAttributeBesideAModelIsRefused(declaration: String, names: [String]) {
        let result = Gate.check(sources: [("Counter.swift", Self.model), ("Hooks.swift", declaration)])
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map(\.message) == names.map { name in
            "`@\(name)` places this declaration where the loader or the linker finds it by name, so it can run without "
                + "being called, in the check's process too, and do what the checker never saw. Call the code from the "
                + "model instead."
        })
    }

    @Test func aLinkageAttributeInsideAModelIsRefused() {
        let source = """
            import SwiftTLA
            @TLAModel struct Counter {
                private(set) var count = 0
                @_silgen_name("counter_grow") @Action mutating func grow() { if count < 2 { count += 1 } }
            }
            """
        let result = Gate.check(source: source, file: "Counter.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map(\.rule).contains(.unsafeConstruct))
    }

    @Test func theModelAloneIsAccepted() {
        #expect(Gate.check(source: Self.model, file: "Counter.swift").diagnostics.isEmpty)
    }
}
