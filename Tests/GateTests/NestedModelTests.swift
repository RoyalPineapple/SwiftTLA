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
        let unsafe = Gate.check(source: changed, file: file.path)
        #expect(unsafe.diagnostics.contains { $0.message.contains("before the first assignment") })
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
