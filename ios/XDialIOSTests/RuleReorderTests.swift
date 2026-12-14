import XCTest
@testable import XDial

@MainActor
final class RuleReorderTests: XCTestCase {
    func testUnboundAndOrdinaryBindingsPartitionCorrectly() {
        let r1 = RuleSet(id: "r1", name: "公司内网", type: "manual")
        let r2 = RuleSet(id: "r2", name: "国内网站", type: "manual")
        let r3 = RuleSet(id: "r3", name: "Tailscale", type: "manual")
        let r4 = RuleSet(id: "r4", name: "广告", type: "manual")

        let scenario = Scenario(
            id: "home",
            name: "在家",
            bindings: [
                RuleBinding(ruleSetID: RuleSet.connectivityDirectID, lineID: "direct"),
                RuleBinding(ruleSetID: "r3", lineID: "direct"),
                RuleBinding(ruleSetID: "r1", lineID: "vpn"),
                RuleBinding(ruleSetID: "deleted", lineID: "direct"),
            ],
            defaultLineID: "direct"
        )

        XCTAssertEqual(
            RuleReorderSupport.lockedBindings(for: scenario).map(\.ruleSetID),
            [RuleSet.connectivityDirectID]
        )
        XCTAssertEqual(
            RuleReorderSupport.ordinaryBindings(for: scenario).map(\.ruleSetID),
            ["r3", "r1", "deleted"]
        )
        let unbound = RuleReorderSupport.unboundRuleSets(in: [r1, r2, r3, r4], for: scenario)
        XCTAssertEqual(unbound.map(\.id), ["r2", "r4"])
    }

    func testMoveHelperReturnsFalseForNoOpMove() {
        var items = ["a", "b", "c"]
        XCTAssertFalse(RuleReorderSupport.move(&items, fromOffsets: IndexSet(integer: 0), toOffset: 0))
        XCTAssertFalse(RuleReorderSupport.move(&items, fromOffsets: IndexSet(integer: 0), toOffset: 1))
        XCTAssertEqual(items, ["a", "b", "c"])

        XCTAssertTrue(RuleReorderSupport.move(&items, fromOffsets: IndexSet(integer: 2), toOffset: 0))
        XCTAssertEqual(items, ["c", "a", "b"])
    }

    func testMoveRuleSetsReordersAndPersistsProfile() {
        let (app, persistence) = makeApp()

        app.profile.ruleSets = [
            RuleSet(id: "corp", name: "公司内网", type: "manual"),
            RuleSet(id: "cn", name: "国内网站", type: "manual"),
            RuleSet(id: "ts", name: "Tailscale", type: "manual"),
        ]
        app.profile.ensureConnectivityTestConfiguration()

        app.moveRuleSets(fromOffsets: IndexSet(integer: 2), toOffset: 0)

        let ordinaryIDs = app.profile.ruleSets.filter { !$0.isConnectivityTestRule }.map(\.id)
        XCTAssertEqual(ordinaryIDs, ["ts", "corp", "cn"])
        let reloaded = AppState(
            engine: GoEngine(),
            tunnelManager: nil,
            persistence: persistence
        )
        let reloadedOrdinaryIDs = reloaded.profile.ruleSets.filter { !$0.isConnectivityTestRule }.map(\.id)
        XCTAssertEqual(reloadedOrdinaryIDs, ["ts", "corp", "cn"])
    }

    func testMoveRuleSetsRejectsMovingConnectivityTestRule() {
        let (app, _) = makeApp()

        app.profile.ruleSets = [
            RuleSet(id: "corp", name: "公司内网", type: "manual"),
            RuleSet(id: "ts", name: "Tailscale", type: "manual"),
        ]
        app.profile.ensureConnectivityTestConfiguration()
        let before = app.profile.ruleSets.map(\.id)
        guard let lockedIndex = app.profile.ruleSets.firstIndex(where: \.isConnectivityTestRule) else {
            return XCTFail("Expected connectivity test rule")
        }

        app.moveRuleSets(fromOffsets: IndexSet(integer: lockedIndex), toOffset: 0)

        XCTAssertEqual(app.profile.ruleSets.map(\.id), before)
    }

