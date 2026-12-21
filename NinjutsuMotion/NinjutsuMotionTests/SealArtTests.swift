import Testing
@testable import NinjutsuMotion

/// 術で使う印に、絵が 2 枚ともそろっているか。
///
/// 印を足したのに絵を入れ忘れる、が気づかれないまま通るのを防ぐ。
@Suite("Seal artwork")
struct SealArtTests {
    @Test("術の全ての印に、結んだ形の静止画がある")
    func everyStepHasAStill() {
        for step in Jutsu.risingVeil.steps {
            #expect(SealArt.still(for: step.seal) != nil, "no still for \(step.seal.rawValue)")
        }
    }

    @Test("術の全ての印に、結び方の動く絵がある")
    func everyStepHasAFilm() {
        for step in Jutsu.risingVeil.steps {
            guard let film = SealArt.film(for: step.seal, fittingInto: 240) else {
                Issue.record("no film for \(step.seal.rawValue)")
                continue
            }
            #expect(!film.frames.isEmpty)
            #expect(film.duration > 0)
            // 1 周の途中と、周回したあとの両方でコマが引けること。
            #expect(film.image(at: film.duration / 2) != nil)
            #expect(film.image(at: film.duration * 3.5) != nil)
        }
    }

    @Test("出す大きさが 0 なら読まない")
    func refusesAnEmptySize() {
        #expect(SealArt.film(for: .ram, fittingInto: 0) == nil)
    }
}
