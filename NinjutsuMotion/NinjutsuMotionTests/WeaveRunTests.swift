import Foundation
import Testing
@testable import NinjutsuMotion

@Suite("WeaveRun")
struct WeaveRunTests {

    private let jutsu = Jutsu.risingVeil

    /// 判定結果だけを入れる。お手本の段階では使わない。
    private func observation(_ output: SealStabilizer.Output) -> SealRecognizer.Observation {
        SealRecognizer.Observation(features: SealFeatures(samples: []), output: output)
    }

    /// 手が写っているフレーム。お手本の段階で使う。
    private func handObservation(curl: [Finger: Double] = [:]) -> SealRecognizer.Observation {
        SealRecognizer.Observation(
            features: SealFeatures(samples: [SyntheticHand.make(curl: curl)]),
            output: .idle
        )
    }

    /// 両手を密着させて、指先が隠れたフレーム。
    ///
    /// 本編の 3 手はどれも両手をくっつける構えで、奥の指から先端が隠れる。
    /// 先端が 1 つ欠けただけで手ごと捨てていたころは、ここでリングが 0 のまま
    /// 動かなかった（＝お手本登録に入れない）。
    private func clampedHandsObservation() -> SealRecognizer.Observation {
        func handWithHiddenTips(_ chirality: HandSample.Chirality, x: Double) -> HandSample {
            var hand = SyntheticHand.make(chirality: chirality, origin: CGPoint(x: x, y: 0.2))
            for finger in Finger.allCases {
                hand.joints[finger.tip] = nil
            }
            return hand
        }
        return SealRecognizer.Observation(
            features: SealFeatures(samples: [
                handWithHiddenTips(.right, x: 0.52),
                handWithHiddenTips(.left, x: 0.48)
            ]),
            output: .idle
        )
    }

    /// お手本を飛ばして、結ぶ段階から始める。
    private func weaving() -> WeaveRun {
        var run = WeaveRun(jutsu: jutsu)
        run.weaveByHand()
        return run
    }

    // MARK: - 結ぶ

    @Test("紹介から始まる")
    func startsAtBriefing() {
        let run = WeaveRun(jutsu: jutsu)
        #expect(run.stage == .briefing)
        #expect(run.currentStep == nil)
        #expect(run.completedCount == 0)
    }

    @Test("期待した印を結ぶと次の印へ進む")
    func advancesOnExpectedSeal() {
        var run = weaving()
        #expect(run.stage == .weaving(index: 0))
        #expect(run.currentStep?.seal == .ram)

        run.ingest(observation(.locked(seal: .ram)), at: 1)
        #expect(run.stage == .weaving(index: 1))
        #expect(run.currentStep?.seal == .bird)
        #expect(run.completedCount == 1)
    }

    @Test("期待と違う印では進まず、何が取れたかを残す")
    func doesNotAdvanceOnUnexpectedSeal() {
        var run = weaving()
        run.ingest(observation(.locked(seal: .boar)), at: 1)

        #expect(run.stage == .weaving(index: 0))
        #expect(run.mismatch == .boar)
        #expect(run.holdProgress == 0)
    }

    @Test("違う印の表示はしばらくすると消える")
    func mismatchFadesAway() {
        var run = weaving()
        run.ingest(observation(.locked(seal: .boar)), at: 1)
        #expect(run.mismatch == .boar)

        run.ingest(observation(.idle), at: 1 + WeaveRun.mismatchDuration - 0.1)
        #expect(run.mismatch == .boar)

        run.ingest(observation(.idle), at: 1 + WeaveRun.mismatchDuration)
        #expect(run.mismatch == nil)
    }

    @Test("保持の進み具合は期待した印のときだけ進む")
    func holdProgressOnlyCountsExpectedSeal() {
        var run = weaving()
        run.ingest(observation(.charging(seal: .ram, progress: 0.5)), at: 1)
        #expect(run.holdProgress == 0.5)

        run.ingest(observation(.charging(seal: .bird, progress: 0.8)), at: 2)
        #expect(run.holdProgress == 0)
    }

