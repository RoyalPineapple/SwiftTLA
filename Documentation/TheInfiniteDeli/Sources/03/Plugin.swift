import DeliMenu
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

@main @TLAModelPlugin(MenuItem.self, Ticket.self, Receipt.self, Sandwich.self)
struct MenuPlugin {}
