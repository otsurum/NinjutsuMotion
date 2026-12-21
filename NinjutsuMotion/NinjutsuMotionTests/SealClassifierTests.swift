import Testing
@testable import NinjutsuMotion

@Suite("SealClassifier")
struct SealClassifierTests {

    /// 実測のテンプレートが入るまでの代用。特徴量 2 つだけで作る単純なテンプレート。
    private func template(
        _ seal: Seal,
        straightness: Double,
        pinch: Double,
        tolerance: Double = 0.05
    ) -> SealTemplate {
        SealTemplate(
            seal: seal,
            center: ["right.straightness.index": straightness, "right.pinch": pinch],
            tolerance: ["right.straightness.index": tolerance, "right.pinch": tolerance],
            weight: nil
        )
    }

    private func features(straightness: Double, pinch: Double) -> [String: Double] {
        ["right.straightness.index": straightness, "right.pinch": pinch]
    }

    @Test("テンプレートが空なら何も返さない")
    func emptyLibraryMatchesNothing() {
        let subject = SealClassifier(library: .empty)
        #expect(subject.classify(SealFeatures(samples: [SyntheticHand.make()])) == nil)
    }

    @Test("許容幅の内側なら距離ゼロ")
    func withinToleranceIsZeroDistance() throws {
        let target = template(.tiger, straightness: 0.9, pinch: 0.5)
        let distance = try #require(
            SealClassifier.distance(from: features(straightness: 0.93, pinch: 0.47), to: target)
        )
        #expect(distance == 0)
    }

    @Test("許容幅を外れた分だけ距離が増える")
    func distanceGrowsOutsideTolerance() throws {
        let target = template(.tiger, straightness: 0.9, pinch: 0.5)
        let near = try #require(
            SealClassifier.distance(from: features(straightness: 0.80, pinch: 0.5), to: target)
        )
        let far = try #require(
            SealClassifier.distance(from: features(straightness: 0.60, pinch: 0.5), to: target)
        )
        #expect(near > 0)
        #expect(far > near)
    }

    /// 特徴を 5 つ持つテンプレート。欠け方の割合を試すために使う。
    private func wideTemplate(tolerance: Double = 0.1) -> SealTemplate {
        let names = ["a", "b", "c", "d", "e"]
        return SealTemplate(
            seal: .tiger,
            center: Dictionary(uniqueKeysWithValues: names.map { ($0, 1.0) }),
            tolerance: Dictionary(uniqueKeysWithValues: names.map { ($0, tolerance) }),
            weight: nil
        )
    }

    @Test("一部の特徴が隠れていても、十分そろっていれば照合する")
    func matchesWhenEnoughFeaturesAreVisible() throws {
        // 指が 1 本重なっただけで照合不能にすると、本編でいつまでも印が当たらない。
        let partial = ["a": 1.0, "b": 1.0, "c": 1.0, "d": 1.0]   // 5 つ中 4 つ
        let distance = try #require(SealClassifier.distance(from: partial, to: wideTemplate()))
        #expect(distance == 0)
    }

    @Test("両手の印に片手のフレームは当たらない")
    func rejectsAHandCountBelowTheTemplate() {
        // 手の数を平均の 1 項として薄めると、特徴が数十ある中で 1/N にしかならず、
        // 片手しか写っていないフレームが両手の印に当たってしまう。
        var center = Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d", "e"].map { ($0, 1.0) })
        center[SealFeatures.handCountKey] = 2
        let target = SealTemplate(seal: .tiger, center: center, tolerance: [:], weight: nil)

        var seen = Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d", "e"].map { ($0, 1.0) })
        seen[SealFeatures.handCountKey] = 1
        #expect(SealClassifier.distance(from: seen, to: target) == nil)

        // 両手そろっていれば、形のほうで照合される。
        seen[SealFeatures.handCountKey] = 2
        #expect(SealClassifier.distance(from: seen, to: target) == 0)
    }

    @Test("お手本より手が多いフレームは弾かない")
    func acceptsMoreHandsThanTaught() {
        // 片手しか写らなかった印に本編で両手が来ても照合する。弾くと、お手本が
        // 片手で取れてしまった人に行き止まりを作る。
        var center = Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d", "e"].map { ($0, 1.0) })
        center[SealFeatures.handCountKey] = 1
        let target = SealTemplate(seal: .tiger, center: center, tolerance: [:], weight: nil)

        var seen = Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d", "e"].map { ($0, 1.0) })
        seen[SealFeatures.handCountKey] = 2
        #expect(SealClassifier.distance(from: seen, to: target) == 0)
    }

    @Test("お手本で片手と両手が混ざった印は、片手でも当たる")
    func roundsAMixedHandCountDown() {
        // 中心は中央値なので、半々だと 1.5 になる。切り上げると「両手でないと
        // 当たらない」を黙って決めることになる。
        var center = Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d", "e"].map { ($0, 1.0) })
        center[SealFeatures.handCountKey] = 1.5
        let target = SealTemplate(seal: .tiger, center: center, tolerance: [:], weight: nil)

        var seen = Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d", "e"].map { ($0, 1.0) })
        seen[SealFeatures.handCountKey] = 1
        #expect(SealClassifier.distance(from: seen, to: target) == 0)
    }

    @Test("見えている特徴が少なすぎるフレームは照合しない")
    func refusesAFrameWithTooFewFeatures() {
        // わずかしか見えていない手は、どの印にも「はみ出していない」ので
        // どれにでも当たってしまう。
        let partial = ["a": 1.0, "b": 1.0]   // 5 つ中 2 つ
        #expect(SealClassifier.distance(from: partial, to: wideTemplate()) == nil)
    }

    @Test("隠れた特徴を「ぴったり合っている」とは数えない")
    func missingFeatureIsNotTreatedAsZero() throws {
        // 欠けたぶんを 0 として足すと、隠れているほど距離が縮んで、
        // 見えていない印に当たってしまう。平均は見えた特徴だけで取る。
        let target = wideTemplate()
        let names = ["a", "b", "c", "d", "e"]
        let whole = Dictionary(uniqueKeysWithValues: names.map { ($0, 1.5) })
        let hidden = whole.filter { $0.key != "e" }

        let full = try #require(SealClassifier.distance(from: whole, to: target))
        let partial = try #require(SealClassifier.distance(from: hidden, to: target))
        #expect(full > 0)
        #expect(abs(full - partial) < 1e-9, "隠れたぶんだけ距離が縮んでいる")
    }

    @Test("近い複数のテンプレートから最も近いものを選ぶ")
    func picksNearestTemplate() throws {
        let library = SealTemplateLibrary(templates: [
            template(.tiger, straightness: 0.95, pinch: 0.60),
            template(.horse, straightness: 0.50, pinch: 0.60)
        ])
        let subject = SealClassifier(library: library, maximumDistance: 10)

        let match = try #require(subject.match(for: features(straightness: 0.93, pinch: 0.60)))
        #expect(match.seal == .tiger)
    }

    @Test("どのテンプレートからも遠ければ該当なし（惜しいだけの形を拾わない）")
    func rejectsWhenTooFar() {
        let library = SealTemplateLibrary(templates: [
            template(.tiger, straightness: 0.95, pinch: 0.60, tolerance: 0.02)
        ])
        let subject = SealClassifier(library: library, maximumDistance: 1.0)
        // 中心から大きく外れた形。確定させてはいけない。
        #expect(subject.match(for: features(straightness: 0.30, pinch: 0.60)) == nil)
    }

    @Test("中心に近いほど確信度が高い")
    func confidenceFallsWithDistance() throws {
        let library = SealTemplateLibrary(templates: [
            template(.tiger, straightness: 0.95, pinch: 0.60, tolerance: 0.05)
        ])
        let subject = SealClassifier(library: library, maximumDistance: 2.0)

        let exact = try #require(subject.match(for: features(straightness: 0.95, pinch: 0.60)))
        let offset = try #require(subject.match(for: features(straightness: 0.85, pinch: 0.60)))
        #expect(exact.confidence == 1)
        #expect(offset.confidence < exact.confidence)
    }

    @Test("テンプレートのある印だけが判定対象になる")
    func onlyTemplatedSealsAreRecognizable() {
        let library = SealTemplateLibrary(templates: [
            template(.tiger, straightness: 0.9, pinch: 0.5),
            template(.horse, straightness: 0.5, pinch: 0.5)
        ])
        #expect(library.recognizableSeals == [.tiger, .horse])
        #expect(SealTemplateLibrary.empty.recognizableSeals.isEmpty)
    }
}
