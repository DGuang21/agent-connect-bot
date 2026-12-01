import Foundation
import SwiftUI

struct TokenRecord: Codable, Identifiable {
    var id: String
    var provider: String
    var session: String
    var agentID: String
    var agentName: String
    var channel: String
    var model: String
    var input: Double
    var output: Double
    var cached: Double
    var total: Double
    var timestamp: Double?
    var start: Double?
    var source: String
    var kind: String
    var cacheWrite: Double?
    // Session metadata can estimate API-equivalent cost, with explicit attribution.
    var modelBasis: String?
    var valid: Bool { !id.isEmpty && [input, output, cached, total].allSatisfy { $0.isFinite && $0 >= 0 && $0 < 1e16 } && total > 0 }
    var sessionKey: String { provider + "/" + session }
}
struct TokenSourceState: Codable, Identifiable, Equatable {
    var id: String
    var provider: String
    var name: String
    var state: String
    var detail: String
    var remote: Bool
    var updated: Double?
}
struct TokenArchive: Codable {
    var version = 1
    var records: [TokenRecord] = []
    var files: [String: String] = [:]
    var checkpoints: [String: String] = [:]
    var sessionModels: [String: String]?
}
struct TokenBreakdown: Identifiable {
    let id: String
    var name: String
    var provider: String
    var total: Double = 0
    var input: Double = 0
    var output: Double = 0
    var cached: Double = 0
    var sessions = Set<String>()
    var pricing = TokenCostTotals()
    var cost: Double { pricing.value }
    var pricedTokens: Double { pricing.tokens }
    var aliases = Set<String>()
    var sessionModelTokens: Double = 0
}
enum TokenPeriod: String, CaseIterable, Identifiable {
    case today = "今天", week = "7 天", month = "30 天", all = "全部"
    var id: Self { self }
    func beginning(_ now: Date = Date()) -> Date? {
        let today = Calendar.current.startOfDay(for: now)
        switch self { case .today: return today; case .week: return Calendar.current.date(byAdding: .day, value: -6, to: today); case .month: return Calendar.current.date(byAdding: .day, value: -29, to: today); case .all: return nil }
    }
}
struct TokenSummary {
    var total: Double = 0, input: Double = 0, output: Double = 0, cached: Double = 0, undated: Double = 0
    var channels: [TokenBreakdown] = [], agents: [TokenBreakdown] = [], models: [TokenBreakdown] = []
    var days: [(date: Date, total: Double)] = []
    var sessions = Set<String>()
    var calls = 0
    var pricing = TokenCostTotals()
    var cost: Double { pricing.value }
    var pricedTokens: Double { pricing.tokens }
    var unattributed: Double = 0
    var sourceTotals: [String: Double] = [:]
    static func effective(_ records: [TokenRecord]) -> [TokenRecord] {
        let records = cumulativeRemainders(records)
        let modelReferences = Dictionary(grouping: records.filter { $0.provider == "codex" && $0.kind == "snapshot" && $0.model != "未归属模型" && !$0.model.isEmpty }, by: \.sessionKey).compactMapValues { $0.sorted { $0.total > $1.total }.first }
        let detailed = Dictionary(grouping: records.filter { $0.provider == "codex" && $0.source.hasPrefix("local:") }, by: \.sessionKey)
        let snapshotRows = Dictionary(grouping: records.filter { $0.provider == "codex" && $0.kind == "snapshot" }, by: \.sessionKey)
        let snapshots = snapshotRows.compactMapValues { $0.sorted { a, b in a.total != b.total ? a.total > b.total : a.input + a.output != b.input + b.output ? a.input + a.output > b.input + b.output : a.id < b.id }.first?.id }
        let cutoffs = Dictionary(grouping: records.filter { $0.source == "summary:claude-cache" }, by: \.model).compactMapValues { $0.compactMap(\.timestamp).max() }
        return records.compactMap { original in
            var row = original
            guard row.valid else { return nil }
            if row.kind == "snapshot" && row.provider == "codex" {
                guard snapshots[row.sessionKey] == row.id else { return nil }
                if row.model == "未归属模型", let reference = modelReferences[row.sessionKey] { row.model = reference.model; row.modelBasis = reference.modelBasis }
                // A newer database counter must not discard an already observed
                // protocol split. Keep that known portion and estimate only its tail.
                if let split = snapshotRows[row.sessionKey]?.filter({ $0.valid && $0.input + $0.output <= row.total && $0.input + $0.output > row.input + row.output }).max(by: { $0.input + $0.output < $1.input + $1.output }) {
                    row.input = split.input; row.output = split.output; row.cached = split.cached; row.cacheWrite = split.cacheWrite
                }
                if let detail = detailed[row.sessionKey] {
                    row.total -= detail.reduce(0) { $0 + $1.total }; guard row.total > 0 else { return nil }
                    row.input = max(0, row.input - detail.reduce(0) { $0 + $1.input }); row.output = max(0, row.output - detail.reduce(0) { $0 + $1.output }); row.cached = min(row.input, max(0, row.cached - detail.reduce(0) { $0 + $1.cached }))
                    row.timestamp = nil; row.start = nil
                    if row.modelBasis != "session" { row.model = "未归属模型" }
                }
            }
            if row.provider == "claude", row.kind == "event", let cutoff = cutoffs[row.model], let date = row.timestamp, date <= cutoff { return nil }
            // Repair older cached DSH rows using their authoritative aggregate.
            if row.provider == "deepseek", row.total > row.input + row.output { row.input = row.total - row.output }
            return row
        }
    }
    // Native per-model ledgers / observed events are detail within a session
    // snapshot, not additional spend. Only retain a snapshot's uncovered tail.
    static func cumulativeRemainders(_ records: [TokenRecord]) -> [TokenRecord] {
        func cumulative(_ r: TokenRecord) -> Bool { r.source == "protocol:acp" || r.source == DSHUsage.source }
        func key(_ r: TokenRecord) -> String { r.agentID + "/" + r.sessionKey }
        let groups = Dictionary(grouping: records.filter { $0.valid && cumulative($0) }, by: key)
        let details = Dictionary(grouping: records.filter { $0.valid && !cumulative($0) }, by: key)
        let selected = groups.compactMapValues { $0.sorted { a, b in a.total != b.total ? a.total > b.total : a.source == DSHUsage.source && b.source != DSHUsage.source }.first?.id }
        return records.compactMap { original in
            guard cumulative(original) else { return original }
            let identity = key(original)
            guard selected[identity] == original.id else { return nil }
            var row = original
            if let detail = details[identity] {
                row.total -= detail.reduce(0) { $0 + $1.total }; guard row.total > 0 else { return nil }
                row.input = max(0, row.input - detail.reduce(0) { $0 + $1.input }); row.output = max(0, row.output - detail.reduce(0) { $0 + $1.output })
                row.cached = min(row.input, max(0, row.cached - detail.reduce(0) { $0 + $1.cached }))
                row.cacheWrite = max(0, (row.cacheWrite ?? 0) - detail.reduce(0) { $0 + ($1.cacheWrite ?? 0) })
                if row.input + row.output > row.total { row.input = 0; row.output = 0; row.cached = 0; row.cacheWrite = 0 }
            }
            return row
        }
    }
    static func make(_ records: [TokenRecord], period: TokenPeriod, now: Date = Date(), aliases: [String: String] = [:]) -> TokenSummary {
        var summary = TokenSummary(), channels: [String: TokenBreakdown] = [:], agents: [String: TokenBreakdown] = [:], models: [String: TokenBreakdown] = [:], daily: [Date: Double] = [:]
        let begin = period.beginning(now)?.timeIntervalSince1970, calendar = Calendar.current
        // Normalize aliases before cache/event overlap reconciliation.
        var resolved: [String: String] = [:]
        let normalized = records.map { original -> TokenRecord in
            var row = original; let key = row.provider + "|" + row.model
            if resolved[key] == nil { resolved[key] = TokenModels.resolve(row.model, provider: row.provider, aliases: aliases) }
            row.model = resolved[key]!; return row
        }
        let rawNames = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.model) })
        for row in effective(normalized) {
            let inPeriod = begin == nil || (row.timestamp != nil && row.timestamp! >= begin! && (row.kind != "snapshot" || (row.start != nil && row.start! >= begin!)))
            guard inPeriod, row.timestamp == nil || row.timestamp! <= now.timeIntervalSince1970 else { continue }
            let estimate = TokenPricing.estimate(row, model: row.model)
            if let estimate { summary.pricing.add(estimate, row: row) }
            summary.total += row.total; summary.input += row.input; summary.output += row.output; summary.cached += row.cached; if !row.session.hasPrefix("summary:") { summary.sessions.insert(row.sessionKey) }; if row.kind == "event" { summary.calls += 1 }
            func add(_ table: inout [String: TokenBreakdown], key: String, name: String) {
                var value = table[key] ?? TokenBreakdown(id: key, name: name, provider: row.provider)
                if let estimate { value.pricing.add(estimate, row: row) }
                value.aliases.insert(rawNames[row.id] ?? row.model)
                if row.modelBasis == "session" { value.sessionModelTokens += row.total }
                value.total += row.total; value.input += row.input; value.output += row.output; value.cached += row.cached; value.sessions.insert(row.sessionKey); table[key] = value
            }
            add(&channels, key: row.channel, name: row.channel)
            add(&agents, key: row.agentID, name: row.agentName)
            if row.model == "未归属模型" { summary.unattributed += row.total }
            else { add(&models, key: row.model, name: row.model) }
            if let time = row.timestamp, row.kind == "event" || row.start.map({ calendar.isDate(Date(timeIntervalSince1970: $0), inSameDayAs: Date(timeIntervalSince1970: time)) }) == true {
                daily[calendar.startOfDay(for: Date(timeIntervalSince1970: time)), default: 0] += row.total
            } else { summary.undated += row.total }
        }
        // Per-client cards retain their own observed counters; the headline is
        // deduplicated across local/remote views of the same Codex session.
        for (agent, rows) in Dictionary(grouping: normalized, by: \.agentID) {
            summary.sourceTotals[agent] = effective(rows).filter { row in
                (row.timestamp == nil || row.timestamp! <= now.timeIntervalSince1970) && (begin == nil || (row.timestamp != nil && row.timestamp! >= begin! && (row.kind != "snapshot" || (row.start != nil && row.start! >= begin!))))
            }.reduce(0) { $0 + $1.total }
        }
        summary.channels = channels.values.sorted { $0.total > $1.total }; summary.agents = agents.values.sorted { $0.total > $1.total }; summary.models = models.values.sorted { $0.total > $1.total }
        let length = period == .week ? 7 : period == .today ? 1 : 30
        summary.days = (0..<length).reversed().compactMap { offset in calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: now)).map { ($0, daily[$0] ?? 0) } }
        return summary
    }
}