    @Test("直前の印を保持したままでも誤りにはしない")
    func holdingThePreviousSealIsNotAMismatch() {
        var run = weaving()
        run.ingest(observation(.locked(seal: .ram)), at: 1)
        run.ingest(observation(.held(seal: .ram)), at: 1.1)

        #expect(run.stage == .weaving(index: 1))
        #expect(run.mismatch == nil)
    }

    @Test("並びを結び終えると成立する")
    func completesAfterTheWholeSequence() {
        var run = weaving()
        run.ingest(observation(.locked(seal: .ram)), at: 1)
        run.ingest(observation(.locked(seal: .bird)), at: 2)
        #expect(run.stage == .weaving(index: 2))

        run.ingest(observation(.locked(seal: .boar)), at: 3)
        #expect(run.stage == .complete)
        #expect(run.completedCount == jutsu.steps.count)
        #expect(run.currentStep == nil)
    }

    @Test("成立したあとのフレームでは何も起きない")
    func ignoresFramesAfterCompletion() {
        var run = weaving()
        for (index, seal) in jutsu.steps.map(\.seal).enumerated() {
            run.ingest(observation(.locked(seal: seal)), at: Double(index + 1))
        }
        run.ingest(observation(.locked(seal: .ram)), at: 10)
        #expect(run.stage == .complete)
    }

    // MARK: - 画面の操作

    @Test("画面の操作だけで最後まで結べる")
    func completesByHand() {
        var run = weaving()
        run.completeCurrentByHand()
        #expect(run.stage == .weaving(index: 1))
        run.completeCurrentByHand()
        run.completeCurrentByHand()
        #expect(run.stage == .complete)
    }

    @Test("もう一度結ぶと最初の印に戻る")
    func restartReturnsToTheFirstSeal() {
        var run = weaving()
        for _ in jutsu.steps { run.completeCurrentByHand() }
        #expect(run.stage == .complete)

        run.restart()
        #expect(run.stage == .weaving(index: 0))
        #expect(run.currentStep?.seal == .ram)
        #expect(run.completedCount == 0)
    }

    @Test("成立していないあいだは、もう一度は効かない")
    func restartDoesNothingBeforeCompletion() {
        var run = weaving()
        run.completeCurrentByHand()
        run.restart()
        #expect(run.stage == .weaving(index: 1))
    }

    // MARK: - お手本登録

    @Test("紹介から始めるとお手本登録に入る")
    func beginEntersTeaching() {
        var run = WeaveRun(jutsu: jutsu)
        run.begin()
        #expect(run.stage == .teaching(index: 0))
        #expect(run.currentStep?.seal == .ram)
    }

