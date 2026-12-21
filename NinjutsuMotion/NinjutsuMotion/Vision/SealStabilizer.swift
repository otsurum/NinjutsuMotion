import Foundation

/// 印の「結び」を成立させる時間のゲート。
///
/// 1 フレームでも一致したら発動、にすると手を動かす途中の形で誤爆する。
/// 一定時間おなじ印を保てて初めて確定させることで、誤爆を防ぐと同時に
/// **「印を結ぶ」手応えそのもの**になっている。急いでも力んでも成立しない、
/// という体験の芯がここにある。
nonisolated struct SealStabilizer: Sendable, Equatable {
    enum Output: Sendable, Equatable {
        /// どの印にも寄っていない。
        case idle
        /// 保持中。`progress` は 0...1。
        case charging(seal: Seal, progress: Double)
        /// 確定した瞬間。保持し続けても `locked` が繰り返し出ることはない。
        case locked(seal: Seal)
        /// 確定したまま保持が続いている。
        case held(seal: Seal)
    }

    let holdDuration: TimeInterval
    let releaseGrace: TimeInterval
    /// 検出 1 回ぶんの間隔。
    ///
    /// 1 枚のフレームで溜めに足せる量の上限（`maximumCredit`）を決めるために持つ。
    let frameInterval: TimeInterval

    /// フレーム 1 枚で溜めに足せる上限。
    ///
    /// 検出が重いとき、カメラが止まったとき、背面から戻ったときは、`ingest` が
    /// 呼ばれないまま時刻だけが進む。届いた 1 枚でその隙間ぶんを溜めると、
    /// 数枚で確定してしまう。隙間のあいだ手を保っていた証拠はどこにも無い。
    ///
    /// **1 周期ちょうどでは切らない。** 間引きは「前回から 1 周期以上空いたら通す」
    /// なので、実際に届く間隔はカメラのフレームレート次第で 1 周期を超える
    /// （30fps なら 2 フレームに 1 回＝約 0.067 秒）。ちょうどで切ると、そのぶん
    /// 溜まるのが遅くなって保持時間が延びる。
    ///
    /// 2 倍あれば、カメラのフレーム周期が 1 周期以下であるかぎり届く間隔は上限に
    /// 収まり、実時間どおりに溜まる（24fps でも 0.083 秒）。これを超えて間隔が
    /// 開くと、1 枚で上限ぶんしか溜まらないので**実時間より遅く**なる
    /// （0.19 秒おきなら 5 枚目＝約 0.76 秒で確定）。遅くなるのは構わない。
    /// 困るのは、見ていない時間を数えて**早く**確定することだけ。
    private var maximumCredit: TimeInterval { frameInterval * 2 }

    private var candidate: Seal?
    /// 候補が**見えていた時間**の合計。経過時間ではない。
    ///
    /// 取りこぼしたフレームぶんを足すと、手を止めている証拠が無いまま確定してしまう。
    /// カメラが止まって次のフレームが数秒後に届いた場合も同じで、そのあいだ手を
    /// 保っていた保証はどこにも無い。
    private var charged: TimeInterval = 0
    /// 候補を最後に見た時刻。途切れの長さはここから測る。
    private var candidateLastSeen: TimeInterval?
    /// 直前のフレームで候補を取りこぼしたか。そのフレームぶんは `charged` に足さない。
    private var candidateWasMissing = false
    /// 確定済みの印。
    private var lockedSeal: Seal?
    /// 確定済みの印を見失った時刻。猶予のあいだは確定を維持する。
    private var lostSince: TimeInterval?

    init(holdDuration: TimeInterval, releaseGrace: TimeInterval, frameInterval: TimeInterval) {
        self.holdDuration = holdDuration
        self.releaseGrace = releaseGrace
        self.frameInterval = frameInterval
    }

    init(settings: TuningSettings) {
        self.init(
            holdDuration: settings.sealHoldDuration,
            releaseGrace: settings.sealReleaseGrace,
            // 0 以下だと溜まらなくなって行き止まりになるので、下限を敷く。
            frameInterval: 1 / max(settings.detectionsPerSecond, 1)
        )
    }

    /// 1 フレーム分の判定結果を入れて、いまの状態を受け取る。
    ///
    /// - Parameters:
    ///   - seal: そのフレームで最も近かった印。該当なしなら nil。
    ///   - time: 単調増加する時刻（秒）。
    mutating func ingest(_ seal: Seal?, at time: TimeInterval) -> Output {
        // すでに確定している印の扱いが先。保持が続くかぎり維持する。
        if let lockedSeal {
            if seal == lockedSeal {
                lostSince = nil
                return .held(seal: lockedSeal)
            }
            // 取りこぼしのあいだは確定のまま（検出のちらつきで解けないように）。
            // 別の印が取れたのなら形が変わったということなので、猶予は使わない。
            // 1 フレームの誤分類で確定が切れうるが、確定した時点で `WeaveRun` は
            // 次の印へ進んでいる。ここで待つと次の印の溜めが始まらないほうが困る。
            if seal == nil {
                let since = lostSince ?? time
                lostSince = since
                if time - since < releaseGrace { return .held(seal: lockedSeal) }
            }
            self.lockedSeal = nil
            self.lostSince = nil
            // ここで return せずに下へ落ち、同じフレームで次の候補を拾う。
        }

        guard let seal else {
            // どの印にも寄らないフレームが 1 枚来ただけで溜めを捨てない。印は指が
            // 重なる形ばかりで、特徴量を作れないフレームがぱらぱら混ざる。そのたびに
            // 0 へ戻すと、指の重なる印ではいつまでも溜まらない。
            guard let candidate, let lastSeen = candidateLastSeen,
                  time - lastSeen < releaseGrace else {
                forgetCandidate()
                return .idle
            }
            candidateWasMissing = true
            // 見えていないあいだは溜まらない。表示もそこで止める。
            return .charging(seal: candidate, progress: progress)
        }

        if candidate == seal, let lastSeen = candidateLastSeen, time - lastSeen < releaseGrace {
            // 直前も見えていたときだけ、そのフレーム間隔ぶんを足す。取りこぼしを
            // 挟んだぶんは「見えていた時間」ではないので数えない。
            // 足すのは多くても `maximumCredit` まで。間隔が開いていても、届いたのは 1 枚。
            if !candidateWasMissing { charged += min(time - lastSeen, maximumCredit) }
        } else {
            // 別の印に変わったか、猶予を超えて途切れたあと。溜めはやり直し。
            candidate = seal
            charged = 0
        }
        candidateLastSeen = time
        candidateWasMissing = false

        guard charged < holdDuration else {
            lockedSeal = seal
            forgetCandidate()
            return .locked(seal: seal)
        }
        return .charging(seal: seal, progress: progress)
    }

    /// 溜めを 0...1 に写す。
    private var progress: Double {
        guard holdDuration > 0 else { return 1 }
        return (charged / holdDuration).clamped(to: 0...1)
    }

    private mutating func forgetCandidate() {
        candidate = nil
        candidateLastSeen = nil
        candidateWasMissing = false
        charged = 0
    }
}
