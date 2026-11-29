import Foundation

// A round only spends virtual ammunition. It never writes usage or quota data.
struct TokenRangeRound {
    enum Phase { case ready, playing, paused, finished }
    struct Shot { let points: Int; let hit: Bool; let bullseye: Bool; let multiplier: Int }
    static let magazineSize = 40
    let capacity: Int
    let practice: Bool
    var phase: Phase = .ready
    var time = 45.0
    var clip: Int
    var shots = 0
    var hits = 0
    var score = 0
    var combo = 0
    var bestCombo = 0
    var reload = 0.0
    var cooldown = 0.0
    var reserve: Int { max(0, capacity - shots - clip) }
    var accuracy: Int { shots == 0 ? 0 : Int((Double(hits) / Double(shots) * 100).rounded()) }
    init(tokens: Double) {
        let earned = tokens.isFinite ? Int(min(1_000_000_000, max(0, tokens / 25_000)).rounded(.down)) : 0
        practice = earned == 0
        capacity = earned == 0 ? 40 : earned
        clip = min(capacity, Self.magazineSize)
    }
    mutating func start() { phase = .playing }
    mutating func pause() { if phase == .playing { phase = .paused } }
    mutating func resume() { if phase == .paused { phase = .playing } }
    mutating func advance(_ elapsed: Double) {
        guard phase == .playing, elapsed.isFinite, elapsed > 0 else { return }
        time = max(0, time - elapsed); cooldown = max(0, cooldown - elapsed)
        if reload > 0 {
            reload = max(0, reload - elapsed)
            if reload == 0 { clip += min(Self.magazineSize - clip, reserve) }
        }
        if time == 0 { phase = .finished }
    }
    mutating func reloadMagazine() {
        guard phase == .playing, reload == 0, clip < Self.magazineSize, reserve > 0 else { return }
        reload = 0.85
    }
    mutating func fire(distance: Double?) -> Shot? {
        guard phase == .playing, reload == 0, cooldown == 0, clip > 0 else { return nil }
        clip -= 1; shots += 1; cooldown = 0.085
        let hit = distance.map { $0.isFinite && $0 >= 0 && $0 <= 1 } ?? false
        let bullseye = hit && distance! <= 0.2
        let multiplier: Int
        if hit { hits += 1; combo += 1; bestCombo = max(bestCombo, combo); multiplier = min(5, 1 + (combo - 1) / 5) }
        else { combo = 0; multiplier = 1 }
        let points = hit ? (bullseye ? 10 : distance! <= 0.55 ? 7 : 4) * multiplier : 0
        score += points
        if clip == 0 { if reserve > 0 { reloadMagazine() } else { phase = .finished } }
        return Shot(points: points, hit: hit, bullseye: bullseye, multiplier: multiplier)
    }
}
