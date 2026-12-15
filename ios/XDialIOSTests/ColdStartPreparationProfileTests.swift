import XCTest
@testable import XDial

/// Dash 在 #142 的 P1：只开着系统设置连接时，断开后改了场景 B 的 AnyConnect 密码，场景 A 缺规则缓存。
/// 即使 B 自己的条目被凭据规则拦下，A 的准备配置（preparation_profile）若带着整份 Profile，
/// B 的新密码仍会随 A 写进共享钥匙串。这里用两条独立 AnyConnect 线路的真实 Profile 结构和虚构、
/// 唯一的凭据，走生产路径生成启动包和目录，再解码最终要写入的数据逐字检查。
@MainActor
final class ColdStartPreparationProfileTests: XCTestCase {
    // 虚构、唯一的凭据，只为在序列化结果里逐字搜索。
    private static let aServer = "a-gateway.fixture.invalid"
    private static let aPassword = "fixture-A-pass-7Q2x"
    private static let bServer = "b-gateway.fixture.invalid"
    private static let bUsername = "fixture-b-user-Lm4"
    private static let bOldPassword = "fixture-B-old-3Kd9"
    private static let bNewPassword = "fixture-B-new-Zx81"

    private var basePath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cold-start-preparation-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        basePath = directory.path
    }

    override func tearDownWithError() throws {
        if let basePath { try? FileManager.default.removeItem(atPath: basePath) }
        basePath = nil
        try super.tearDownWithError()
    }

    private func makeApp() -> AppState {
        let context = AppPersistenceContext.testing(identifier: "unit-" + UUID().uuidString)
        XCTAssertTrue(context.clearForTesting())
        addTeardownBlock { XCTAssertTrue(context.clearForTesting()) }
        context.defaults.set(AppState.dataUseNoticeVersion, forKey: context.dataUseNoticeKey)
        return AppState(engine: GoEngine(), persistence: context)
    }

    /// 场景 A、B 各走一条独立的 AnyConnect 线路；A 绑定一条还没缓存的远程规则（经 A 的线路下载），
    /// 另有只用直连的 home 场景。bPassword 是 B 当前（断开后改过）的密码。
    private func makeProfile(bPassword: String) -> Profile {
        var profile = Profile.bootstrap()
        profile.lines.append(Line(
            id: "line-a", name: "A AnyConnect", type: "vpn",
            vpnServer: Self.aServer, vpnUsername: "fixture-a-user", vpnPassword: Self.aPassword
        ))
        profile.lines.append(Line(
            id: "line-b", name: "B AnyConnect", type: "vpn",
            vpnServer: Self.bServer, vpnUsername: Self.bUsername, vpnPassword: bPassword
        ))
        profile.ruleSets.append(RuleSet(
            id: "a-remote", name: "A remote", type: "url",
            url: "https://rules.fixture.invalid/a.srs", format: "srs", fetchLineID: "line-a"
        ))
        profile.scenarios = [
            Scenario(id: "scenario-a", name: "A",
                     bindings: [RuleBinding(ruleSetID: "a-remote", lineID: "line-a")], defaultLineID: "line-a"),
            Scenario(id: "scenario-b", name: "B", defaultLineID: "line-b"),
            Scenario(id: "home", name: "Home", defaultLineID: "direct"),
        ]
        profile.activeScenarioID = "scenario-a"
        profile.ensureConnectivityTestConfiguration()
        return profile
    }

    /// 走生产路径：AppState 生成目录输入，TunnelManager 生成启动包（只用缓存，缺的留给冷启动补）。
    private func envelope(_ scenarioID: String, in profile: Profile, app: AppState) throws -> OnDemandStartEnvelope {
        // 生产中输入按 App 当前配置核对场景能否连接，测试里让当前配置就是这份。
        app.profile = profile
        let input = try XCTUnwrap(app.scenarioCatalogInput(for: scenarioID, in: profile), scenarioID)
        return try XCTUnwrap(TunnelManager.catalogEnvelope(
            for: input, basePath: basePath, preparingUncached: false, deferCacheMiss: true
        ), scenarioID)
    }

    private func assertNoSecretOfB(_ data: Data, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let text = String(decoding: data, as: UTF8.self)
        for secret in [Self.bNewPassword, Self.bOldPassword, Self.bServer, Self.bUsername] {
            XCTAssertFalse(text.contains(secret), "\(label) contains a credential of line B", file: file, line: line)
        }
    }

    /// 目录里的启动包以 Data 存（JSON 里是 base64），要逐个解出来查，连同嵌套的准备配置。
    private func assertCatalogHasNoSecretOfB(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        assertNoSecretOfB(data, "scenario catalog", file: file, line: line)
        let catalog = try JSONDecoder().decode(ScenarioSwitchCatalog.self, from: data)
        let all = catalog.entries.merging(catalog.deferredStarts ?? [:]) { first, _ in first }
        for (scenarioID, raw) in all {
            assertNoSecretOfB(raw, "catalog entry \(scenarioID)", file: file, line: line)
            let envelope = try JSONDecoder().decode(OnDemandStartEnvelope.self, from: raw)
            if let preparation = envelope.parameters["preparation_profile"] {
                assertNoSecretOfB(Data(preparation.utf8), "catalog entry \(scenarioID) preparation_profile", file: file, line: line)
            }
        }
    }

    /// 解码启动包里嵌套的准备配置：B 的连接信息已去掉、结构还在；A 的线路完整，仍是 A 场景。
    private func assertPreparationKeepsOnlyA(_ envelope: OnDemandStartEnvelope, file: StaticString = #filePath, line: UInt = #line) throws {
        let raw = try XCTUnwrap(envelope.parameters["preparation_profile"], "A should defer to cold start", file: file, line: line)
        assertNoSecretOfB(Data(raw.utf8), "preparation_profile", file: file, line: line)
        let preparation = try JSONDecoder().decode(Profile.self, from: Data(raw.utf8))
        XCTAssertEqual(preparation.activeScenarioID, "scenario-a", file: file, line: line)
        let a = try XCTUnwrap(preparation.lines.first { $0.id == "line-a" }, file: file, line: line)
        XCTAssertEqual(a.vpnServer, Self.aServer, file: file, line: line)
        XCTAssertEqual(a.vpnPassword, Self.aPassword, file: file, line: line)
        let b = try XCTUnwrap(preparation.lines.first { $0.id == "line-b" }, "structure kept", file: file, line: line)
        XCTAssertTrue(b.vpnServer.isEmpty && b.vpnUsername.isEmpty && b.vpnPassword.isEmpty, file: file, line: line)
        XCTAssertEqual(preparation.scenarios.map(\.id), ["scenario-a", "scenario-b", "home"], file: file, line: line)

        // A 仍能准备：扩展冷启动用同一份准备配置生成，结果与完整配置一样是「缺缓存、可补」，
        // 而不是配置损坏；联网时据此下载 A 的规则。
        let scoped = TunnelManager.generateStartSession(
            profileJSON: raw, server: Self.aServer, basePath: basePath,
            scenarioID: "scenario-a", scenarioName: "A", cachedOnly: true, deferCacheMiss: true
        )
        guard case .success(let session) = scoped else {
            return XCTFail("scoped preparation profile no longer generates: \(scoped)", file: file, line: line)
        }
        XCTAssertNotNil(session.parameters["preparation_profile"], file: file, line: line)
    }

    /// A 是当前场景：A 的包是系统设置主启动包，B 改了密码、被拦下。
    func testCurrentScenarioPreparationDoesNotCarryAnotherLinesNewPassword() throws {
        let app = makeApp()
        let verified = makeProfile(bPassword: Self.bOldPassword)
        var edited = verified
        edited.lines[edited.lines.firstIndex { $0.id == "line-b" }!].vpnPassword = Self.bNewPassword

        let existingB = try envelope("scenario-b", in: verified, app: app)
        let a = try envelope("scenario-a", in: edited, app: app)
        let b = try envelope("scenario-b", in: edited, app: app)

        var generation = TunnelManager.ScenarioCatalogGeneration()
        generation.include(a, scenarioID: "scenario-a", heldScenarioID: "scenario-a")
        generation.include(b, scenarioID: "scenario-b", heldScenarioID: "scenario-a")
        let startup = try XCTUnwrap(generation.startupEnvelope)
        let credentials = SystemSettingsCatalogCredentials(
            stored: startup, existingEntries: ["scenario-b": try JSONEncoder().encode(existingB)]
        )
        XCTAssertTrue(credentials.admitsHeldScenario(startup))
        let admission = generation.admitted(by: credentials, inputCount: 2)
        XCTAssertNil(admission.entries["scenario-b"])
        XCTAssertEqual(admission.withheld, 1)

        // 最终要写进钥匙串的两样：系统设置主启动包、场景目录。
        let package = try JSONEncoder().encode(startup)
        let catalog = try JSONEncoder().encode(ScenarioSwitchCatalog(
            policy: ScenarioAutoPolicy(enabled: true, wifiRules: [], regionScenarios: [:],
                                       scenarioIDs: ["scenario-a", "scenario-b"]),
            entries: admission.entries, deferredStarts: admission.deferredStarts
        ))
        assertNoSecretOfB(package, "system settings package")
        try assertCatalogHasNoSecretOfB(catalog)
        // A 的冷启动包由主启动包保存，B 被拦下：目录里没有条目。
        XCTAssertTrue(admission.entries.isEmpty && admission.deferredStarts.isEmpty)
        try assertPreparationKeepsOnlyA(try JSONDecoder().decode(OnDemandStartEnvelope.self, from: package))
    }

    /// A 是候选场景（当前在 home）：A 缺缓存，进目录里仅供冷启动的条目。
    func testCandidateScenarioDeferredEntryDoesNotCarryAnotherLinesNewPassword() throws {
        let app = makeApp()
        let verified = makeProfile(bPassword: Self.bOldPassword)
        var edited = verified
        edited.activeScenarioID = "home"
        edited.lines[edited.lines.firstIndex { $0.id == "line-b" }!].vpnPassword = Self.bNewPassword

        let existingA = try envelope("scenario-a", in: verified, app: app)
        let existingB = try envelope("scenario-b", in: verified, app: app)
        let home = try envelope("home", in: edited, app: app)
        let a = try envelope("scenario-a", in: edited, app: app)
        let b = try envelope("scenario-b", in: edited, app: app)

        var generation = TunnelManager.ScenarioCatalogGeneration()
        generation.include(home, scenarioID: "home", heldScenarioID: "home")
        generation.include(a, scenarioID: "scenario-a", heldScenarioID: "home")
        generation.include(b, scenarioID: "scenario-b", heldScenarioID: "home")
        XCTAssertNotNil(generation.deferredStarts["scenario-a"])
        let startup = try XCTUnwrap(generation.startupEnvelope)
        let credentials = SystemSettingsCatalogCredentials(stored: startup, existingEntries: [
            "scenario-a": try JSONEncoder().encode(existingA),
            "scenario-b": try JSONEncoder().encode(existingB),
        ])
        let admission = generation.admitted(by: credentials, inputCount: 3)
        XCTAssertNil(admission.entries["scenario-b"])
        XCTAssertNil(admission.deferredStarts["scenario-b"])
        let deferredA = try XCTUnwrap(admission.deferredStarts["scenario-a"], "A keeps its cold-start entry")
        // A 账号没变、只是缺缓存：仍要下次再补。
        XCTAssertTrue(admission.retryLater)

        let package = try JSONEncoder().encode(startup)
        let catalogData = try JSONEncoder().encode(ScenarioSwitchCatalog(
            policy: ScenarioAutoPolicy(enabled: true, wifiRules: [], regionScenarios: [:],
                                       scenarioIDs: ["home", "scenario-a", "scenario-b"]),
            entries: admission.entries, deferredStarts: admission.deferredStarts
        ))
        assertNoSecretOfB(package, "system settings package")
        try assertCatalogHasNoSecretOfB(catalogData)
        let catalog = try JSONDecoder().decode(ScenarioSwitchCatalog.self, from: catalogData)
        let entry = try XCTUnwrap(catalog.coldStartEntry(for: "scenario-a"))
        XCTAssertEqual(entry, deferredA)
        try assertPreparationKeepsOnlyA(try JSONDecoder().decode(OnDemandStartEnvelope.self, from: entry))
    }

    /// 收窄只去掉别的线路的连接信息：生成出来的配置与用完整 Profile 生成的完全相同。
    func testScopedProfileGeneratesTheSameConfigAsTheFullProfile() throws {
        var profile = makeProfile(bPassword: Self.bNewPassword)
        profile.scenarios[0].bindings.removeAll { $0.ruleSetID == "a-remote" }
        let full = String(decoding: try JSONEncoder().encode(profile), as: UTF8.self)
        let scoped = try XCTUnwrap(TunnelManager.coldStartPreparationProfileJSON(full, scenarioID: "scenario-a"))
        XCTAssertFalse(scoped.contains(Self.bNewPassword))
        func generate(_ json: String) -> TunnelManager.StartSession? {
            let result = TunnelManager.generateStartSession(
                profileJSON: json, server: Self.aServer, basePath: basePath,
                scenarioID: "scenario-a", scenarioName: "A", cachedOnly: true
            )
            guard case .success(let session) = result else {
                XCTFail("generation failed: \(result)")
                return nil
            }
            return session
        }
        let fromFull = try XCTUnwrap(generate(full))
        let fromScoped = try XCTUnwrap(generate(scoped))
        XCTAssertNotEqual(fromFull.configJSON, "{}", "needs a ready config to compare")
        XCTAssertEqual(fromScoped.configJSON, fromFull.configJSON)
        XCTAssertEqual(fromScoped.parameters, fromFull.parameters)
    }

    /// 冷启动可能用到的线路一条不少：默认出口、绑定出口、远程规则（含规则组条件）的下载线路、线路组成员（含嵌套）。
    func testColdStartLineSetKeepsFetchLinesAndGroupMembers() {
        var profile = Profile.bootstrap()
        profile.lines += [
            Line(id: "fetch", name: "Fetch", type: "trojan", trojanServer: "fetch.fixture.invalid", trojanPassword: "fetch-pass"),
            Line(id: "inner-fetch", name: "Inner fetch", type: "trojan", trojanServer: "inner.fixture.invalid", trojanPassword: "inner-pass"),
            Line(id: "leaf", name: "Leaf", type: "trojan", trojanServer: "leaf.fixture.invalid", trojanPassword: "leaf-pass"),
            Line(id: "other", name: "Other", type: "trojan", trojanServer: "other.fixture.invalid", trojanPassword: "other-pass"),
        ]
        var inner = Line(id: "inner-group", name: "Inner", type: "selector")
        inner.groupMembers = ["leaf"]
        var outer = Line(id: "outer-group", name: "Outer", type: "urltest")
        outer.groupMembers = ["inner-group"]
        profile.lines += [inner, outer]
        var group = RuleSet(id: "rule-group", name: "Group", type: "group")
        group.conditions = [RuleSet(id: "inner-remote", name: "Inner remote", type: "url",
                                    url: "https://rules.fixture.invalid/i.srs", fetchLineID: "inner-fetch")]
        profile.ruleSets += [
            RuleSet(id: "remote", name: "Remote", type: "url", url: "https://rules.fixture.invalid/r.srs", fetchLineID: "fetch"),
            group,
        ]
        let scenario = Scenario(id: "s", name: "S", bindings: [
            RuleBinding(ruleSetID: "remote", lineID: "direct"),
            RuleBinding(ruleSetID: "rule-group", lineID: "outer-group"),
        ], defaultLineID: "direct")
        profile.scenarios = [scenario]
        profile.activeScenarioID = "s"

        XCTAssertEqual(profile.coldStartLineIDs(for: scenario),
                       ["direct", "fetch", "inner-fetch", "outer-group", "inner-group", "leaf"])
        let scoped = try? XCTUnwrap(profile.coldStartPreparationProfile(for: "s"))
        XCTAssertEqual(scoped?.lines.first { $0.id == "leaf" }?.trojanPassword, "leaf-pass")
        XCTAssertEqual(scoped?.lines.first { $0.id == "fetch" }?.trojanPassword, "fetch-pass")
        XCTAssertEqual(scoped?.lines.first { $0.id == "other" }?.trojanPassword, "")
        XCTAssertEqual(scoped?.lines.first { $0.id == "other" }?.trojanServer, "")
        XCTAssertNil(profile.coldStartPreparationProfile(for: "missing"))
    }

    /// 没用到的订阅：去掉订阅地址和其中线路的连接信息；用到的订阅原样保留。
    func testUnusedSubscriptionsLoseTheirSecrets() {
        var profile = Profile.bootstrap()
        var used = Subscription(id: "used", name: "Used", url: "https://sub.fixture.invalid/used?token=used-token")
        used.lines = [Line(id: "u1", name: "U1", type: "trojan", trojanServer: "u1.fixture.invalid", trojanPassword: "u1-pass")]
        var unused = Subscription(id: "unused", name: "Unused", url: "https://sub.fixture.invalid/unused?token=unused-token")
        unused.lines = [Line(id: "n1", name: "N1", type: "trojan", trojanServer: "n1.fixture.invalid", trojanPassword: "n1-pass")]
        profile.subscriptions = [used, unused]
        profile.scenarios = [Scenario(id: "s", name: "S", defaultLineID: "", defaultSubscriptionID: "used")]
        profile.activeScenarioID = "s"

        let scoped = profile.coldStartPreparationProfile(for: "s")
        XCTAssertEqual(scoped?.subscriptions.first { $0.id == "used" }, used)
        let stripped = scoped?.subscriptions.first { $0.id == "unused" }
        XCTAssertEqual(stripped?.url, "")
        XCTAssertEqual(stripped?.lines.first?.trojanPassword, "")
        XCTAssertEqual(stripped?.lines.first?.id, "n1")
    }
}
