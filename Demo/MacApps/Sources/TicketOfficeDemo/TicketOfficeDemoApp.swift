import SwiftUI
import TicketBooking

@main
struct TicketOfficeDemoApp: App {
    var body: some Scene {
        WindowGroup("Ticket Office") { TicketOfficeView() }
            .defaultSize(width: 720, height: 780)
    }
}
