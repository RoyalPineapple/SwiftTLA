import Bluetooth
@testable import BluetoothCentral
import Foundation
import XCTest

final class BluetoothOwnerTests: XCTestCase {
    @MainActor
    func testPeripheralAndDelegateMustBothBelongToTheCurrentOwner() {
        let identifier = UUID()
        let retiredPeripheral = PeripheralProbe(identifier: identifier)
        let currentPeripheral = PeripheralProbe(identifier: identifier)
        let retiredOwner = NSObject()
        let currentOwner = NSObject()

        XCTAssertEqual(retiredPeripheral.identifier, currentPeripheral.identifier)
        XCTAssertFalse(Device.ownsCallback(from: retiredPeripheral, delegate: currentOwner,
            peripheral: currentPeripheral, owner: currentOwner))
        XCTAssertFalse(Device.ownsCallback(from: currentPeripheral, delegate: currentOwner,
            peripheral: currentPeripheral, owner: retiredOwner))
        XCTAssertFalse(Device.ownsCallback(from: currentPeripheral, delegate: nil,
            peripheral: currentPeripheral, owner: currentOwner))
        XCTAssertTrue(Device.ownsCallback(from: currentPeripheral, delegate: currentOwner,
            peripheral: currentPeripheral, owner: currentOwner))
    }

    private final class PeripheralProbe {
        let identifier: UUID

        init(identifier: UUID) { self.identifier = identifier }
    }
}
