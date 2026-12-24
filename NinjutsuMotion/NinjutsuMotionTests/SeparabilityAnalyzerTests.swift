// HandRecorder と SeparabilityAnalyzer は開発ビルド限定なので、
// Release 構成でもこのファイルがコンパイルできるように囲む。
#if DEBUG
import Testing
@testable import NinjutsuMotion

@Suite("SeparabilityAnalyzer")
struct SeparabilityAnalyzerTests {

    private func measurement(
        _ seal: Seal,
        center: Double,
        spread: Double,
        detectionRate: Double = 1.0
    ) -> SealMeasurement {
        let frames = 100
        return SealMeasurement(
            seal: seal,
            frameCount: frames,
            usableFrameCount: Int(Double(frames) * detectionRate),
            center: ["right.straightness.index": center],
            spread: ["right.straightness.index": spread]
        )
    }

    @Test("中央値と四分位範囲")
    func statistics() {
        #expect(SeparabilityAnalyzer.median([3, 1, 2]) == 2)
        #expect(SeparabilityAnalyzer.median([4, 1, 3, 2]) == 2.5)
        #expect(SeparabilityAnalyzer.median([]) == 0)
        // 0...8 の四分位範囲は 6 - 2 = 4。
        #expect(SeparabilityAnalyzer.interquartileRange([0, 1, 2, 3, 4, 5, 6, 7, 8]) == 4)
    }

    @Test("離れた中心どうしは分離度が高い")
    func distantCentersSeparateWell() {
        let far = SeparabilityAnalyzer.separation(
            between: measurement(.tiger, center: 0.9, spread: 0.05),
            and: measurement(.horse, center: 0.3, spread: 0.05)
        )
        let near = SeparabilityAnalyzer.separation(
            between: measurement(.tiger, center: 0.9, spread: 0.05),
            and: measurement(.horse, center: 0.88, spread: 0.05)
        )
        #expect(far > near)
        #expect(near < 1)
    }

    @Test("ばらつきが大きいほど分離度は下がる")
    func spreadReducesSeparation() {
        let tight = SeparabilityAnalyzer.separation(
            between: measurement(.tiger, center: 0.9, spread: 0.02),
            and: measurement(.horse, center: 0.6, spread: 0.02)
        )
        let loose = SeparabilityAnalyzer.separation(
            between: measurement(.tiger, center: 0.9, spread: 0.30),
            and: measurement(.horse, center: 0.6, spread: 0.30)
        )
        #expect(tight > loose)
    }

    @Test("検出率が下限に満たない印は見送る")
    func lowDetectionRateIsRejected() {
        let report = SeparabilityAnalyzer.report(
            for: [
                measurement(.tiger, center: 0.9, spread: 0.02, detectionRate: 0.95),
                measurement(.snake, center: 0.2, spread: 0.02, detectionRate: 0.40)
            ],
            minimumDetectionRate: 0.8
        )
        #expect(report.selected == [.tiger])
        #expect(report.rejected.map(\.seal) == [.snake])
        guard case .detectionRateTooLow(let rate, let required) = report.rejected[0].reason else {
            Issue.record("見送り理由が検出率ではない: \(report.rejected[0].reason)")
            return
        }
        #expect(abs(rate - 0.40) < 0.0001)
        #expect(required == 0.8)
    }

    @Test("分離できない印は見送る")
    func inseparableSealIsRejected() {
        let report = SeparabilityAnalyzer.report(
            for: [
                measurement(.tiger, center: 0.90, spread: 0.05),
                measurement(.hare, center: 0.91, spread: 0.05)
            ],
            minimumSeparation: 1.5
        )
        #expect(report.selected.count == 1)
        #expect(report.rejected.count == 1)
        guard case .tooCloseTo(let other, _) = report.rejected[0].reason else {
            Issue.record("見送り理由が近すぎるではない: \(report.rejected[0].reason)")
            return
        }
        #expect(other == report.selected[0])
    }