    @Test("合図のたびに次の印のお手本へ進む")
    func teachingWalksThroughEverySeal() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 2))
        run.begin()

        // 印ごとに形を変える。同じ形だと見分けがつかないとして弾かれる。
        let curls: [[Finger: Double]] = [
            [.thumb: 1, .index: 0, .middle: 1, .ring: 1, .little: 1],
            [.thumb: 0.5, .index: 0.5, .middle: 0.5, .ring: 0.5, .little: 0.5],
            [.thumb: 0.95, .index: 0.95, .middle: 0.95, .ring: 0.95, .little: 0.95],
        ]
        var time = 0.0
        for (index, curl) in curls.enumerated() {
            #expect(run.stage == .teaching(index: index))
            for _ in 0..<2 {
                time += 0.05
                run.ingest(handObservation(curl: curl), at: time)
            }
            #expect(run.stage == .taught(index: index))
            run.continueTeaching()
        }

        #expect(run.stage == .weaving(index: 0))
        #expect(run.library.templates.count == jutsu.steps.count)
    }

    @Test("1 つ覚え終えたら、次へ進まずに合図を待つ")
    func pausesAfterLearningASeal() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 2))
        run.begin()
        run.ingest(handObservation(), at: 0.1)
        run.ingest(handObservation(), at: 0.2)

        #expect(run.stage == .taught(index: 0))
        #expect(run.currentStep?.seal == .ram)
        // 覚えた印そのものを「済み」に数える。帯と完了マークを食い違わせない。
        #expect(run.completedCount == 1)
        #expect(run.teachingProgress == 1)
    }

    @Test("合図を待つあいだのフレームはお手本に混ぜない")
    func ignoresFramesWhileWaitingForTheSignal() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 2))
        run.begin()
        run.ingest(handObservation(), at: 0.1)
        run.ingest(handObservation(), at: 0.2)
        let learned = run.library

        // 手を解いた形も、次の印の形も、ここでは拾わない。
        run.ingest(observation(.idle), at: 1)
        run.ingest(handObservation(curl: [.index: 1]), at: 2)

        #expect(run.stage == .taught(index: 0))
        #expect(run.library == learned)
    }

    @Test("合図を出すと次の印のお手本へ移る")
    func continuingMovesToTheNextSeal() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 2))
        run.begin()
        run.ingest(handObservation(), at: 0.1)
        run.ingest(handObservation(), at: 0.2)

        run.continueTeaching()
        #expect(run.stage == .teaching(index: 1))
        #expect(run.currentStep?.seal == .bird)
        #expect(run.teachingProgress == 0)
    }

    @Test("合図を待っているあいだも画面の操作で先へ行ける")
    func learnedSealCanFallBackToTapping() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 1))
        run.begin()
        run.ingest(handObservation(), at: 0.1)
        #expect(run.stage == .taught(index: 0))

        run.weaveByHand()
        #expect(run.stage == .weaving(index: 0))
    }

    @Test("覚えてある印は飛ばして、続きの印から始める")
    func resumesFromTheFirstUntaughtSeal() {
        var source = SealTeacher(requiredFrameCount: 1)
        source.ingest(handObservation().features, for: .ram)

        var run = WeaveRun(
            jutsu: jutsu,
            teacher: SealTeacher(requiredFrameCount: 1, learned: source.taughtMeasurements)
        )
        #expect(run.taughtCount == 1)

        run.begin()
        #expect(run.stage == .teaching(index: 1))
        #expect(run.currentStep?.seal == .bird)
    }

    @Test("全部覚えてあれば、お手本を飛ばして本編から始める")
    func skipsTeachingWhenEverySealIsKnown() {
        var source = SealTeacher(requiredFrameCount: 1)
        let curls: [[Finger: Double]] = [
            [.thumb: 1, .index: 0, .middle: 1, .ring: 1, .little: 1],
            [.thumb: 0.5, .index: 0.5, .middle: 0.5, .ring: 0.5, .little: 0.5],
            [.thumb: 0.95, .index: 0.95, .middle: 0.95, .ring: 0.95, .little: 0.95],
        ]
        for (step, curl) in zip(jutsu.steps, curls) {
            source.ingest(handObservation(curl: curl).features, for: step.seal)
        }

        var run = WeaveRun(
            jutsu: jutsu,
            teacher: SealTeacher(requiredFrameCount: 1, learned: source.taughtMeasurements)
        )
        run.begin()

        #expect(run.stage == .weaving(index: 0))
        #expect(run.library.templates.count == jutsu.steps.count)
    }

    @Test("紹介から撮り直すと、覚えてある印も捨てて最初から")
    func teachingEverySealAgainClearsWhatWasLearned() {
        var source = SealTeacher(requiredFrameCount: 1)
        source.ingest(handObservation().features, for: .ram)

        var run = WeaveRun(
            jutsu: jutsu,
            teacher: SealTeacher(requiredFrameCount: 1, learned: source.taughtMeasurements)
        )
        run.teachEverySealAgain()

        #expect(run.stage == .teaching(index: 0))
        #expect(run.taughtCount == 0)
        #expect(run.library.templates.isEmpty)
    }

    @Test("結ぶ最中は、利用者向けの撮り直しを受け付けない")
    func teachingEverySealAgainIsIgnoredWhileWeaving() {
        var source = SealTeacher(requiredFrameCount: 1)
        source.ingest(handObservation().features, for: .ram)

        var run = WeaveRun(
            jutsu: jutsu,
            teacher: SealTeacher(requiredFrameCount: 1, learned: source.taughtMeasurements)
        )
        run.weaveByHand()
        run.teachEverySealAgain()

        // 結んでいる最中に覚えた印が消えるのは破壊的すぎる。紹介まで戻ってから。
        #expect(run.stage == .weaving(index: 0))
        #expect(run.taughtCount == 1)
    }

    @Test("開発用の撮り直しは、結ぶ最中でも覚えた印を捨てて最初から")
    func debugTeachingRestartFromWeaving() {
        var source = SealTeacher(requiredFrameCount: 1)
        source.ingest(handObservation().features, for: .ram)

        var run = WeaveRun(
            jutsu: jutsu,
            teacher: SealTeacher(requiredFrameCount: 1, learned: source.taughtMeasurements)
        )
        run.weaveByHand()
        // 保持が進みかけたところから撮り直す。進みが残らないことまで見る。
        run.ingest(observation(.charging(seal: .ram, progress: 0.5)), at: 1)
        #expect(run.holdProgress > 0)

        run.teachEverySealAgainFromAnyStage()

        #expect(run.stage == .teaching(index: 0))
        #expect(run.taughtCount == 0)
        #expect(run.library.templates.isEmpty)
        #expect(run.holdProgress == 0)
    }

    @Test("撮っている途中の印は、画面の操作で先へ行ってもテンプレートに入らない")
    func tappingAheadDoesNotShipHalfTaughtSeals() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 10))
        run.begin()
        run.ingest(handObservation(), at: 0.1)
        run.ingest(handObservation(), at: 0.2)
        #expect(run.teachingProgress > 0)

        run.weaveByHand()
        #expect(run.stage == .weaving(index: 0))
        #expect(run.library.templates.isEmpty)
    }

    @Test("手が 1 フレームも見つからないまま待つと、画面の操作へ逃がす")
    func stallsWhenNoHandsAreEverSeen() {
        var run = WeaveRun(jutsu: jutsu)
        run.begin()

        run.ingest(observation(.idle), at: 0)
        run.ingest(observation(.idle), at: WeaveRun.noHandsDelay - 0.1)
        #expect(run.stage == .teaching(index: 0))

        run.ingest(observation(.idle), at: WeaveRun.noHandsDelay)
        #expect(run.stage == .teachingStalled(.noHands))
    }

    @Test("手は見えても保持が続かないときは、別の案内を出す")
    func stallsWhenTheSealIsNeverHeldSteady() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 10))
        run.begin()

        // 1 フレームだけ見えて、あとは手が外れる、を繰り返す。
        run.ingest(handObservation(), at: 0)
        run.ingest(observation(.idle), at: 1)
        #expect(run.stage == .teaching(index: 0))

        run.ingest(handObservation(), at: WeaveRun.unsteadyDelay)
        #expect(run.stage == .teachingStalled(.unsteady))
    }

    @Test("保持の時間切れは、手が見え始めてから数える")
    func unsteadyIsCountedFromWhenHandsAppear() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 10))
        run.begin()

        // カメラの前に手を持っていくのに手間取り、ぎりぎりまで手が映らない。
        let appeared = WeaveRun.noHandsDelay - 1
        run.ingest(observation(.idle), at: 0)
        run.ingest(handObservation(), at: appeared)
        #expect(run.stage == .teaching(index: 0))

        // 手が見えて少し経っただけでは、まだ急かさない。
        run.ingest(handObservation(), at: appeared + 1)
        #expect(run.stage == .teaching(index: 0))

        // 手が見えてから粘った時間で測る。
        run.ingest(handObservation(), at: appeared + WeaveRun.unsteadyDelay)
        #expect(run.stage == .teachingStalled(.unsteady))
    }

    @Test("一度見えた手が外れたままでも、案内を出す")
    func stallsWhenHandsLeaveAndDoNotComeBack() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 10))
        run.begin()
        run.ingest(handObservation(), at: 1)

        run.ingest(observation(.idle), at: 1 + WeaveRun.noHandsDelay - 0.1)
        #expect(run.stage == .teaching(index: 0))

        run.ingest(observation(.idle), at: 1 + WeaveRun.noHandsDelay)
        #expect(run.stage == .teachingStalled(.noHands))
    }

    @Test("手が一瞬だけ欠けても、貯めた分は残る")
    func keepsProgressThroughAFlicker() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 10))
        run.begin()
        var lastSeen = 0.0
        for frame in 0..<5 {
            lastSeen = Double(frame) * 0.05
            run.ingest(handObservation(), at: lastSeen)
        }
        let gathered = run.teachingProgress
        #expect(gathered > 0)

        // 指が重なって特徴量を作れないフレーム。猶予の内側なら捨てない。
        run.ingest(observation(.idle), at: lastSeen + WeaveRun.handsGrace / 2)
        #expect(run.teachingProgress == gathered)

        // 戻ってきたら、続きから貯まる。
        run.ingest(handObservation(), at: lastSeen + WeaveRun.handsGrace / 2 + 0.05)
        #expect(run.teachingProgress > gathered)
    }

    @Test("手を下ろしたままなら、その印の貯めは捨てる")
    func losingHandsRestartsTheCurrentSeal() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 10))
        run.begin()
        run.ingest(handObservation(), at: 0.1)
        run.ingest(handObservation(), at: 0.2)
        #expect(run.teachingProgress > 0)

        // 文言を切り替える猶予を越えただけでは捨てない。ここで捨てていたころは、
        // 1 回の欠けで貯めが消えて「始まってすぐ終わる」を繰り返していた。
        run.ingest(observation(.idle), at: 0.2 + WeaveRun.handsGrace + 0.01)
        #expect(run.teachingProgress > 0)

        // 構え直しとみなす長さまで下ろしたら捨てる。
        // 猶予ちょうどで比べると、丸め次第でどちらに転ぶか分からない。
        run.ingest(observation(.idle), at: 0.2 + WeaveRun.attemptRestartGap + 0.01)
        #expect(run.teachingProgress == 0)
    }

    @Test("両手を密着させた構えでも、お手本の貯めが進む")
    func gathersWithClampedHands() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 10))
        run.begin()

        // 実測の検出間隔（毎秒 20 回で間引き、カメラは 30fps）に近い刻みで送る。
        for frame in 1...3 {
            run.ingest(clampedHandsObservation(), at: Double(frame) * 0.067)
        }
        #expect(run.teachingProgress > 0, "密着した構えで貯めが始まっていない")
        #expect(run.teachingHint == .holding)
    }

    @Test("手が見つからないあいだは、そう案内する")
    func hintSaysWhenHandsAreNotVisible() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 10))
        run.begin()
        // 構える前。まだ 1 フレームも手が来ていない。
        #expect(run.teachingHint == .lookingForHands)

        run.ingest(handObservation(), at: 0.1)
        #expect(run.teachingHint == .holding)

        // 一瞬の欠けでは文言を変えない。毎フレーム点滅させないため。
        run.ingest(observation(.idle), at: 0.1 + WeaveRun.handsGrace / 2)
        #expect(run.teachingHint == .holding)

        // 猶予を越えたら、手が見えていないことを伝える。
        run.ingest(observation(.idle), at: 0.1 + WeaveRun.handsGrace + 0.01)
        #expect(run.teachingHint == .lookingForHands)
    }

    @Test("長く手を下ろしてから構え直しても、すぐ時間切れにならない")
    func doesNotStallRightAfterPickingTheHandsUpAgain() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 10))
        run.begin()
        run.ingest(handObservation(), at: 1)

        // 構え直しとみなされる長さだけ手を下ろす。
        run.ingest(observation(.idle), at: 1 + WeaveRun.attemptRestartGap)

        // 戻ってきた時点を数え始めにする。仕切り直さないと、ここで時間切れになる。
        run.ingest(handObservation(), at: 1 + WeaveRun.unsteadyDelay)
        #expect(run.stage == .teaching(index: 0))
    }

    @Test("見分けのつかない形を覚えたら本編に入れない")
    func stallsWhenTaughtSealsLookAlike() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 1))
        run.begin()

        // 3 手とも同じ形で覚えさせる。
        for index in 0..<jutsu.steps.count {
            run.ingest(handObservation(), at: Double(index) + 0.1)
            run.continueTeaching()
        }

        #expect(run.stage == .teachingStalled(.tooAlike(.bird, .boar)))
    }

    @Test("行き詰まってもやり直せる")
    func retryStartsTeachingOver() {
        var run = WeaveRun(jutsu: jutsu)
        run.begin()
        run.ingest(observation(.idle), at: 0)
        run.ingest(observation(.idle), at: WeaveRun.noHandsDelay)
        #expect(run.stage == .teachingStalled(.noHands))

        run.retryTeaching()
        #expect(run.stage == .teaching(index: 0))
        #expect(run.library.templates.isEmpty)
    }

    @Test("手が映らずに止まっても、前に覚えた印は撮り直させない")
    func retryKeepsWhatWasAlreadyLearned() {
        var source = SealTeacher(requiredFrameCount: 1)
        source.ingest(handObservation().features, for: .ram)

        var run = WeaveRun(
            jutsu: jutsu,
            teacher: SealTeacher(requiredFrameCount: 1, learned: source.taughtMeasurements)
        )
        run.begin()
        #expect(run.stage == .teaching(index: 1))

        run.ingest(observation(.idle), at: 0)
        run.ingest(observation(.idle), at: WeaveRun.noHandsDelay)
        #expect(run.stage == .teachingStalled(.noHands))

        run.retryTeaching()
        // 止まったのは 2 番目の印。1 番目まで撮り直させない。
        #expect(run.stage == .teaching(index: 1))
        #expect(run.taughtCount == 1)
    }

    @Test("見分けがつかない組ができたときだけ、覚えた印も捨てて最初から")
    func retryAfterLookAlikeStartsFromScratch() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 1))
        run.begin()
        for index in 0..<jutsu.steps.count {
            run.ingest(handObservation(), at: Double(index) + 0.1)
            run.continueTeaching()
        }
        #expect(run.stage == .teachingStalled(.tooAlike(.bird, .boar)))

        run.retryTeaching()
        #expect(run.stage == .teaching(index: 0))
        #expect(run.taughtCount == 0)
    }

    @Test("行き詰まっても画面の操作で続けられる")
    func stalledTeachingCanFallBackToTapping() {
        var run = WeaveRun(jutsu: jutsu)
        run.begin()
        run.ingest(observation(.idle), at: 0)
        run.ingest(observation(.idle), at: WeaveRun.noHandsDelay)

        run.weaveByHand()
        #expect(run.stage == .weaving(index: 0))
    }

    @Test("画面が隠れているあいだの貯めは残さない")
    func suspendingDiscardsTheCurrentTeaching() {
        var run = WeaveRun(jutsu: jutsu, teacher: SealTeacher(requiredFrameCount: 10))
        run.begin()
        run.ingest(handObservation(), at: 0.1)
        run.ingest(handObservation(), at: 0.2)
        #expect(run.teachingProgress > 0)

        run.discardCurrentTeaching()
        #expect(run.teachingProgress == 0)
        #expect(run.library.templates.isEmpty)
    }
}
