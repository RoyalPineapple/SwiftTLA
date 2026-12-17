import SeatPolicyLibrary
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

@main @TLAModelPlugin(SeatPolicy.self)
struct TicketBookingPlugin {}
