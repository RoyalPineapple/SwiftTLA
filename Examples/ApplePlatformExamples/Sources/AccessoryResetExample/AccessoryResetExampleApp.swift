import AccessoryReset
import SwiftUI

@main
struct AccessoryResetExampleApp: App {
    var body: some Scene {
        WindowGroup("Accessory reset") { AccessoryResetDemoView() }
            .defaultSize(width: 580, height: 640)
    }
}
