import Testing

@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Typed facade contracts")
struct TypedFacadeContractTests {
  typealias Packet = GeneratedSwiftRecord.Packet

  enum CarID: String, CaseIterable, FiniteTLAValueDomain {
    case carA
    case carB

    static var defaultValue: Self { .carA }
    static let finiteValues = allCases
  }

  enum PersonID: String, CaseIterable, FiniteTLAValueDomain {
    case alice
    case bob

    static var defaultValue: Self { .alice }
    static let finiteValues = allCases
  }

  @Test("finite string domains choose a declared default")
  func finiteDomainDefaultIsValidatedAndUsable() {
    #expect(CarID.defaultValue == .carA)
    #expect(PersonID.defaultValue == .alice)
    #expect(CarID.tlaValues == [.string("carA"), .string("carB")])
  }

  @Test("malformed struct operations report source-local errors")
  func invalidTypedDSLReportsSourceLocalDiagnostics() throws {
    func client(field: String, domain: String) -> String {
      """
      import SwiftTLA
      import SwiftTLAMacros

      @TLAModel
      struct CarPark {
          enum CarID: String, FiniteTLAValueDomain { case one }
          struct Car: Hashable, Sendable { var floor: Int }
          private(set) var cars: [CarID: Car] = [CarID.one: Car(floor: 0)]

          @Action mutating func advance() {
              cars[.one]!.\(field) = 2
          }
      }

      @TLAModel
      struct Selection {
          private(set) var selected = 0

          @Action mutating func select(@In(\(domain)) person: Int) {
              selected = person
          }
      }

      @main struct Client {
          static func main() {
              var lot = CarPark()
              lot.advance()
              print(lot.cars[.one]!.floor)
          }
      }
      """
    }

    let valid = try runExternalGeneratedConsumer(client(field: "floor", domain: "Set([1])"))
    try #require(valid.status == 0, "\(valid.output)")
    #expect(valid.output == "2\n")

    let wrongDomain = #"Set(["alice"])"#
    let source = client(field: "person", domain: wrongDomain)
    let invalid = try runExternalGeneratedConsumer(files: [("Writes.swift", source)], run: false)
    try #require(invalid.status != 0)
    let errors = invalid.output.split(separator: "\n").filter { $0.contains(": error:") }
    let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
    for (token, reason) in [
      ("person = 2", "Value of type 'Car' has no member 'person'."),
      (wrongDomain, "The domain of 'person' is a finite collection of the parameter's type."),
    ] {
      let row = try #require(lines.firstIndex { $0.contains(token) })
      let start = try #require(lines[row].firstRange(of: token)?.lowerBound)
      let column = lines[row][..<start].utf8.count + 1
      let location = "Writes.swift:\(row + 1):\(column): error:"
      #expect(errors.contains { $0.contains(location) && $0.contains(reason) }, "Expected \(location) \(reason), got \(errors)")
    }
  }
}
