import Foundation
import SwiftUI

enum RuleReorderSupport {
    /// Returns the scenario's non-system (user-reorderable) rule bindings in
    /// their exact matching order.
    static func ordinaryBindings(for scenario: Scenario) -> [RuleBinding] {
        scenario.bindings.filter { !RuleSet.isConnectivityTestRuleID($0.ruleSetID) }
    }

    /// Returns the scenario's locked connectivity-test bindings in their
    /// pinned order.
    static func lockedBindings(for scenario: Scenario) -> [RuleBinding] {
        scenario.bindings.filter { RuleSet.isConnectivityTestRuleID($0.ruleSetID) }
    }

    /// Returns the rule sets that are not currently bound in `scenario`,
    /// preserving their order in `ruleSets`.
    static func unboundRuleSets(
        in ruleSets: [RuleSet],
        for scenario: Scenario
    ) -> [RuleSet] {
        let boundIDs = Set(scenario.bindings.map(\.ruleSetID))
        return ruleSets.filter { !boundIDs.contains($0.id) }
    }

    /// Reorders `items` in place and returns `true` only when the sequence
    /// actually changed, avoiding unnecessary saves and iCloud sync writes.
    @discardableResult
    static func move<T: Equatable>(
        _ items: inout [T],
        fromOffsets source: IndexSet,
        toOffset destination: Int
    ) -> Bool {
        guard !source.isEmpty else { return false }
        var reordered = items
        reordered.move(fromOffsets: source, toOffset: destination)
        guard reordered != items else { return false }
        items = reordered
        return true
    }
}

extension AppState {
    func moveRuleSets(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard canMutateConfiguration else { return }
        guard !source.contains(where: { index in
            profile.ruleSets.indices.contains(index)
                && profile.ruleSets[index].isConnectivityTestRule
        }) else { return }
        guard RuleReorderSupport.move(
            &profile.ruleSets,
            fromOffsets: source,
            toOffset: destination
        ) else { return }
        save()
    }

    /// Reorders the user-editable (non-connectivity-test) bindings of a
    /// scenario while keeping locked connectivity-test bindings pinned ahead
    /// of them, matching `Profile.ensureConnectivityTestConfiguration()`.
    func moveScenarioOrdinaryBindings(
        scenarioID: String,
        fromOffsets source: IndexSet,
        toOffset destination: Int
    ) {
        guard canMutateConfiguration,
              let index = profile.scenarios.firstIndex(where: { $0.id == scenarioID }),
              profile.scenarios[index].matchOrder.isEmpty else { return }
        let locked = RuleReorderSupport.lockedBindings(for: profile.scenarios[index])
        var ordinary = RuleReorderSupport.ordinaryBindings(for: profile.scenarios[index])
        guard RuleReorderSupport.move(
            &ordinary,
            fromOffsets: source,
            toOffset: destination
        ) else { return }
        profile.scenarios[index].bindings = locked + ordinary
        save()
    }

    func unlockScenarioBindingOrder(scenarioID: String) {
        guard canMutateConfiguration,
              let index = profile.scenarios.firstIndex(where: { $0.id == scenarioID }),
              !profile.scenarios[index].matchOrder.isEmpty else { return }
        profile.scenarios[index].matchOrder = []
        save()
    }
}