    @Test("採用枠を超えた分は見送る")
    func respectsLimit() {
        let measurements: [SealMeasurement] = [
            measurement(.rat, center: 0.0, spread: 0.01),
            measurement(.ox, center: 0.3, spread: 0.01),
            measurement(.tiger, center: 0.6, spread: 0.01),
            measurement(.hare, center: 0.9, spread: 0.01)
        ]
        let report = SeparabilityAnalyzer.report(for: measurements, limit: 2)
        #expect(report.selected.count == 2)
        #expect(report.rejected.count == 2)
        #expect(report.rejected.allSatisfy { $0.reason == .limitReached(limit: 2) })
    }

    @Test("計測からテンプレートを作ると許容幅はばらつきの定数倍になる")
    func templateDerivesToleranceFromSpread() throws {
        let template = SeparabilityAnalyzer.template(
            from: measurement(.tiger, center: 0.9, spread: 0.04),
            toleranceMultiplier: 1.5
        )
        #expect(template.seal == .tiger)
        #expect(template.center["right.straightness.index"] == 0.9)
        let tolerance = try #require(template.tolerance["right.straightness.index"])
        #expect(abs(tolerance - 0.06) < 0.0001)
    }

    @Test("特徴量の並びから直接集計できる（お手本登録が通る経路）")
    func measuresDirectlyFromFeatures() throws {
        // 同じ形を 4 フレーム、少しだけ指の曲げ具合を変えて入れる。
        let usable = [0.0, 0.1, 0.2, 0.3].map { curl in
            SealFeatures(samples: [SyntheticHand.make(curl: [.index: curl])])
        }

        let measured = SeparabilityAnalyzer.measure(usable: usable, seal: .ram, frameCount: 5)
        #expect(measured.seal == .ram)
        #expect(measured.frameCount == 5)
        #expect(measured.usableFrameCount == 4)
        #expect(measured.detectionRate == 0.8)

        // 中心は中央値、幅は四分位範囲。指を曲げた分だけ幅が出る。
        let center = try #require(measured.center["right.straightness.index"])
        let spread = try #require(measured.spread["right.straightness.index"])
        #expect(center > 0 && center <= 1)
        #expect(spread > 0)
    }

    @Test("ラベルの無い記録は集計しない")
    func unlabelledRecordingIsSkipped() {
        let recording = HandRecording(label: nil, frames: [
            HandRecording.Frame(time: 0, hands: [SyntheticHand.make()])
        ])
        #expect(SeparabilityAnalyzer.measure(recording) == nil)
    }

