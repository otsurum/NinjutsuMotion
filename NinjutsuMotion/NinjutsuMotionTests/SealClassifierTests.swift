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

    @Test("包絡だけが見えていても、指が隠れたフレームは照合しない")
    func envelopeDoesNotStandInForHiddenFingers() {
        // 包絡（`envelope.*`）は関節が 3 点あれば出るので、そろい具合の分子に
        // 入れてしまうと、指がほとんど見えていない手でもゲートを通ってしまう。
        // 包絡のキーを 3 つにしてあるのは、**直す前なら通ってしまう**ようにするため。
        // 包絡を分子に入れる古い計算だと 5/8 = 0.625 で 0.6 を越え、
        // 外す新しい計算だと関節由来だけで 2/5 = 0.4 になって弾かれる。
        // キーが 1 つだと古い計算でも 3/6 = 0.5 で弾かれ、修正の有無を区別できない。
        let envelopeNames = ["elongation", "compactness", "span"]
            .map { SealFeatures.envelopeKeyPrefix + $0 }
        var center = wideTemplate().center
        var tolerance = wideTemplate().tolerance
        for name in envelopeNames {
            center[name] = 1.0
            tolerance[name] = 0.1
        }
        let target = SealTemplate(seal: .tiger, center: center, tolerance: tolerance, weight: nil)

        // 関節由来は 5 つ中 2 つしか見えていない。包絡がそろっていても照合しない。
        var partial = ["a": 1.0, "b": 1.0]
        for name in envelopeNames {
            partial[name] = 1.0
        }
        #expect(SealClassifier.distance(from: partial, to: target) == nil)
    }

    @Test("関節由来の特徴がそろっていれば、包絡は距離に効く")
    func envelopeStillAffectsDistance() throws {
        var center = wideTemplate().center
        var tolerance = wideTemplate().tolerance
        center[SealFeatures.envelopeKeyPrefix + "elongation"] = 1.0
        tolerance[SealFeatures.envelopeKeyPrefix + "elongation"] = 0.1
        let target = SealTemplate(seal: .tiger, center: center, tolerance: tolerance, weight: nil)

        let names = ["a", "b", "c", "d", "e"]
        var matching = Dictionary(uniqueKeysWithValues: names.map { ($0, 1.0) })
        matching[SealFeatures.envelopeKeyPrefix + "elongation"] = 1.0
        var offEnvelope = matching
        offEnvelope[SealFeatures.envelopeKeyPrefix + "elongation"] = 2.0

        let near = try #require(SealClassifier.distance(from: matching, to: target))
        let far = try #require(SealClassifier.distance(from: offEnvelope, to: target))
        #expect(near == 0)
        #expect(far > near, "包絡が外れても距離が動いていない")
    }

    @Test("包絡しか持たないテンプレートは、包絡だけで照合する")
    func envelopeOnlyTemplateStillMatches() throws {
        // 指がどうしても読めない印を永久に当たらなくしない（行き止まりを作らない）。
        let name = SealFeatures.envelopeKeyPrefix + "elongation"
        let target = SealTemplate(
            seal: .tiger,
            center: [name: 1.0],
            tolerance: [name: 0.1],
            weight: nil
        )
        let distance = try #require(SealClassifier.distance(from: [name: 1.05], to: target))
        #expect(distance == 0)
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

    @Test("お手本でじっと保てた印でも、わずかにずれた手なら当たる")
    func steadyTemplateStillMatchesSlightlyDifferentHand() throws {
        // お手本のあいだほとんど動かなかった印（両手を組む形がこうなる）。
        // ばらつきがほぼ無いので、許容幅は下限で決まる。
        let measurement = SealMeasurement(
            seal: .ram,
            frameCount: 30,
            usableFrameCount: 30,
            center: ["left.straightness.index": 0.95, "right.straightness.index": 0.95],
            spread: ["left.straightness.index": 0.001, "right.straightness.index": 0.001]
        )
        let classifier = SealClassifier(
            library: SealTemplateLibrary(
                templates: [SeparabilityAnalyzer.template(from: measurement)]
            )
        )

        // 同じ形を結んでも、本編ではこの程度はずれる。
        let match = try #require(classifier.match(for: [
            "left.straightness.index": 0.97,
            "right.straightness.index": 0.98
        ]))
        #expect(match.seal == .ram)
        #expect(match.confidence >= TuningSettings.default.minimumConfidence)
    }

    @Test("お手本より緩く握った手でも、握る印として当たる")
    func looselyCurledHandStillMatchesACurledSeal() throws {
        // お手本ではしっかり握れた印。握りの深さは結び直すたびにずれるので、
        // お手本 1 回ぶんのばらつきだけで許容幅を決めると、緩く握った手で当たらない。
        let measurement = SealMeasurement(
            seal: .boar,
            frameCount: 30,
            usableFrameCount: 30,
            center: ["left.straightness.index": 0.30, "right.straightness.index": 0.30],
            spread: ["left.straightness.index": 0.001, "right.straightness.index": 0.001]
        )
        let classifier = SealClassifier(
            library: SealTemplateLibrary(
                templates: [SeparabilityAnalyzer.template(from: measurement)]
            )
        )

        let match = try #require(classifier.match(for: [
            "left.straightness.index": 0.45,
            "right.straightness.index": 0.47
        ]))
        #expect(match.seal == .boar)
        #expect(match.confidence >= TuningSettings.default.minimumConfidence)

        // 広げたのは「緩く握った拳」までで、半開きの手は握った形として認めない。
        // ここまで通すと、人差し指を立てる印と混ざる。
        #expect(classifier.match(for: [
            "left.straightness.index": 0.75,
            "right.straightness.index": 0.78
        ]) == nil)
    }
}
