import Foundation

/// 印の「結び」を成立させる時間のゲート。
///
/// 1 フレームでも一致したら発動、にすると手を動かす途中の形で誤爆する。
/// 一定時間おなじ印を保てて初めて確定させることで、誤爆を防ぐと同時に
/// **「印を結ぶ」手応えそのもの**になっている。急いでも力んでも成立しない、
/// という体験の芯がここにある。
///
/// 溜めは**印ごとに**持つ。1 つの候補だけを持って「別の印が取れたらやり直し」に
/// していたころは、手を少し上下左右にずらすたびに溜めが 0 に戻った。ブレている
/// あいだ、最寄りの印は隣の印へ飛んだり、どの印にも寄らなかったりするので、
/// 1 枚の取り違えで溜めを捨てると、構えていても永遠に確定しない。
///
/// そのため、数えるのは「続けて保った時間」ではなく**見えていた時間の合計**になる。
/// 猶予の内側で別の印を挟んだぶんは、溜めに足されないだけで差し引かれない。
/// 1 枚 2 枚の取り違えを挟んでも同じ構えを保ったなら確定してよい、という判断。
/// 構えを変えたのなら、新しい印の溜めが上回った時点でそちらへ乗り換わる。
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
    ///
    /// **上限は足すときだけに効かせる。** 減らすほうは実経過ぶんそのまま引く。
    /// 足すのは「見えていた証拠がある分だけ」、減らすのは「時間が経った分だけ」。
    /// 減らす側にも上限を敷くと、カメラが数秒止まっているあいだに溜めが残り、
    /// 手を保っていた証拠が無いまま復帰 1 枚で確定しうる。
    private var maximumCredit: TimeInterval { frameInterval * 2 }

    /// 印 1 つぶんの溜め。
    private struct Charge: Sendable, Equatable {
        /// その印が**見えていた時間**の合計。経過時間ではない。
        ///
        /// 取りこぼしたフレームぶんを足すと、手を止めている証拠が無いまま確定してしまう。
        var seen: TimeInterval
        /// 最後に見た時刻。途切れの長さはここから測る。
        var lastSeenTime: TimeInterval
        /// 最後に見たフレームの番号。「直前のフレームでも見えていたか」をここで見る。
        ///
        /// 時刻の一致で見ると、浮動小数の比較に頼ることになる。番号なら取りこぼしを
        /// 1 枚でも挟んだかどうかがそのまま出る。
        var lastSeenFrame: Int
    }

    /// 印ごとの溜め。見えていない印は猶予を過ぎたぶんから減り、尽きたら消える。
    private var charges: [Seal: Charge] = [:]
    /// これまでに受け取ったフレームの枚数。現在のフレーム番号でもある。
    private var frameCount = 0
    /// 直前のフレームの時刻。経過時間はここから測る。
    private var lastFrameTime: TimeInterval?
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
        let elapsed = max(0, time - (lastFrameTime ?? time))
        let frame = frameCount
        lastFrameTime = time
        frameCount += 1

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

        drain(at: time, by: elapsed)

        guard let seal else {
            // どの印にも寄らないフレームが 1 枚来ただけで溜めを捨てない。印は指が
            // 重なる形ばかりで、特徴量を作れないフレームがぱらぱら混ざる。そのたびに
            // 0 へ戻すと、指の重なる印ではいつまでも溜まらない。
            // 見えていないあいだは溜まらない。表示もそこで止まる。
            return output(preferring: nil)
        }

        let charge: Charge
        if var seen = charges[seal] {
            // 直前のフレームでも見えていたときだけ、そのフレーム間隔ぶんを足す。
            // 取りこぼしを挟んだぶんは「見えていた時間」ではないので数えない。
            // 足すのは多くても `maximumCredit` まで。間隔が開いていても、届いたのは 1 枚。
            if seen.lastSeenFrame == frame - 1 { seen.seen += min(elapsed, maximumCredit) }
            seen.lastSeenTime = time
            seen.lastSeenFrame = frame
            charge = seen
        } else {
            // 猶予を超えて途切れたあと（減りきって消えた）か、初めて見た印。
            charge = Charge(seen: 0, lastSeenTime: time, lastSeenFrame: frame)
        }
        charges[seal] = charge

        guard charge.seen < holdDuration else {
            lockedSeal = seal
            // 確定した時点で溜めは使い切り。残しておくと、解けた直後に居残りの
            // 溜めで別の印が確定しうる。
            charges = [:]
            lostSince = nil
            return .locked(seal: seal)
        }
        return output(preferring: seal)
    }

    /// 最後に見てから猶予を過ぎた印の溜めを、そのフレームぶんの経過で減らす。尽きた印は捨てる。
    ///
    /// 猶予の内側では減らさない。指が重なって 1 枚 2 枚読めないのは常態なので、
    /// そこで減らすと密着する印がいつまでも溜まらない。猶予を過ぎても一度に捨てず
    /// 少しずつ減らすのは、手が戻ってきたときに続きから溜められるようにするため。
    ///
    /// 引くのは**前フレームからの経過そのまま**なので、フレームがまばらに届くときは
    /// 猶予の内側だった時間ぶんまで一度に引く（0.5 秒ぶりの 1 枚なら 0.5 秒ぶん）。
    /// 引きすぎる向きなので、確定が早まることはない。カメラが止まっていたあいだの
    /// 溜めを残さないのも、むしろこちらの都合に合う。
    private mutating func drain(at time: TimeInterval, by elapsed: TimeInterval) {
        guard elapsed > 0, !charges.isEmpty else { return }
        charges = charges.compactMapValues { charge in
            guard time - charge.lastSeenTime > releaseGrace else { return charge }
            var drained = charge
            drained.seen -= elapsed
            return drained.seen > 0 ? drained : nil
        }
    }

    /// いちばん溜まっている印で状態を作る。溜めがどれも無ければ `idle`。
    ///
    /// - Parameter preferred: このフレームで見えた印。溜めが同点のときに優先する
    ///   （カメラの前にある形をリングに出すため）。
    private func output(preferring preferred: Seal?) -> Output {
        guard let leader = charges.max(by: { a, b in
            if a.value.seen != b.value.seen { return a.value.seen < b.value.seen }
            // 同点のとき。いま見えている印を先に、それも並ぶなら名前の順で決める。
            // 辞書の並びは呼ぶたびに変わるので、決め方を置かないと表示がちらつく。
            if (a.key == preferred) != (b.key == preferred) { return b.key == preferred }
            return b.key.rawValue < a.key.rawValue
        }) else { return .idle }
        return .charging(seal: leader.key, progress: progress(of: leader.value))
    }

    /// 溜めを 0...1 に写す。
    private func progress(of charge: Charge) -> Double {
        guard holdDuration > 0 else { return 1 }
        return (charge.seen / holdDuration).clamped(to: 0...1)
    }
}