    func testMoveScenarioOrdinaryBindingsReordersKeepsLockedPinnedAndPersists() {
        let (app, persistence) = makeApp()

        app.profile.scenarios = [
            Scenario(
                id: "home",
                name: "在家",
                bindings: [
                    RuleBinding(ruleSetID: "corp", lineID: "vpn"),
                    RuleBinding(ruleSetID: "foreign", lineID: "vpn"),
                    RuleBinding(ruleSetID: "ts", lineID: "direct"),
                ],
                defaultLineID: "direct"
            ),
        ]
        app.profile.ensureConnectivityTestConfiguration()

        app.moveScenarioOrdinaryBindings(
            scenarioID: "home",
            fromOffsets: IndexSet(integer: 2),
            toOffset: 0
        )

        XCTAssertEqual(
            RuleReorderSupport.ordinaryBindings(for: app.profile.scenarios[0]).map(\.ruleSetID),
            ["ts", "corp", "foreign"]
        )
        XCTAssertEqual(
            app.profile.scenarios[0].bindings.first?.ruleSetID,
            RuleSet.connectivityDirectID
        )

        let reloaded = AppState(
            engine: GoEngine(),
            tunnelManager: nil,
            persistence: persistence
        )
        XCTAssertEqual(
            RuleReorderSupport.ordinaryBindings(for: reloaded.profile.scenarios[0]).map(\.ruleSetID),
            ["ts", "corp", "foreign"]
        )
    }

    func testMoveScenarioBindingsBlockedWhileMatchOrderPreservedUntilUnlocked() {
        let (app, _) = makeApp()

        app.profile.scenarios = [
            Scenario(
                id: "imported",
                name: "导入场景",
                bindings: [
                    RuleBinding(ruleSetID: "foreign", lineID: "vpn"),
                    RuleBinding(ruleSetID: "ts", lineID: "direct"),
                ],
                defaultLineID: "direct",
                matchOrder: ["m1", "m2"]
            ),
        ]
        app.profile.ensureConnectivityTestConfiguration()

        app.moveScenarioOrdinaryBindings(
            scenarioID: "imported",
            fromOffsets: IndexSet(integer: 1),
            toOffset: 0
        )
        XCTAssertEqual(
            RuleReorderSupport.ordinaryBindings(for: app.profile.scenarios[0]).map(\.ruleSetID),
            ["foreign", "ts"]
        )

        app.unlockScenarioBindingOrder(scenarioID: "imported")
        XCTAssertTrue(app.profile.scenarios[0].matchOrder.isEmpty)

        app.moveScenarioOrdinaryBindings(
            scenarioID: "imported",
            fromOffsets: IndexSet(integer: 1),
            toOffset: 0
        )
        XCTAssertEqual(
            RuleReorderSupport.ordinaryBindings(for: app.profile.scenarios[0]).map(\.ruleSetID),
            ["ts", "foreign"]
        )
    }

    func testReorderingBlockedWhileTunnelIsActive() {
        let persistence = AppPersistenceContext.testing(identifier: "rule-reorder-" + UUID().uuidString)
        XCTAssertTrue(persistence.clearForTesting())
        addTeardownBlock { XCTAssertTrue(persistence.clearForTesting()) }
        let engine = FakeTunnelEngine()
        let app = AppState(
            engine: engine,
            tunnelManager: nil,
            persistence: persistence
        )

        app.profile.ruleSets = [
            RuleSet(id: "r1", name: "R1", type: "manual"),
            RuleSet(id: "r2", name: "R2", type: "manual"),
        ]
        app.profile.scenarios = [
            Scenario(
                id: "home",
                name: "在家",
                bindings: [
                    RuleBinding(ruleSetID: "r1", lineID: "vpn"),
                    RuleBinding(ruleSetID: "r2", lineID: "direct"),
                ],
                defaultLineID: "direct"
            ),
        ]
        app.profile.ensureConnectivityTestConfiguration()
        engine.start(profileJSON: "{}")
        XCTAssertFalse(app.canMutateConfiguration)

        app.moveRuleSets(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        app.moveScenarioOrdinaryBindings(
            scenarioID: "home",
            fromOffsets: IndexSet(integer: 1),
            toOffset: 0
        )

        XCTAssertEqual(
            app.profile.ruleSets.filter { !$0.isConnectivityTestRule }.map(\.id),
            ["r1", "r2"]
        )
        XCTAssertEqual(
            RuleReorderSupport.ordinaryBindings(for: app.profile.scenarios[0]).map(\.ruleSetID),
            ["r1", "r2"]
        )
    }

    private func makeApp() -> (AppState, AppPersistenceContext) {
        let persistence = AppPersistenceContext.testing(identifier: "rule-reorder-" + UUID().uuidString)
        XCTAssertTrue(persistence.clearForTesting())
        addTeardownBlock { XCTAssertTrue(persistence.clearForTesting()) }
        let app = AppState(
            engine: GoEngine(),
            tunnelManager: nil,
            persistence: persistence
        )
        return (app, persistence)
    }
}
