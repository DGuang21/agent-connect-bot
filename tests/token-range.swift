import Foundation

@main struct TokenRangeTests {
    static func main() {
        var round = TokenRangeRound(tokens: 2_000_000)
        precondition(round.capacity == 80 && round.clip == 40 && round.reserve == 40)
        precondition(round.fire(distance: 0) == nil)
        round.start()
        precondition(round.fire(distance: 0)?.points == 10)
        precondition(round.fire(distance: 0) == nil)
        for _ in 1..<40 { round.advance(0.1); precondition(round.fire(distance: 0) != nil) }
        precondition(round.shots == 40 && round.clip == 0 && round.reload > 0 && round.reserve == 40)
        precondition(round.fire(distance: 0) == nil)
        let beforePause = round.time
        round.pause(); round.advance(5)
        precondition(round.time == beforePause && round.clip == 0)
        round.resume(); round.advance(1)
        precondition(round.clip == 40 && round.reserve == 0 && round.reload == 0)
        precondition(round.fire(distance: 2)?.points == 0 && round.combo == 0)
        for _ in 1..<40 { round.advance(0.1); _ = round.fire(distance: 0.4) }
        precondition(round.phase == .finished && round.shots == 80 && round.hits == 79)
        precondition(round.clip + round.reserve + round.shots == round.capacity)
        var timed = TokenRangeRound(tokens: 25_000)
        timed.start(); timed.advance(45)
        precondition(timed.phase == .finished && timed.fire(distance: 0) == nil)
        var partial = TokenRangeRound(tokens: 1_250_000)
        partial.start(); _ = partial.fire(distance: nil); partial.advance(0.1); partial.reloadMagazine(); partial.advance(1)
        precondition(partial.clip == 40 && partial.reserve == 9 && partial.shots == 1)
        precondition(TokenRangeRound(tokens: 0).practice && TokenRangeRound(tokens: .nan).capacity == 40)
        precondition(TokenRangeRound(tokens: 24_999).practice && !TokenRangeRound(tokens: 25_000).practice)
        print("Token range: ammo conservation, scoring, fire rate, reload, pause, expiry and practice tests passed")
    }
}