@MainActor @Observable final class TokenStatistics {
    private(set) var records: [TokenRecord] = []
    private(set) var visibleRecords: [TokenRecord] = []
    private(set) var runningLocal = Set<String>()
    @ObservationIgnored private var presenceTask: Task<Void, Never>?
    var scanning = false
    var lastScan: Date?
    var lastReadDuration: Double?
    var notice: String?
    var remoteRunning = false
    var remoteDone = 0
    var remoteTotal = 0
    var remoteFailures = 0
    var sources: [TokenSourceState] = []
    @ObservationIgnored private var localProtocolSources: [String: TokenSourceState] = [:]
    var aliases: [String: String] = [:]
    var revision = 0
    @ObservationIgnored private var overrides = UserDefaults.standard.dictionary(forKey: "statistics.modelAliases") as? [String: String] ?? [:]
    func mapModel(provider: String, raw: String, target: String?) {
        overrides[provider + "|" + raw] = target
        UserDefaults.standard.set(overrides, forKey: "statistics.modelAliases")
        aliases = TokenModels.configured().merging(overrides) { _, new in new }; revision += 1
    }
    // No sidebar consumes a live total. Derive it only when explicitly needed;
    // chart aggregation runs separately off the main thread while visible.
    var total: Double { TokenSummary.effective(visibleRecords).reduce(0) { $0 + $1.total } }
    @ObservationIgnored private var archive = TokenArchive()
    @ObservationIgnored private var index: [String: TokenRecord] = [:]
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var writable = true
    @ObservationIgnored private var active = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    // Ids changed or removed since the last save; only these rows are written.
    @ObservationIgnored private var dirty = Set<String>()
    @ObservationIgnored private var removedIDs = Set<String>()
    private let store: TokenStore
    private let queue = DispatchQueue(label: "agent-connect.usage", qos: .utility)
    private let file: URL
    var checkpoints: [String: String] { archive.checkpoints }
    var kimiModelTargets: [[String: String]] { Self.kimiModelTargets(records) }
    var usageRequest: [String: Any] {
        let local = runningLocal.contains("codex-local") ? records.filter { $0.source == "summary:codex-db" }.map { ["session": $0.session, "total": $0.total, "model": $0.model] as [String: Any] } : []
        return ["kimiSessions": kimiModelTargets, "localCodexRows": local]
    }
    static func kimiModelTargets(_ records: [TokenRecord]) -> [[String: String]] {
        var seen = Set<String>()
        return records.compactMap { row in
            guard row.provider == "kimi", row.model == "未归属模型", let data = row.agentID.data(using: .utf8), let id = try? JSONDecoder().decode([String].self, from: data), id.count == 2, id[0] == "kimi", seen.insert(row.agentID + "/" + row.session).inserted else { return nil }
            return ["device": id[1], "session": row.session]
        }
    }
    init(file: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Agent Connect Native/token-usage-v1.json")) {
        self.file = file
        store = TokenStore(url: file.deletingPathExtension().appendingPathExtension("sqlite"))
    }
    func waitUntilLoaded() async {
        start()
        while !loaded && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(40)) }
    }
    func start() {
        guard !started else { return }; started = true; scanning = true
        let url = file, store = store
        queue.async {
            let result = Result { () -> TokenArchive in
                _ = try store.migrate(from: url)
                return try store.load()
            }
            Task { @MainActor in
                self.scanning = false
                switch result {
                case .success(var saved): for row in saved.records where row.valid && self.index[row.id] == nil { self.index[row.id] = row }; saved.records = []; self.archive = saved
                case .failure(let error): self.writable = false; self.notice = "已保留原统计文件，暂停覆盖：" + error.localizedDescription
                }
                self.loaded = true; self.publish(); if self.active { self.refresh() }
            }
        }
    }
    func setActive(_ value: Bool) {
        active = value; presenceTask?.cancel(); presenceTask = nil
        guard value else { return }
        start(); refresh()
        presenceTask = Task { [weak self] in
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(5)); guard !Task.isCancelled else { return }; self?.refresh() }
        }
    }
    @discardableResult func ingest(_ rows: [TokenRecord], publishChanges: Bool = true) -> Bool {
        var changed = false
        for original in rows where original.valid {
            var row = original
            if row.model == "未归属模型", let model = archive.sessionModels?[row.agentID + "/" + row.sessionKey] { row.model = model; row.modelBasis = "session" }
            if let old = index[row.id] {
                if old.source.hasPrefix("local:") && row.source == "protocol" { continue }
                if old.kind == "snapshot" && row.kind == "snapshot" && row.total >= old.total && old.input + old.output > row.input + row.output {
                    row.input = old.input; row.output = old.output; row.cached = old.cached; row.cacheWrite = old.cacheWrite
                }
                if old.total == row.total && old.input == row.input && old.output == row.output && old.cached == row.cached && old.model == row.model && old.modelBasis == row.modelBasis && old.source == row.source && old.cacheWrite == row.cacheWrite && old.agentID == row.agentID { continue }
                if old.kind == "snapshot" && row.kind == "snapshot" && row.total < old.total { continue }
            }
            index[row.id] = row; dirty.insert(row.id); removedIDs.remove(row.id); changed = true
        }
        if changed && publishChanges { publish(); scheduleSave() }
        return changed
    }
    func receive(_ kind: String, _ value: [String: Any]) {
        if kind == "usageModels", let models = value["models"] as? [[String: Any]] { for reference in models { receive("usageModel", reference) }; return }
        if kind == "usageModel", let provider = value["provider"] as? String, let session = value["session"] as? String, let agent = value["agentID"] as? String, let model = value["model"] as? String, !model.isEmpty {
            let key = agent + "/" + provider + "/" + session
            if archive.sessionModels?[key] != model {
                if archive.sessionModels == nil { archive.sessionModels = [:] }; archive.sessionModels?[key] = model
                let updates = index.values.filter { $0.provider == provider && $0.session == session && $0.agentID == agent && ($0.model == "未归属模型" || $0.modelBasis == "session") }.map { original in var row = original; row.model = model; row.modelBasis = "session"; return row }
                ingest(updates); scheduleSave()
            }
        }
        if kind == "usageRecords", let data = try? JSONSerialization.data(withJSONObject: value["records"] ?? []), let rows = try? JSONDecoder().decode([TokenRecord].self, from: data) { ingest(rows) }
        if kind == "usageSummaryStatus" { remoteRunning = value["running"] as? Bool == true }
        if kind == "usageSources", let data = try? JSONSerialization.data(withJSONObject: value["sources"] ?? []), let rows = try? JSONDecoder().decode([TokenSourceState].self, from: data) {
            let before = Set(sources.filter(\.remote).map(\.id))
            if value["replace"] as? Bool == true, let provider = value["provider"] as? String { sources.removeAll { $0.remote && $0.provider == provider } }
            for row in rows { if !row.remote { localProtocolSources[row.id] = row }; sources.removeAll { $0.id == row.id }; sources.append(row) }
            if before != Set(sources.filter(\.remote).map(\.id)) { publish() }
        }
        if kind == "usageSyncCheckpoint", let key = value["key"] as? String, let revision = value["revision"] as? String { archive.checkpoints[key] = revision; scheduleSave() }
    }
    func refresh() {
        guard loaded, !scanning else { return }; scanning = true
        let fingerprints = archive.files, bundleIDs = RunningAgents.bundleIDs()
        queue.async {
            let began = Date()
            do {
                let running = try RunningAgents.read(bundleIDs: bundleIDs).subtracting(["deepseek"])
                let result = TokenHistory.readSummaries(previous: fingerprints, running: running), configured = TokenModels.configured()
                Task { @MainActor in
                    let nextAliases = configured.merging(self.overrides) { _, new in new }
                    let scopeChanged = running != self.runningLocal || nextAliases != self.aliases
                    if self.runningLocal != running { self.runningLocal = running }
                    if self.aliases != nextAliases { self.aliases = nextAliases }
                    let nextSources = self.sources.filter(\.remote) + result.statuses.map { self.localProtocolSources[$0.id] ?? $0 }
                    if self.sources != nextSources { self.sources = nextSources }
                    if self.writable { self.notice = nil }
                    // A DB's WAL can change without any accounting counters
                    // changing. Diff a complete summary instead of deleting and
                    // reinserting every row, which forced two full aggregations.
                    let changedSources = Set(result.sources), incoming = Set(result.records.map(\.id))
                    let removed = self.index.values.filter { changedSources.contains($0.source) && !incoming.contains($0.id) }.map(\.id)
                    for id in removed { self.index.removeValue(forKey: id); self.dirty.remove(id); self.removedIDs.insert(id) }
                    self.archive.files.merge(result.files) { _, new in new }
                    let recordsChanged = self.ingest(result.records, publishChanges: false)
                    self.lastScan = Date(); self.lastReadDuration = Date().timeIntervalSince(began); self.scanning = false
                    if !result.errors.isEmpty { self.notice = result.errors.joined(separator: "；") }
                    if scopeChanged || recordsChanged || !removed.isEmpty { self.publish() }
                    if !result.sources.isEmpty { self.scheduleSave() }
                }
            } catch { Task { @MainActor in self.scanning = false; self.notice = error.localizedDescription } }
        }
    }
    private func publish() {
        records = Array(index.values)
        let remote = Set(sources.filter(\.remote).map(\.id))
        visibleRecords = records.filter { TokenScope.includes($0, running: runningLocal, remote: remote) }
        revision += 1
    }
    private func scheduleSave() {
        guard loaded, writable else { return }
        saveTask?.cancel(); saveTask = Task {
            try? await Task.sleep(for: .milliseconds(750)); guard !Task.isCancelled else { return }
            let changed = dirty.compactMap { index[$0] }, removed = Array(removedIDs), meta = archive, store = store
            dirty.removeAll(); removedIDs.removeAll()
            queue.async {
                do { try store.save(changed: changed, removed: removed, files: meta.files, checkpoints: meta.checkpoints, sessionModels: meta.sessionModels) }
                catch { Task { @MainActor in
                    // Re-queue so the next save retries these rows.
                    for row in changed where self.index[row.id] != nil { self.dirty.insert(row.id) }; self.removedIDs.formUnion(removed)
                    self.notice = "统计保存失败：" + error.localizedDescription
                } }
            }
        }
    }
}

enum TokenFormat {
    static func compact(_ value: Double) -> String {
        if value >= 1e9 { return String(format: "%.2fB", value / 1e9) }
        if value >= 1e6 { return String(format: "%.2fM", value / 1e6) }
        if value >= 1e3 { return String(format: "%.1fK", value / 1e3) }
        return Int(value).formatted()
    }
}
