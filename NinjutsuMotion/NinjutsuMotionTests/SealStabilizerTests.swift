import Testing
@testable import NinjutsuMotion

@Suite("SealStabilizer")
struct SealStabilizerTests {

    /// 検出 1 回ぶんの間隔（20/s）。**テストもこの間隔で送る。**
    ///
    /// 溜めは「見えていた時間」で数えるので、まばらに送っても溜まらない。
    /// 実機で届く間隔はこれより開く（`locksInRealTimeWhenFramesArriveSlower` を見よ）。
    private let frame = 0.05

    /// 浮動小数の丸めで境界のどちら側に転ぶか分からないときに足す余白。
    private let margin = 0.01

    private func stabilizer(hold: Double = 0.35, grace: Double = 0.2) -> SealStabilizer {
        SealStabilizer(holdDuration: hold, releaseGrace: grace, frameInterval: frame)
    }

    /// `seal` のフレームを `from` から `duration` 秒ぶん送り、最後の結果を返す。
    @discardableResult
    private func feed(
        _ subject: inout SealStabilizer,
        _ seal: Seal?,
        from start: Double,
        for duration: Double
    ) -> SealStabilizer.Output {
        var output = SealStabilizer.Output.idle
        for step in 0...Int((duration / frame).rounded()) {
            output = subject.ingest(seal, at: start + Double(step) * frame)
        }
        return output
    }

    /// 確定するまでフレームを送り、確定したフレームの時刻を返す。
    ///
    /// 保持時間ちょうどで見ると、0.05 の足し重ねの丸めで 1 フレーム前後して壊れる。
    /// 「何秒ぶん送ったら確定したか」で見れば、丸めに左右されない。
    @discardableResult
    private func lock(
        _ subject: inout SealStabilizer,
        _ seal: Seal,
        from start: Double = 0,
        every cadence: Double? = nil,
        within limit: Double = 1,
        sourceLocation: SourceLocation = #_sourceLocation
    ) -> Double {
        let cadence = cadence ?? frame
        for step in 0...Int((limit / cadence).rounded()) {
            let time = start + Double(step) * cadence
            if subject.ingest(seal, at: time) == .locked(seal: seal) { return time }
        }
        Issue.record("\(limit) 秒ぶん送っても確定しなかった", sourceLocation: sourceLocation)
        return start + limit
    }

