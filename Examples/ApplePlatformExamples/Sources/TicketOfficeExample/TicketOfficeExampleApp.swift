import SwiftUI
import TicketBooking

@main
struct TicketOfficeExampleApp: App {
    var body: some Scene {
        WindowGroup("Ticket Office") { TicketOfficeView() }
            .defaultSize(width: 720, height: 780)
    }
}