    @Test("床を変えると、集計に使えるフレーム数が変わる")
    func remeasuresAtAnotherConfidenceFloor() throws {
        // 記録には素の信頼度が入っているので、撮り直さずに床を振って比べられる。
        var hand = SyntheticHand.make()
        for name in HandJointName.allCases {
            hand.joints[name]?.confidence = 0.2
        }
        let recording = HandRecording(
            label: .ram,
            frames: [HandRecording.Frame(time: 0, hands: [hand])]
        )

        let lenient = try #require(
            SeparabilityAnalyzer.measure(recording, minimumJointConfidence: 0.1)
        )
        let strict = try #require(
            SeparabilityAnalyzer.measure(recording, minimumJointConfidence: 0.3)
        )
        #expect(lenient.usableFrameCount == 1)
        #expect(strict.usableFrameCount == 0, "床を上げても落ちていない")
    }

    @Test("記録を通して集計すると検出率が出る")
    func measuresDetectionRateFromRecording() throws {
        // 手が写っているフレームと、何も写っていないフレームを半々で入れる。
        let frames: [HandRecording.Frame] = (0..<10).map { index in
            HandRecording.Frame(
                time: Double(index) / 20,
                hands: index.isMultiple(of: 2) ? [SyntheticHand.make()] : []
            )
        }
        let measured = try #require(
            SeparabilityAnalyzer.measure(HandRecording(label: .tiger, frames: frames))
        )
        #expect(measured.frameCount == 10)
        #expect(measured.usableFrameCount == 5)
        #expect(abs(measured.detectionRate - 0.5) < 0.0001)
    }

    @Test("ばらつきがほとんど無い印でも、許容幅は下限を下回らない")
    func templateFloorsToleranceForSteadySeals() throws {
        // 両手を組んでじっと保てる印は、お手本のあいだほとんど動かない。
        // ばらつきの定数倍だけで決めると、許容幅が 0 に近づいて当たらなくなる。
        let template = SeparabilityAnalyzer.template(
            from: measurement(.ram, center: 0.95, spread: 0.001),
            toleranceMultiplier: 1.5
        )
        let tolerance = try #require(template.tolerance["right.straightness.index"])
        #expect(tolerance == SeparabilityAnalyzer.minimumTolerance)
    }

    @Test("ばらつきが下限より大きければ、許容幅はばらつきで決まる")
    func templateKeepsToleranceAboveTheFloor() throws {
        let template = SeparabilityAnalyzer.template(
            from: measurement(.ram, center: 0.95, spread: 0.08),
            toleranceMultiplier: 1.5
        )
        let tolerance = try #require(template.tolerance["right.straightness.index"])
        #expect(abs(tolerance - 0.12) < 0.0001)
    }

    @Test("握った指の許容幅は、伸ばした指より広い下限で決まる")
    func templateFloorsCurledFingersWider() throws {
        // 握りの深さは結び直すたびにずれる。お手本 1 回ぶんのばらつきでは測れない。
        let curled = SeparabilityAnalyzer.template(
            from: measurement(.boar, center: 0.30, spread: 0.001),
            toleranceMultiplier: 1.5
        )
        let curledTolerance = try #require(curled.tolerance["right.straightness.index"])
        #expect(curledTolerance == SeparabilityAnalyzer.curledFingerTolerance)

        // 伸ばした指の側は広げない。握る印と人差し指を立てる印を分ける手がかりなので。
        let straight = SeparabilityAnalyzer.template(
            from: measurement(.ram, center: 0.95, spread: 0.001),
            toleranceMultiplier: 1.5
        )
        let straightTolerance = try #require(straight.tolerance["right.straightness.index"])
        #expect(straightTolerance == SeparabilityAnalyzer.minimumTolerance)
    }

    @Test("握っているかどうかは、伸び具合の境目で切り替わる")
    func templateSwitchesTheFloorAtTheCurledBoundary() throws {
        let threshold = SeparabilityAnalyzer.curledStraightness
        let curled = SeparabilityAnalyzer.template(
            from: measurement(.boar, center: threshold - 0.01, spread: 0.001),
            toleranceMultiplier: 1.5
        )
        let curledTolerance = try #require(curled.tolerance["right.straightness.index"])
        #expect(curledTolerance == SeparabilityAnalyzer.curledFingerTolerance)

        let straight = SeparabilityAnalyzer.template(
            from: measurement(.boar, center: threshold + 0.01, spread: 0.001),
            toleranceMultiplier: 1.5
        )
        let straightTolerance = try #require(straight.tolerance["right.straightness.index"])
        #expect(straightTolerance == SeparabilityAnalyzer.minimumTolerance)
    }

    @Test("握った指でも、ばらつきが下限より大きければばらつきで決まる")
    func templateKeepsCurledToleranceAboveTheWiderFloor() throws {
        // この 1 件は下限を広げる前でも通る（0.2 × 1.5 がどちらの下限も上回る）。
        // 効きめの根拠ではなく、下限を広げたせいでばらつきを潰していないかを見る。
        let template = SeparabilityAnalyzer.template(
            from: measurement(.boar, center: 0.30, spread: 0.2),
            toleranceMultiplier: 1.5
        )
        let tolerance = try #require(template.tolerance["right.straightness.index"])
        #expect(abs(tolerance - 0.3) < 0.0001)
    }
}
#endif
