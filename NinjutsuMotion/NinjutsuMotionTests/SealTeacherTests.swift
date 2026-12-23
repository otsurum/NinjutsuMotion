import Testing
@testable import NinjutsuMotion

@Suite("SealTeacher")
struct SealTeacherTests {

    /// 指の曲げ具合だけで作る、形のはっきり違う観測。
    private func features(curl: [Finger: Double]) -> SealFeatures {
        SealFeatures(samples: [SyntheticHand.make(curl: curl)])
    }

    private var openIndex: SealFeatures {
        features(curl: [.thumb: 1, .index: 0, .middle: 1, .ring: 1, .little: 1])
    }

    private var closedFist: SealFeatures {
        features(curl: [.thumb: 0.9, .index: 0.95, .middle: 0.95, .ring: 0.95, .little: 0.95])
    }

    @Test("必要なフレーム数がそろうとテンプレートができる")
    func buildsTemplateOnceEnoughFramesArrive() {
        var subject = SealTeacher(requiredFrameCount: 3)
        #expect(subject.library.templates.isEmpty)

        subject.ingest(openIndex, for: .ram)
        #expect(subject.isComplete(for: .ram) == false)
        #expect(subject.progress(for: .ram) == 1.0 / 3.0)

        subject.ingest(openIndex, for: .ram)
        subject.ingest(openIndex, for: .ram)
        #expect(subject.isComplete(for: .ram))
        #expect(subject.library.templates.count == 1)
        #expect(subject.library.recognizableSeals == [.ram])
    }

    @Test("必要なフレーム数を超えても貯め続けない")
    func stopsCollectingWhenComplete() {
        var subject = SealTeacher(requiredFrameCount: 2)
        for _ in 0..<5 { subject.ingest(openIndex, for: .ram) }
        #expect(subject.frameCount(for: .ram) == 2)
    }

    @Test("手が写っていないフレームは数えない")
    func ignoresFramesWithoutHands() {
        var subject = SealTeacher(requiredFrameCount: 3)
        subject.ingest(SealFeatures(samples: []), for: .ram)
        #expect(subject.frameCount(for: .ram) == 0)
        #expect(subject.progress(for: .ram) == 0)
    }

    @Test("貯めを捨てると撮り直しになる")
    func discardClearsCollectedFrames() {
        var subject = SealTeacher(requiredFrameCount: 3)
        subject.ingest(openIndex, for: .ram)
        subject.ingest(openIndex, for: .ram)
        subject.discard(.ram)
        #expect(subject.frameCount(for: .ram) == 0)
        #expect(subject.library.templates.isEmpty)
    }

    @Test("形の違う印どうしは見分けがつく")
    func distinctSealsAreSeparable() {
        var subject = SealTeacher(requiredFrameCount: 2)
        for _ in 0..<2 {
            subject.ingest(openIndex, for: .ram)
            subject.ingest(closedFist, for: .boar)
        }
        #expect(subject.indistinguishablePair() == nil)
    }

    @Test("同じ形を 2 つの印として覚えたら弾く")
    func rejectsSealsThatLookAlike() {
        var subject = SealTeacher(requiredFrameCount: 2)
        for _ in 0..<2 {
            subject.ingest(openIndex, for: .bird)
            subject.ingest(openIndex, for: .boar)
        }
        let pair = subject.indistinguishablePair()
        #expect(pair?.0 == .bird)
        #expect(pair?.1 == .boar)
    }

    @Test("覚え直すと貯めも判定も白紙に戻る")
    func resetClearsEverything() {
        var subject = SealTeacher(requiredFrameCount: 2)
        subject.ingest(openIndex, for: .bird)
        subject.ingest(openIndex, for: .boar)
        subject.reset()
        #expect(subject.library.templates.isEmpty)
        #expect(subject.indistinguishablePair() == nil)
    }

    @Test("撮っている途中の印はテンプレートに入れない")
    func excludesSealsStillBeingTaught() {
        var teacher = SealTeacher(requiredFrameCount: 4)
        teacher.ingest(SealFeatures(samples: [SyntheticHand.make()]), for: .ram)

        #expect(teacher.isComplete(for: .ram) == false)
        #expect(teacher.measurement(for: .ram) == nil)
        // 手を動かしている最中の形から作ったテンプレートは本編で当たらない。
        #expect(teacher.library.templates.isEmpty)
        #expect(teacher.taughtMeasurements.isEmpty)
    }

    @Test("覚えた集計を渡すと、撮り直さずに覚えた状態で始まる")
    func resumesFromSavedMeasurements() {
        var source = SealTeacher(requiredFrameCount: 2)
        source.ingest(SealFeatures(samples: [SyntheticHand.make()]), for: .ram)
        source.ingest(SealFeatures(samples: [SyntheticHand.make()]), for: .ram)
        #expect(source.isComplete(for: .ram))

        let resumed = SealTeacher(requiredFrameCount: 2, learned: source.taughtMeasurements)
        #expect(resumed.isComplete(for: .ram))
        #expect(resumed.progress(for: .ram) == 1)
        #expect(resumed.library.templates.map(\.seal) == [.ram])
        #expect(resumed.isComplete(for: .bird) == false)
    }

    @Test("覚え終えた印は、手が外れても捨てない")
    func keepsLearnedSealsWhenHandsAreLost() {
        var teacher = SealTeacher(requiredFrameCount: 1)
        teacher.ingest(SealFeatures(samples: [SyntheticHand.make()]), for: .ram)

        teacher.discard(.ram)
        #expect(teacher.isComplete(for: .ram))
    }

    /// 特徴量 1 つだけの集計。分離度のしきい値を直接確かめるために使う。
    private func measurement(_ seal: Seal, center: Double, spread: Double) -> SealMeasurement {
        SealMeasurement(
            seal: seal,
            frameCount: 30,
            usableFrameCount: 30,
            center: ["right.straightness.index": center],
            spread: ["right.straightness.index": spread]
        )
    }

    @Test("中心の差がばらつきの和ぶんあれば、見分けられる組として通す")
    func pairSeparatedByOneSpreadSumIsDistinguishable() {
        // 中心の差 0.12 ÷ ばらつきの和 0.10 = 1.2。
        // しきい値が 1.5 だったころは、両手を組む印どうしがここで止まっていた。
        let subject = SealTeacher(learned: [
            measurement(.bird, center: 0.30, spread: 0.05),
            measurement(.boar, center: 0.42, spread: 0.05)
        ])
        #expect(subject.indistinguishablePair() == nil)
    }

    @Test("ばらつきの和に届かないほど近い組は、やはり見分けられない")
    func pairCloserThanOneSpreadSumIsStillRejected() throws {
        // 中心の差 0.08 ÷ ばらつきの和 0.10 = 0.8。
        let subject = SealTeacher(learned: [
            measurement(.bird, center: 0.30, spread: 0.05),
            measurement(.boar, center: 0.38, spread: 0.05)
        ])
        let pair = try #require(subject.indistinguishablePair())
        #expect(pair == (.bird, .boar))
    }
}
