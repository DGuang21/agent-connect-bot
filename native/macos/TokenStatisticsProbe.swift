import Foundation
import SQLite3

@MainActor enum TokenStatisticsProbe {
    static func run() {
        if CommandLine.arguments.contains("--statistics-pricing-probe") {
            do {
                let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Agent Connect Native/token-usage-v1.json")
                // Read-only: prefer the SQLite store; fall back to an unmigrated JSON archive.
                let database = file.deletingPathExtension().appendingPathExtension("sqlite")
                let archive = FileManager.default.fileExists(atPath: database.path) ? try TokenStore(url: database).load() : try JSONDecoder().decode(TokenArchive.self, from: Data(contentsOf: file))
                let rows = archive.records.filter { $0.provider == "kimi" }, summary = TokenSummary.make(rows, period: .all, aliases: TokenModels.configured())
                let output: [String: Any] = ["scope": "own-kimi-statistics-cache", "records": rows.count, "tokens": summary.total, "pricedTokens": summary.pricedTokens, "estimatedUSD": summary.pricing.value, "midpointTokens": summary.pricing.unsplitTokens, "basis": summary.pricing.basis, "models": summary.models.map { ["name": $0.name, "estimate": $0.pricing.amount, "basis": $0.pricing.basis, "coverage": $0.pricedTokens / max(1, $0.total)] as [String: Any] }]
                print(try jsonText(output)); exit(summary.pricedTokens == summary.total ? 0 : 1)
            } catch { print("Pricing probe failed: " + error.localizedDescription); exit(1) }
        }
        if CommandLine.arguments.contains("--statistics-probe") {
            let bundleIDs = RunningAgents.bundleIDs()
            DispatchQueue.global(qos: .utility).async {
                let start = Date(), running = (try? RunningAgents.read(bundleIDs: bundleIDs)) ?? []
                let value = TokenHistory.readSummaries(previous: [:], running: running)
                let summary = TokenSummary.make(value.records, period: .all)
                let output: [String: Any] = ["mode": "agent-summaries-only", "records": value.records.count, "sources": value.sources.count, "providers": Array(Set(value.records.map(\.provider))).sorted(), "clients": value.statuses.map { ["name": $0.name, "state": $0.state] }, "models": summary.models.count, "unattributedTokens": summary.unattributed, "sessionModelTokens": summary.models.reduce(0) { $0 + $1.sessionModelTokens }, "errors": value.errors, "durationSeconds": Date().timeIntervalSince(start), "positiveTotal": summary.total > 0]
                print((try? jsonText(output)) ?? "{}"); exit(value.records.isEmpty ? 1 : 0)
            }
            RunLoop.main.run(); return
        }
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("usage-fixture-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: directory) }
            let rows = [
                TokenRecord(id: "one", provider: "codex", session: "s", agentID: "local", agentName: "Local", channel: "本机 Agent", model: "one", input: 100, output: 10, cached: 80, total: 110, timestamp: 1795773600, source: "local:fixture", kind: "event"),
                TokenRecord(id: "two", provider: "codex", session: "s", agentID: "local", agentName: "Local", channel: "本机 Agent", model: "two", input: 50, output: 20, cached: 40, total: 70, timestamp: 1795774200, source: "local:fixture", kind: "event")
            ]
            var remote = rows[0]; remote.id = "snapshot"; remote.source = "protocol"; remote.kind = "snapshot"; remote.total = 180; remote.timestamp = nil
            guard TokenSummary.make(rows + [remote], period: .all).total == 180 else { throw appError("Local/remote deduplication failed") }
            let store = TokenStatistics(file: directory.appendingPathComponent("store.json")); store.ingest(rows); store.ingest(rows)
            guard store.records.count == 2, store.total == 0 else { throw appError("Replay deduplication / inactive local scope failed") }
            let now = Date(timeIntervalSince1970: 1795777200)
            guard TokenSummary.make([remote], period: .today, now: now).total == 0, TokenSummary.make([remote], period: .all, now: now).undated == 180 else { throw appError("Undated attribution failed") }
            var streamed = AIStreamAccumulator(); try streamed.consume("{\"model\":\"actual-model\",\"choices\":[{\"delta\":{\"content\":\"OK\"}}]}"); try streamed.consume("{\"choices\":[],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":2,\"total_tokens\":12}}")
            let completion = try streamed.completion()
            guard completion.tokens == 12, completion.resolvedModel == "actual-model" else { throw appError("Usage-only SSE frame failed") }
            let dbFile = directory.appendingPathComponent("state.sqlite"); var db: OpaquePointer?
            guard sqlite3_open(dbFile.path, &db) == SQLITE_OK else { throw appError("Fixture DB failed") }
            sqlite3_exec(db, "CREATE TABLE threads(id TEXT, tokens_used INTEGER); INSERT INTO threads VALUES('s',180),('empty',0)", nil, nil, nil); sqlite3_close(db)
            let indexed = try TokenQuickSources.codex(dbFile)
            guard indexed.count == 1, indexed[0].total == 180, indexed[0].model == "未归属模型", TokenSummary.make(indexed + [remote], period: .all).total == 180, TokenSummary.make(indexed + rows, period: .all).total == 180 else { throw appError("Quick index deduplication failed") }
            sqlite3_open(dbFile.path, &db); sqlite3_exec(db, "ALTER TABLE threads ADD COLUMN model TEXT; UPDATE threads SET model='openai/gpt-6.2-sol'", nil, nil, nil); sqlite3_close(db)
            let named = try TokenQuickSources.codex(dbFile)
            var unnamed = remote; unnamed.model = "未归属模型"
            let attributed = TokenSummary.make(named + [unnamed], period: .all)
            guard named[0].model == "openai/gpt-6.2-sol", named[0].modelBasis == "session", attributed.total == 180, attributed.models.first?.name == "gpt-6.2-sol", attributed.models.first?.sessionModelTokens == 180, attributed.pricedTokens == 180, attributed.pricing.unsplitTokens == 70, attributed.pricing.sessionTokens == 180, abs(attributed.pricing.lower - 0.000155) < 1e-9, abs(attributed.pricing.upper - 0.000848) < 1e-9, attributed.unattributed == 0 else { throw appError("Session model enrichment / retained split price range failed") }
            let totalOnly = TokenSummary.make(named, period: .all)
            guard totalOnly.pricing.unsplitTokens == 180, abs(totalOnly.pricing.lower - 0.000018) < 1e-9, abs(totalOnly.pricing.upper - 0.0018) < 1e-9 else { throw appError("Total-only price range failed") }
            guard TokenSummary.make(named + [remote], period: .all).models.first?.name == "one" else { throw appError("Explicit usage model was overwritten by session metadata") }
            var kimi = rows[0]; kimi.id = "kimi-usage"; kimi.provider = "kimi"; kimi.model = "未归属模型"; kimi.source = "protocol"
            store.ingest([kimi]); store.receive("usageModel", ["provider": "kimi", "session": "s", "agentID": "local", "model": "k3"])
            guard let matched = store.records.first(where: { $0.id == kimi.id }), matched.model == "k3", matched.modelBasis == "session", let kimiCost = TokenPricing.cost(matched, model: "kimi-k3"), abs(kimiCost - 0.000234) < 1e-9 else { throw appError("Kimi current-session model estimate failed") }
            kimi.id = "later-kimi-usage"; store.ingest([kimi])
            guard store.records.first(where: { $0.id == kimi.id })?.model == "k3" else { throw appError("Kimi usage did not reuse session model") }
            var batchKimi = kimi; batchKimi.id = "batch-kimi"; batchKimi.agentID = "[\"kimi\",\"remote1\"]"
            var anotherKimi = batchKimi; anotherKimi.id = "another-kimi"; anotherKimi.agentID = "[\"kimi\",\"remote2\"]"
            store.ingest([batchKimi, anotherKimi])
            guard TokenStatistics.kimiModelTargets([batchKimi, batchKimi, anotherKimi, kimi]).count == 2 else { throw appError("Kimi model targets must be missing, deduplicated and device scoped") }
            store.receive("usageModels", ["models": [["provider": "kimi", "session": "s", "agentID": batchKimi.agentID, "model": "gateway/claude-opus-5.5"]]])
            guard store.records.first(where: { $0.id == batchKimi.id })?.model == "gateway/claude-opus-5.5", store.records.first(where: { $0.id == anotherKimi.id })?.model == "未归属模型", store.kimiModelTargets.count == 1 else { throw appError("Batch metadata crossed device boundaries or was not applied") }
            var advanced = indexed[0]; advanced.total = 200
            guard TokenSummary.make([advanced] + rows, period: .all).total == 200, TokenSummary.make([advanced] + rows, period: .all).undated == 20 else { throw appError("Quick index incremental remainder failed") }
            let cacheFile = directory.appendingPathComponent("claude.json")
            try jsonText(["lastComputedDate": "2026-11-20", "firstSessionDate": "2026-01-01T00:00:00Z", "modelUsage": ["one": ["inputTokens": 5, "cacheReadInputTokens": 6, "cacheCreationInputTokens": 7, "outputTokens": 8]]]).write(to: cacheFile, atomically: true, encoding: .utf8)
            let cached = try TokenQuickSources.claude(cacheFile)
            var before = cached[0]; before.id = "before"; before.kind = "event"; before.source = "protocol"; before.timestamp = cached[0].timestamp! - 10
            var after = before; after.id = "after"; after.timestamp = cached[0].timestamp! + 10
            guard cached[0].input == 18, cached[0].total == 26, TokenSummary.make(cached + [before, after], period: .all).total == 52 else { throw appError("Claude cache cutoff failed") }
            guard TokenModels.resolve("gateway/Claude-Sonnet-5-5", provider: "hermes") == "claude-sonnet-5.5",
                  TokenModels.resolve("claude-5-fable", provider: "claude") == "claude-fable-5",
                  TokenModels.resolve("deepseek-v4-flash", provider: "opencode") == "deepseek-flash",
                  TokenModels.resolve("custom", provider: "kimi", aliases: ["kimi|custom": "gpt-6.2-sol"]) == "gpt-6.2-sol",
                  TokenModels.resolve("custom", provider: "claude", aliases: ["kimi|custom": "gpt-6.2-sol"]) == "custom",
                  TokenModels.resolve("gpt-6.2-sol-fast", provider: "codex") == "gpt-6.2-sol-fast" else { throw appError("Model alias resolution failed") }
            var priced = rows[0]; priced.model = "claude-opus-5"; priced.input = 1_000_000; priced.output = 100_000; priced.cached = 500_000; priced.cacheWrite = 100_000; priced.total = 1_100_000
            guard let amount = TokenPricing.cost(priced, model: priced.model), abs(amount - 5.375) < 0.000001,
                  abs((TokenPricing.cost(indexed[0], model: "gpt-6.2-sol") ?? 0) - 0.000909) < 1e-9,
                  TokenPricing.cost(priced, model: "private-routing-name") == nil else { throw appError("Price buckets / missing model failed") }
            var sessionPriced = priced; sessionPriced.id = "session-priced"; sessionPriced.modelBasis = "session"; sessionPriced.source = "protocol"; sessionPriced.provider = "kimi"; sessionPriced.model = "gateway/claude-opus-5"
            let combined = TokenSummary.make([priced, sessionPriced], period: .all)
            guard abs(combined.cost - 10.75) < 1e-9, combined.pricedTokens == 2_200_000, combined.pricing.sessionTokens == 1_100_000, abs(combined.pricing.sessionLower - 5.375) < 1e-9, combined.pricing.unsplitTokens == 0, combined.pricing.basis == "含按当前会话模型估算", combined.models.count == 1,
                  abs(combined.agents.reduce(0) { $0 + $1.pricing.lower } - combined.pricing.lower) < 1e-9, abs(combined.channels.reduce(0) { $0 + $1.pricing.upper } - combined.pricing.upper) < 1e-9 else { throw appError("Mixed model basis / estimate aggregation failed") }
            var partial = matched; partial.total = 120
            guard let range = TokenPricing.estimate(partial, model: "kimi-k3"), range.unsplitTokens == 10, abs(range.lower - 0.000237) < 1e-9, abs(range.upper - 0.000384) < 1e-9 else { throw appError("Partial split price range failed") }
            guard abs(range.value - 0.0003105) < 1e-9, abs(totalOnly.cost - 0.000909) < 1e-9,
                  TokenPricing.amount(10, 90) == "≈ " + TokenPricing.money(50), !TokenPricing.amount(10, 90).contains("–") else { throw appError("Midpoint amount / partial split estimate failed") }
            var laterIndex = named[0]; laterIndex.total = 220
            let retained = TokenSummary.make([laterIndex, remote], period: .all)
            guard retained.total == 220, retained.input == remote.input, retained.output == remote.output, retained.cached == remote.cached else { throw appError("Newer index discarded known protocol split") }
            var correction = kimi; correction.id = "split-correction"; correction.input = 0; correction.output = 0; correction.cached = 0; correction.kind = "snapshot"
            store.ingest([correction]); correction.input = 100; correction.output = 10; correction.cached = 80; store.ingest([correction])
            guard store.records.first(where: { $0.id == correction.id })?.input == 100 else { throw appError("Same-total split correction was dropped") }
            correction.total = 200; correction.input = 0; correction.output = 0; correction.cached = 0; store.ingest([correction])
            guard store.records.first(where: { $0.id == correction.id })?.cached == 80 else { throw appError("Index refresh discarded retained split") }
            partial.total = 50; guard TokenPricing.estimate(partial, model: "kimi-k3") == nil else { throw appError("Inconsistent token split was priced") }
            partial = matched; partial.cacheWrite = .nan; guard TokenPricing.estimate(partial, model: "kimi-k3") == nil else { throw appError("Nonfinite cache write was priced") }
            guard TokenModels.resolve("slax/gpt-6.2-astra-fast", provider: "kimi") == "gpt-6.2-astra-fast", TokenPricing.byModel["gpt-6.2-astra-fast"]?.input == 16, TokenPricing.byModel["gpt-6-astra-fast"]?.output == 100 else { throw appError("Fast aliases must use official Fast rates") }
            var alias1 = priced; alias1.id = "alias1"; alias1.model = "claude-sonnet-5-5"; alias1.source = "direct"; alias1.provider = "assistant"
            var alias2 = alias1; alias2.id = "alias2"; alias2.model = "anthropic/claude-sonnet-5.5"
            let merged = TokenSummary.make([alias1, alias2, indexed[0]], period: .all)
            guard merged.models.count == 1, merged.models.first?.aliases.count == 2, merged.pricedTokens == 2_200_000, merged.unattributed == 180 else { throw appError("Alias grouping and coverage failed") }
            let configRoot = directory.appendingPathComponent("config"); try FileManager.default.createDirectory(at: configRoot.appendingPathComponent(".kimi-code"), withIntermediateDirectories: true)
            try "[models.\"my-alias\"]\nmodel = \"gpt-6.2-sol\"\n".write(to: configRoot.appendingPathComponent(".kimi-code/config.toml"), atomically: true, encoding: .utf8)
            guard TokenModels.configured(home: configRoot)["kimi|my-alias"] == "gpt-6.2-sol" else { throw appError("Client model mapping failed") }
            let dshDirectory = directory.appendingPathComponent("dsh-projections")
            try FileManager.default.createDirectory(at: dshDirectory, withIntermediateDirectories: true)
            var dshFixture: [String: Any] = ["version": 7, "record": ["identity": ["formatVersion": 3, "createdAt": 1, "isSeeded": false, "inheritedEventCount": 0], "rows": ["tokenUsage": ["ver": 2, "seq": 10, "val": ["totals": ["uncachedInputTokens": 10, "outputTokens": 5, "cacheReadTokens": 80, "cacheWriteTokens": 5]]], "modelSelection": ["ver": 3, "seq": 10, "val": ["lastUsed": ["model": "deepseek-v4-flash"]]]]]]
            let dshFile = dshDirectory.appendingPathComponent("session.json")
            try jsonText(dshFixture).write(to: dshFile, atomically: true, encoding: .utf8)
            let dshResult = try DSHUsage.read(dshDirectory, previous: [:])
            guard let dshRow = dshResult.records.first, dshRow.total == 100, dshRow.input == 95, dshRow.cached == 80, dshRow.cacheWrite == 5, dshRow.modelBasis == "session", dshRow.timestamp == nil else { throw appError("DSH native projection accounting failed") }
            guard try DSHUsage.read(dshDirectory, previous: dshResult.files).sources.isEmpty else { throw appError("DSH unchanged summary was reread") }
            var event = dshRow; event.id = "dsh-event"; event.source = "protocol"; event.kind = "event"; event.total = 70; event.input = 65; event.output = 5; event.cached = 60
            var live = dshRow; live.id = "dsh-acp"; live.source = "protocol:acp"; live.total = 110; live.input = 105
            guard TokenSummary.make([dshRow, event, live], period: .all).total == 110 else { throw appError("ACP / native projection / events double counted") }
            var ledger = event; ledger.provider = "hermes"; ledger.source = "local:ledger"; ledger.kind = "snapshot"
            var acp = live; acp.provider = "hermes"
            guard TokenSummary.make([ledger, acp], period: .all).total == 110 else { throw appError("Hermes ACP and model ledger double counted") }
            dshFixture["record"] = ["identity": ["formatVersion": 3, "createdAt": 1, "isSeeded": true], "rows": [:]]
            guard try DSHUsage.record(JSONSerialization.data(withJSONObject: dshFixture), session: "fork") == nil else { throw appError("DSH fork inherited usage was double counted") }
            dshFixture["version"] = 999
            do { _ = try DSHUsage.record(JSONSerialization.data(withJSONObject: dshFixture), session: "new"); throw appError("Future DSH cache was accepted") } catch let error as NSError { if error.localizedDescription == "Future DSH cache was accepted" { throw error } }
            let processes: [RunningAgents.Entry] = [
                .init(pid: 10, parent: 1, executable: "/Applications/Agent Connect.app/Contents/MacOS/Agent Connect"),
                .init(pid: 11, parent: 10, executable: "/usr/local/bin/claude"),
                .init(pid: 12, parent: 11, executable: "/usr/bin/python3", arguments: ["python3", "/bin/hermes-acp"]),
                .init(pid: 20, parent: 1, executable: "/usr/local/bin/codex"),
                .init(pid: 21, parent: 1, executable: "/usr/bin/python3", arguments: ["python3", "-m", "hermes_cli.main"]),
                .init(pid: 22, parent: 1, executable: "/usr/bin/node", arguments: ["node", "/app/unrelated.js", "opencode"])
            ]
            let running = RunningAgents.detect(processes, bundleIDs: ["com.kimi.code.desktop"], ownPID: 10)
            guard running == ["codex-local", "kimi-local", "hermes"], !TokenScope.includes(priced, running: [], remote: []),
                  TokenScope.includes(rows[0], running: running, remote: []) else { throw appError("Running process / helper exclusion failed") }
            var remoteOnly = rows[0]; remoteOnly.channel = "远程 Agent"; remoteOnly.agentID = "remote-mac"
            guard TokenScope.includes(remoteOnly, running: [], remote: ["remote-mac"]), !TokenScope.includes(remoteOnly, running: running, remote: []) else { throw appError("Remote discovery scope failed") }
            let closed = TokenHistory.readSummaries(previous: [:], running: [])
            guard closed.records.isEmpty, closed.statuses.isEmpty, closed.sources.isEmpty else { throw appError("Closed clients were read") }
            guard !RunningAgents.detect(Array(processes.prefix(3)), bundleIDs: [], ownPID: 10).contains("hermes") else { throw appError("Descendant ACP process leaked into presence") }
            print("{\"statisticsSelftest\":true,\"cumulative\":true,\"modelSwitch\":true,\"replayDedup\":true,\"remoteDedup\":true,\"dateAttribution\":true,\"streamUsage\":true}"); exit(0)
        } catch { print("Statistics selftest failed: " + error.localizedDescription); exit(1) }
    }
}
