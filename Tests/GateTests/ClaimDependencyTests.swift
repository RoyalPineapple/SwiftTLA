import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

struct ClaimDependencyTests {
    private func checked(_ source: String) throws -> Model {
        let result = Gate.check(source: source, file: "ClaimInputs.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.last)
    }

    @Test func aSecondRoleAndAnOldInlineNameAreRejectedBeforeReadingBodies() {
        for (marks, message) in [
            ("@Invariant @Invariant", "only one role"),
            ("@Invariant @Reachable", "only one role"),
            (#"@Invariant("Safe")"#, "Name the claim by its property")
        ] {
            let result = Gate.check(source: """
                @TLAModel struct Seats {
                    private(set) var count = 0
                    \(marks) var empty: Bool { count == 0 }
                }
                """, file: "Seats.swift")
            #expect(result.models.isEmpty)
            #expect(result.diagnostics.contains { $0.message.contains(message) })
        }
    }

    @Test func aGetterCanReadLessThanItsOwnerNeeds() throws {
        let model = try checked("""
            @TLAModel struct Seats {
                let capacity: Int
                private(set) var booked: Set<Int> = []
                private(set) var count = 0

                private func room(_ count: Int) -> Bool { count == 0 || count <= capacity }
                var space: Bool { room(booked.count) }
                @TLAName("One") @Invariant var one: Bool { booked.count <= 1 }
                @Invariant var withinCapacity: Bool { space }
                @Reachable var empty: Bool { booked.isEmpty }
            }
            """)
        let claims = model.claimDependencies
        #expect(claims.map(\.index) == [0, 1, 2])
        #expect(claims.map(\.role) == [.invariant, .invariant, .reachable])
        #expect(claims.map(\.name) == model.claims.map(\.name))
        #expect(claims.allSatisfy { $0.owner == model.name && $0.isAuthored })
        #expect(claims[0].name == Name("one", tla: "One"))
        #expect(claims[0].inputs.fields == [FieldID(0)])
        #expect(claims[0].inputs.settings.isEmpty)
        #expect(claims.allSatisfy { $0.requirements.needsConfiguration })
        #expect(claims[1].inputs.fields == [FieldID(0)])
        #expect(claims[1].inputs.settings == [SettingID(0)])
        let origin = try #require(claims[1].origins[.setting(SettingID(0))])
        #expect(origin.via.count == 2)
        #expect(origin.span.file == "ClaimInputs.swift")
        #expect(!claims[1].requirements.needsSnapshot)
        #expect(!claims[1].requirements.needsMachine)
    }

    @Test func recursiveHelpersAndBoundLocalsDoNotInventStateReads() throws {
        let model = try checked("""
            @TLAModel struct Parents {
                private(set) var parent = [0, 1, 2]
                private(set) var node = 3
                private func root(_ node: Int) -> Int {
                    node == 0 ? 0 : root(parent[node - 1])
                }
                @Invariant var acyclic: Bool { root(1) == 0 }
                @Invariant var positive: Bool { parent.allSatisfy { node in node >= 0 } }
            }
            """)
        let claims = model.claimDependencies
        #expect(claims.map(\.inputs.fields) == [[FieldID(0)], [FieldID(0)]])
        let first = try #require(claims.first)
        let path = Model.MemberPath(field: FieldID(0), path: [])
        #expect(first.origins[.field(path)]?.via == [.helper(HelperID(0))])
        #expect(!first.requirements.needsConfiguration)
        #expect(!first.requirements.needsMachine)
    }

    @Test func aHelperQueryFollowsTheActionDomainAndNestedGuards() throws {
        let model = try checked("""
            @TLAModel struct Status {
                private(set) var available = false
                private(set) var limit = 2
                private(set) var entered = false
                @Action mutating func begin() throws { try #when(available) }
                @Action mutating func retry(@In(1...limit) by n: Int) throws {
                    try #when(isEnabled(.action(.begin)))
                    entered = true
                }
                var canTry: Bool { isEnabled(.action(.retry(by: 1))) }
                @Invariant var permitted: Bool { canTry }
            }
            """)
        let claim = try #require(model.claimDependencies.first)
        #expect(claim.inputs.enabled == [ActionID(0), ActionID(1)])
        #expect(claim.inputs.fields == [FieldID(0), FieldID(1)])
        #expect(claim.requirements.needsMachine)
        let path = Model.MemberPath(field: FieldID(0), path: [])
        #expect(claim.origins[.field(path)]?.via == [.helper(HelperID(0)), .enabled(ActionID(1)), .enabled(ActionID(0))])
    }

    @Test func aStoredPositionIsNotAUserFieldEvenThroughAMember() throws {
        let model = try checked("""
            @TLAModel struct Job {
                private(set) var done = false
                @Process private static func run() async throws { try await finish() }
                @Step private mutating func finish() { done = true }
                @Invariant var finished: Bool { position != .finished || done }
            }
            @TLAModel struct Office {
                @Owned private(set) var job = Job()
            }
            @TLAModel struct Company {
                @Owned private(set) var office = Office()
                @Invariant var closed: Bool { office.job.done }
            }
            """)
        let claims = model.claimDependencies
        let child = try #require(claims.first { !$0.isAuthored })
        let parent = try #require(claims.first { $0.isAuthored })
        let done = Model.MemberPath(field: FieldID(0), path: [0, 0])
        let position = Model.MemberPath(field: FieldID(0), path: [0, 1])
        #expect(child.inputs.members == [done, position])
        #expect(child.inputs.positions == [position])
        #expect(child.requirements.needsSnapshot)
        #expect(parent.inputs.members == [done])
        #expect(parent.requirements.needsMembers)
        #expect(!parent.requirements.needsSnapshot)
    }

    @Test func quantifyingLiveCopiesDoesNotReadTheirPositions() throws {
        let model = try checked("""
            @TLAModel struct Worker {
                private(set) var jobs = 0
                @Process private static func run() async throws { try await work() }
                @Step private mutating func work() { jobs += 1 }
                @Invariant var valid: Bool { jobs >= 0 }
                @Invariant var complete: Bool { position != .finished || jobs == 1 }
            }
            @TLAModel struct Shift {
                @Owned private(set) var workers: [MemberID<Worker>: Worker] = [:]
                @Action mutating func hire(_ id: MemberID<Worker>) throws {
                    try #when(workers[id] == nil)
                    workers[id] = Worker()
                }
            }
            """)
        let claims = model.claimDependencies
        let valid = try #require(claims.first { $0.name.swift == "workers.valid" })
        let complete = try #require(claims.first { $0.name.swift == "workers.complete" })
        #expect(valid.inputs.keySets == [.init(field: FieldID(0), path: [])])
        #expect(valid.inputs.members.contains(.init(field: FieldID(0), path: [0])))
        #expect(!valid.requirements.needsSnapshot)
        #expect(complete.inputs.positions == [.init(field: FieldID(0), path: [1])])
        #expect(complete.requirements.needsSnapshot)
    }

    @Test func observedOutputAndLinkedQueuesAreNotUserState() throws {
        let sender = try checked("""
            @Outputs enum Notice { case sent }
            @TLAModel(outputs: Notice.self) struct Sender {
                private(set) var done = false
                @Action mutating func send() { done = true; outputs.sent() }
                @Invariant var exact: Bool { !done || outputs.sent().wasOnlyRequest }
            }
            """)
        let observed = try #require(sender.claimDependencies.first)
        #expect(observed.inputs.effects == [.init(field: FieldID(1), path: [])])
        #expect(observed.requirements.needsMachine)

        let parent = try checked("""
            @TLAModel struct Signal {
                private(set) var ready = false
                @Action mutating func wake() { ready = true }
            }
            @TLAModel struct Dispatcher {
                @Linked var worker = Signal()
                @Action mutating func start() throws { try $worker.send(.wake) }
            }
            """)
        let builtIn = try #require(parent.claimDependencies.first { $0.origin == .scheduler })
        #expect(!builtIn.isAuthored)
        #expect(builtIn.inputs.scheduler == [.init(field: FieldID(1), path: [])])
        #expect(builtIn.requirements.needsMachine)
    }
}