    private func expectCharging(
        _ output: SealStabilizer.Output,
        _ seal: Seal,
        _ expected: Double,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard case let .charging(actual, progress) = output else {
            Issue.record("charging ではない: \(output)", sourceLocation: sourceLocation)
            return
        }
        #expect(actual == seal, sourceLocation: sourceLocation)
        #expect(abs(progress - expected) < 0.01, "溜め \(progress) が \(expected) と離れている",
                sourceLocation: sourceLocation)
    }

    // MARK: - 溜めと確定

    @Test("保持時間に満たないうちは確定しない")
    func doesNotLockBeforeHoldDuration() {
        var subject = stabilizer()
        #expect(subject.ingest(.tiger, at: 0) == .charging(seal: .tiger, progress: 0))
        expectCharging(feed(&subject, .tiger, from: frame, for: 0.25), .tiger, 0.3 / 0.35)
    }

    @Test("保持時間ぶん見えていたら確定する")
    func locksAfterHoldDuration() {
        var subject = stabilizer()
        let at = lock(&subject, .horse)
        // 1 フレームの前後は丸めのぶん。
        #expect(abs(at - 0.35) <= frame, "確定が \(at) 秒。保持時間 0.35 秒から離れている")
    }

    /// 実機で `ingest` に届く間隔。
    ///
    /// 間引きは「前回から 0.05 秒以上空いたら通す」なので、届く間隔はカメラの
    /// フレーム周期の倍数になる。30fps なら 2 枚に 1 回で 0.067 秒、24fps なら
    /// 0.083 秒、60fps なら 3 枚に 1 回で 0.05 秒。
    static let arrivals: [Double] = [1.0 / 15, 1.0 / 12, 0.05]

    @Test("カメラが検出より遅くても、実時間どおりに確定する", arguments: Self.arrivals)
    func locksInRealTimeWhenFramesArriveSlower(arrival: Double) {
        var subject = stabilizer()
        // 上限を 1 周期ちょうどで切っていると、ここで保持時間が 0.47 秒まで延びる。
        let at = lock(&subject, .horse, every: arrival)
        #expect(abs(at - 0.35) <= arrival, "確定が \(at) 秒。実時間 0.35 秒から離れている")
    }

    @Test("上限より間隔が開いたら、実時間より遅く確定する")
    func locksLaterWhenFramesArriveSlowerThanTheCredit() {
        var subject = stabilizer()
        // 0.19 秒おきだと 1 枚で上限（0.1 秒）ぶんしか溜まらない。遅くなるのは構わない。
        // 困るのは、見ていない時間を数えて早く確定することだけ。
        let at = lock(&subject, .horse, every: 0.19)
        #expect(abs(at - 0.76) < 0.01, "確定が \(at) 秒。5 枚目の 0.76 秒のはず")
    }

    @Test("確定は 1 度だけ。保持し続けても locked は繰り返さない")
    func lockIsReportedOnce() {
        var subject = stabilizer()
        let at = lock(&subject, .snake)
        #expect(subject.ingest(.snake, at: at + frame) == .held(seal: .snake))
        #expect(subject.ingest(.snake, at: at + frame * 2) == .held(seal: .snake))
    }

    @Test("別の印が 1 枚混ざっても、溜めは残る")
    func oneForeignFrameKeepsTheCharge() {
        var subject = stabilizer()
        feed(&subject, .tiger, from: 0, for: 0.2)

        // 手が少しずれたフレーム。最寄りが隣の印へ飛んでも、溜めを捨てない。
        // 1 枚で 0 に戻していたころは、揺れているあいだ永遠に確定しなかった。
        expectCharging(subject.ingest(.horse, at: 0.25), .tiger, 0.2 / 0.35)

        // 戻ってきたら続きから溜まる。混ざった 1 枚ぶんは数えない（0.3 は据え置き）。
        let at = lock(&subject, .tiger, from: 0.3)
        #expect(abs(at - 0.45) <= frame, "確定が \(at) 秒。残り 0.15 秒ぶんの 0.45 秒のはず")
    }

    // MARK: - 取りこぼし

    @Test("候補が一瞬取れなくても、溜めは残る")
    func keepsChargeThroughAFlicker() {
        var subject = stabilizer()
        feed(&subject, .tiger, from: 0, for: 0.1)

        // 指が重なって特徴量を作れないフレーム。猶予の内側なら溜めを捨てず、
        // 見えていた 0.1 秒ぶんのところで止まる。
        expectCharging(subject.ingest(nil, at: 0.15), .tiger, 0.1 / 0.35)
        expectCharging(subject.ingest(nil, at: 0.25), .tiger, 0.1 / 0.35)
    }

    @Test("取りこぼしたあいだは数えず、戻ったら続きから溜まる")
    func resumesWhereItLeftOff() {
        var subject = stabilizer()
        feed(&subject, .tiger, from: 0, for: 0.1)
        _ = subject.ingest(nil, at: 0.15)

        // 戻ってきたフレームぶんは足さない。溜めは 0.1 秒ぶんのまま。
        expectCharging(subject.ingest(.tiger, at: 0.2), .tiger, 0.1 / 0.35)
        // その次からまた溜まる。
        expectCharging(subject.ingest(.tiger, at: 0.25), .tiger, 0.15 / 0.35)
    }

    @Test("取りこぼしが続くあいだは溜めが増えない")
    func neverChargesWhileTheSealIsMissing() {
        var subject = stabilizer()
        feed(&subject, .tiger, from: 0, for: 0.3)

        // 確定まであと 0.05 秒。ここから取れないフレームがいくら続いても進まない。
        expectCharging(subject.ingest(nil, at: 0.35), .tiger, 0.3 / 0.35)
        expectCharging(subject.ingest(nil, at: 0.4), .tiger, 0.3 / 0.35)
    }

    @Test("猶予を過ぎたら溜めは減り、尽きたら捨てられる")
    func dropsTheChargeOnceItDrainsAway() {
        var subject = stabilizer()
        feed(&subject, .tiger, from: 0, for: 0.1)
        // 次の 1 枚が 0.21 秒後。猶予を過ぎているので、その経過ぶん（0.21 秒）を引く。
        // 溜めは 0.1 秒ぶんしか無いので、ここで尽きる。
        #expect(subject.ingest(nil, at: 0.1 + 0.2 + margin) == .idle)
    }

    @Test("猶予を過ぎても一度に捨てず、減らしながら候補を保つ")
    func drainsInsteadOfWipingAfterTheGrace() {
        var subject = stabilizer()
        feed(&subject, .tiger, from: 0, for: 0.3)

        // 猶予の内側（0.2 秒）は据え置き。
        expectCharging(feed(&subject, nil, from: 0.35, for: 0.1), .tiger, 0.3 / 0.35)
        // 0.5 秒ちょうどは猶予の境界なので踏まない（0.5 - 0.3 が丸めでどちらに転ぶか決まらない）。
        // 過ぎたら 1 枚につき、そのフレームぶんの経過を引く。
        // 候補ごと捨てていたころは、ここが .idle でリングが 0 に戻っていた。
        expectCharging(subject.ingest(nil, at: 0.55), .tiger, 0.2 / 0.35)
        expectCharging(subject.ingest(nil, at: 0.6), .tiger, 0.15 / 0.35)

        // 戻ってきたら続きから。そのフレームぶんは減るだけで足さない。
        expectCharging(subject.ingest(.tiger, at: 0.65), .tiger, 0.1 / 0.35)
        let at = lock(&subject, .tiger, from: 0.7)
        #expect(abs(at - 0.95) <= frame, "確定が \(at) 秒。残り 0.25 秒ぶんの 0.95 秒のはず")
    }

    @Test("別の印の溜めが上回ったら乗り換える")
    func switchesOnceTheOtherSealOutlasts() {
        var subject = stabilizer()
        feed(&subject, .tiger, from: 0, for: 0.1)

        // 形を変えた直後は、まだ前の印のほうが溜まっている。
        expectCharging(subject.ingest(.horse, at: 0.15), .tiger, 0.1 / 0.35)
        expectCharging(subject.ingest(.horse, at: 0.2), .tiger, 0.1 / 0.35)
        // 追いついた時点で乗り換わる（同点なら、いま見えているほうを採る）。
        expectCharging(subject.ingest(.horse, at: 0.25), .horse, 0.1 / 0.35)

        // 乗り換えで出遅れない。新しい印は最初に見えた 0.15 秒から数えて確定する。
        let at = lock(&subject, .horse, from: 0.3)
        #expect(abs(at - 0.5) <= frame, "確定が \(at) 秒。0.15 秒から 0.35 秒ぶんの 0.5 秒のはず")
    }

    // MARK: - フレームが届かない隙間

    @Test("フレームが間引かれても、届いた 1 枚ぶんしか溜めない")
    func creditsOnlyOneDetectionPerFrame() {
        var subject = stabilizer()
        // 検出が重く 0.19 秒おきにしか届かない。猶予の内側なので候補は保つが、
        // 2 枚で 0.38 秒ぶん溜まってはいけない（そのあいだ手を保った証拠は無い）。
        _ = subject.ingest(.tiger, at: 0)
        _ = subject.ingest(.tiger, at: 0.19)
        // 1 枚につき上限（0.1 秒）まで。時刻の差をそのまま足すと 0.38 秒ぶんになる。
        expectCharging(subject.ingest(.tiger, at: 0.38), .tiger, 0.2 / 0.35)
    }

    @Test("フレームが止まっていたあいだは溜めに数えない")
    func doesNotCreditAGapWithNoFramesAtAll() {
        var subject = stabilizer()
        feed(&subject, .tiger, from: 0, for: 0.1)

        // カメラが止まって次のフレームが 3 秒後。そのあいだ手を保っていた保証は無い。
        expectCharging(subject.ingest(.tiger, at: 3), .tiger, 0)
    }

    @Test("フレームが止まったあと最初の 1 枚が取りこぼしなら、溜めを捨てる")
    func dropsTheChargeWhenFramesResumeWithAMiss() {
        var subject = stabilizer()
        feed(&subject, .tiger, from: 0, for: 0.1)
        #expect(subject.ingest(nil, at: 3) == .idle)
    }

    // MARK: - 確定の解除

    @Test("一瞬の検出漏れでは確定が解けない（ヒステリシス）")
    func briefDropoutKeepsLock() {
        var subject = stabilizer()
        let at = lock(&subject, .dog)
        // 猶予 0.2 秒の内側。
        #expect(subject.ingest(nil, at: at + 0.1) == .held(seal: .dog))
        #expect(subject.ingest(.dog, at: at + 0.15) == .held(seal: .dog))
    }

    @Test("猶予を超えて見失うと確定が解ける")
    func longDropoutReleasesLock() {
        var subject = stabilizer()
        let at = lock(&subject, .boar)
        _ = subject.ingest(nil, at: at + frame)
        #expect(subject.ingest(nil, at: at + frame + 0.2 + margin) == .idle)
    }

    @Test("確定が解けた同じフレームで次の候補を拾う")
    func releaseAndPickUpNextCandidateInOneFrame() {
        var subject = stabilizer()
        let at = lock(&subject, .ram)
        // 別の印が取れたら、猶予を待たずに確定を解いて同じフレームで乗り換える。
        expectCharging(subject.ingest(.monkey, at: at + frame), .monkey, 0)
    }

    @Test("溜めが同点なら、いま見えている印、次に名前の順で決まる")
    func breaksTiesByWhatIsVisibleThenByName() {
        var subject = stabilizer()
        // どちらも 0 のまま。いま見えているほうを出す。
        expectCharging(subject.ingest(.boar, at: 0), .boar, 0)
        expectCharging(subject.ingest(.rat, at: frame), .rat, 0)

        // どちらも見えていないフレームでは名前の順（boar < rat）。辞書の並びは呼ぶたびに
        // 変わるので、決め方を置いておかないとリングの印がちらつく。
        expectCharging(subject.ingest(nil, at: frame * 2), .boar, 0)
    }

    @Test("該当なしが続くあいだは idle のまま")
    func staysIdleWithoutCandidate() {
        var subject = stabilizer()
        #expect(subject.ingest(nil, at: 0) == .idle)
        #expect(subject.ingest(nil, at: 1) == .idle)
    }
}
