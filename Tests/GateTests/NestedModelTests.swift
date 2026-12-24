import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct NestedModelTests {
    @Test func bluetoothChecksItsMembersAndTheOutputHandler() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Demo/ApplePlatformDemo/Sources/Bluetooth/BluetoothLink.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let result = Gate.check(source: source, file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.map(\.name.swift) == ["BluetoothLink", "Central", "Device"])
        let link = try #require(result.models.first).exported()
        #expect(link.configuration.contains("INVARIANT liveDeviceNeedsRadio"))

        let changed = source.replacingOccurrences(of: "if device.phase != .disconnected", with: "if device.phase != .connecting")
        // A member's check after the holder's write runs where it is written; a refusal drops the whole step.
        let changedResult = Gate.check(source: changed, file: file.path)
        #expect(changedResult.diagnostics.isEmpty, "\(changedResult.diagnostics)")
    }

    @Test func aNestedTypeDoesNotEscapeItsEnclosingModel() {
        let result = Gate.check(source: """
            @TLAModel struct Outer {
                @TLAModel struct Inner {
                    fileprivate(set) var value = 0
                    @Action mutating func tick() { value += 1 }
                }
                @Owned private(set) var inner = Inner()
                @Action mutating func tick() { inner.tick() }
            }
            @TLAModel struct Other { @Owned private(set) var inner = Inner() }
            """, file: "Nested.swift")
        #expect(result.models.map(\.name.swift) == ["Outer", "Inner"])
        #expect(result.diagnostics.first?.message.contains("cannot be a member") == true)
    }
}

extension NestedModelTests {
    @Test func aQualifiedRefinementUsesTheDeclaredOwner() throws {
        let result = Gate.check(source: """
            @TLAModel struct Concrete {
                private(set) var value = 0
                @Action mutating func tick() { value += 1 }
                @Refinement var simpler: Outer.Inner { Outer.Inner(value: value) }
            }
            @TLAModel struct Outer {
                @TLAModel struct Inner {
                    private(set) var value = 0
                    @Action mutating func tick() { value += 1 }
                }
                private(set) var count = 0
                @Action mutating func tick() { count += 1 }
            }
            """, file: "Nested.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let concrete = try #require(result.models.first).exported()
        #expect(concrete.tla.contains("INSTANCE Inner WITH"))
    }
}
