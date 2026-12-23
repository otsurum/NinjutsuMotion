import Foundation

/// 術 1 つを結び終えるまでの進行。
///
/// 画面の分岐も判定もここに集めて、**値型のまま**にしてある。カメラもシミュレータも
/// 無しに 1 フレームずつ流し込んでテストできるのが狙い。`CameraController` は
/// フレームを運んでくるだけで、何も判断しない。
nonisolated struct WeaveRun: Sendable, Equatable {
    /// お手本登録がうまくいかなかった理由。
    ///
    /// 理由ごとに案内を変えるのは、利用者の次の一手が違うから
    /// （手が映っていないのか、動きすぎているのか、形が似すぎているのか）。
    enum TeachingFailure: Sendable, Equatable {
        /// 待っても手が 1 フレームも見つからなかった。
        case noHands
        /// 手は見えたが、同じ形を保てた時間が足りなかった。
        case unsteady
        /// 覚えた印どうしが近すぎて見分けられない。
        case tooAlike(Seal, Seal)
    }

    /// お手本登録のあいだ、いま何を待っているか。
    ///
    /// 時間切れの案内（`teachingStalled`）は 90 秒たたないと出ない。そこまで
    /// 「リングが 0 のまま」しか手がかりが無いと、手が映っていないのか形が違うのか
    /// 分からないまま待たされる。毎フレーム更新して案内の文言に出す。
    enum TeachingHint: Sendable, Equatable {
        /// 手がまだ 1 つも見つかっていない。
        case lookingForHands
        /// 手は見えている。形を保ってもらう段階。
        case holding
    }

    enum Stage: Sendable, Equatable {
        /// 術と印の並びの紹介。
        case briefing
        /// `index` 番目の印のお手本を登録している。
        case teaching(index: Int)
        /// `index` 番目のお手本が取れた。次へ進む合図を待っている。
        ///
        /// 覚えた瞬間に次の印へ移ると、手を解く間も気づく間もないまま
        /// 画面だけが進む。ここで一度止めて、覚えたことを見せてから次へ渡す。
        case taught(index: Int)
        /// お手本登録が行き詰まった。ここで止めず、撮り直しか画面操作へ逃がす。
        case teachingStalled(TeachingFailure)
        /// `index` 番目の印を結んでいる。
        case weaving(index: Int)
        /// 全部そろった。
        case complete
    }

    /// 手が 1 フレームも見つからないまま案内を出すまでの秒数。
    ///
    /// 短いと、カメラの前に手を持っていく間に案内が割り込む。急かさずに
    /// 構え直せる長さにしてある。時間切れでも進行は止めず、逃げ道を出すだけ。
    static let noHandsDelay: TimeInterval = 90
    /// 手は見えているのに保持が成立しないまま案内を出すまでの秒数。
    static let unsteadyDelay: TimeInterval = 90

    /// 手が見えなくなってから、案内の文言を切り替えるまでの猶予。
    ///
    /// 印は指が重なる形ばかりで、特徴量を作れないフレームがぱらぱら混ざる。
    /// 1 フレーム欠けるたびに「手が見えません」と出すと、構えている最中ずっと
    /// 文言が点滅して、かえって何が起きているか分からなくなる。
    ///
    /// **貯めを捨てる判断には使わない。** 捨てるのは `attemptRestartGap` を
    /// 超えたときだけ。1 回の欠けで 1 秒以上ぶんの貯めが消えると、リングが
    /// 「始まってすぐ終わる」を繰り返して永遠に貯まらない。
    ///
    /// `SealStabilizer.releaseGrace`（0.2 秒）とは別に持つ。あちらは「形が合わなかった」、
    /// こちらは「手がひとつも見つからなかった」で、後者のほうが粗い失敗なので長くとる。
    static let handsGrace: TimeInterval = 0.8

    /// これより長く手が見えなければ、次に見えたときは「構え直し」とみなす。
    ///
    /// **貯めを捨てるのもここ。** 手を下ろしてこれだけ経ったなら、次に見える形は
    /// さっきまでとは別の構えだと考えてよい。それより短い欠けは、指が重なって
    /// 特徴量を作れなかっただけとして貯めを残す。
    ///
    /// 保持の時間切れ（`unsteadyDelay`）の数え始めをここで仕切り直す。仕切り直さないと、
    /// 手を下ろしてしばらく置いた人が、構え直した直後に時間切れの案内を受ける。
    /// 逆に欠けるたびに仕切り直すと、手がぱらぱらとしか映らない人にはいつまでも
    /// 案内が出ず、行き止まりになる。その両方を避ける長さ。
    static let attemptRestartGap: TimeInterval = 5
    /// 違う印が取れたことを画面に出しておく秒数。
    static let mismatchDuration: TimeInterval = 2.5

    let jutsu: Jutsu
    private(set) var stage: Stage = .briefing
    /// いまの印の保持の進み具合 0...1。
    private(set) var holdProgress: Double = 0
    /// お手本の貯まり具合 0...1。
    private(set) var teachingProgress: Double = 0
    /// お手本登録のあいだ、いま何を待っているか。画面の案内がこれで言い分ける。
    private(set) var teachingHint: TeachingHint = .lookingForHands
    /// 期待と違う印が確定したときの、その印。しばらく経つと消える。
    private(set) var mismatch: Seal?

    private var teacher: SealTeacher
    /// いまのお手本を始めた時刻。
    private var teachingSince: TimeInterval?
    /// いまのお手本で最初に手が見えた時刻。**保持の時間切れはここから数える。**
    ///
    /// お手本を始めた時刻から数えると、カメラの前に手を持っていくのに手間取っただけで
    /// 「保てていない」の案内が出る。手が見えてからどれだけ粘ったかで測る。
    private var handsFirstSeen: TimeInterval?
    /// 最後に手が見えた時刻。**手が外れている時間はここから数える。**
    ///
    /// 一度見えたあとに手が外れたままになる経路でも、同じ時間切れが効くようにする。
    private var handsLastSeen: TimeInterval?
    private var mismatchSince: TimeInterval?

    init(jutsu: Jutsu, teacher: SealTeacher = SealTeacher()) {
        self.jutsu = jutsu
        self.teacher = teacher
    }

    /// 覚えたテンプレート一式。判定器に差し込むために外から読む。
    var library: SealTemplateLibrary { teacher.library }

    /// 覚えた印の集計。端末に残して、次に開いたとき続きから始めるために外から読む。
    var taughtMeasurements: [SealMeasurement] { teacher.taughtMeasurements }

    /// もう覚えてある印の数。紹介で「続きから」と言うために外から読む。
    var taughtCount: Int { jutsu.steps.count { teacher.isComplete(for: $0.seal) } }

    /// いま結ぼうとしている手。結び終えていれば nil。
    var currentStep: Jutsu.Step? {
        switch stage {
        case .teaching(let index), .taught(let index), .weaving(let index):
            index < jutsu.steps.count ? jutsu.steps[index] : nil
        case .briefing, .teachingStalled, .complete:
            nil
        }
    }

    /// 帯で「済み」として示す手の数。
    ///
    /// お手本の段階では覚え終えた数、結ぶ段階では結び終えた数。
    /// どちらの段階かは帯のほうが `phase` で言い分ける。
    var completedCount: Int {
        switch stage {
        case .teaching(let index), .weaving(let index): min(index, jutsu.steps.count)
        // 覚え終えた印そのものを「済み」に入れる。帯と完了マークを食い違わせない。
        case .taught(let index): min(index + 1, jutsu.steps.count)
        case .complete: jutsu.steps.count
        case .briefing, .teachingStalled: 0
        }
    }

    // MARK: - フレームを入れる

    /// 1 フレーム分の観測を入れて進行を進める。
    ///
    /// - Parameter time: 単調増加する時刻（秒）。
    mutating func ingest(_ observation: SealRecognizer.Observation, at time: TimeInterval) {
        expireMismatch(at: time)

        switch stage {
        case .briefing, .teachingStalled, .complete:
            break
        case .taught:
            // 合図を待っているあいだのフレームは使わない。
            // 手を解いた形がテンプレートに混ざらないようにする。
            break
        case .teaching(let index):
            teach(index: index, features: observation.features, at: time)
        case .weaving(let index):
            weave(index: index, output: observation.output, at: time)
        }
    }

    private mutating func teach(index: Int, features: SealFeatures, at time: TimeInterval) {
        guard index < jutsu.steps.count else { return }
        let seal = jutsu.steps[index].seal
        let since = teachingSince ?? time
        teachingSince = since

        guard features.handCount > 0 else {
            // 一瞬の欠けでは文言を変えない（指が重なって特徴量を作れないだけのことが多い）。
            let flicker = handsLastSeen.map { time - $0 < Self.handsGrace } ?? false
            teachingHint = flicker ? .holding : .lookingForHands

            // 手が外れているあいだ、貯めた分はすぐには捨てない。数えるのを止めるだけ。
            // 本当に手を下ろしたとき（構え直しとみなす長さ）にだけ捨てる。
            if let lastSeen = handsLastSeen, time - lastSeen >= Self.attemptRestartGap {
                teacher.discard(seal)
                teachingProgress = 0
                // 保持の時間切れの数え始めも仕切り直す。残したままだと、
                // 構え直した直後に時間切れの案内が出る。
                handsFirstSeen = nil
            }
            if time - (handsLastSeen ?? since) >= Self.noHandsDelay {
                stage = .teachingStalled(.noHands)
            }
            return
        }

        teachingHint = .holding
        if handsFirstSeen == nil { handsFirstSeen = time }
        handsLastSeen = time
        teacher.ingest(features, for: seal)
        teachingProgress = teacher.progress(for: seal)

        guard teacher.isComplete(for: seal) else {
            // 手は見えているのに保持が続かない。ここも行き止まりにしない。
            if time - (handsFirstSeen ?? time) >= Self.unsteadyDelay {
                stage = .teachingStalled(.unsteady)
            }
            return
        }
        teachingProgress = 1
        stage = .taught(index: index)
    }

    private mutating func advanceTeaching(from index: Int) {
        resumeTeaching(from: index + 1)
    }

    private mutating func weave(index: Int, output: SealStabilizer.Output, at time: TimeInterval) {
        guard index < jutsu.steps.count else { return }
        let expected = jutsu.steps[index].seal

        switch output {
        case .idle:
            holdProgress = 0
        case .charging(let seal, let progress):
            holdProgress = seal == expected ? progress : 0
        case .locked(let seal):
            guard seal == expected else {
                // 違う印が取れたことを握りつぶさない。何が取れたのかを画面に出す。
                mismatch = seal
                mismatchSince = time
                holdProgress = 0
                return
            }
            finishStep(index: index)
        case .held:
            // 直前に結んだ印を保持したままでも、次の印を待っているだけ。
            break
        }
    }

    private mutating func finishStep(index: Int) {
        holdProgress = 0
        clearMismatch()
        let next = index + 1
        stage = next < jutsu.steps.count ? .weaving(index: next) : .complete
    }

    private mutating func expireMismatch(at time: TimeInterval) {
        guard let since = mismatchSince else { return }
        if time - since >= Self.mismatchDuration { clearMismatch() }
    }

    private mutating func clearMismatch() {
        mismatch = nil
        mismatchSince = nil
    }

    // MARK: - 画面からの操作

    /// 紹介からお手本登録へ。
    ///
    /// 前に覚えた印は撮り直させない。**中断したところから続ける**のが狙い。
    mutating func begin() {
        guard case .briefing = stage else { return }
        resumeTeaching(from: 0)
    }

    /// `index` から、まだ覚えていない最初の印を探して始める。
    /// 残りが無ければ、見分けがつくかを確かめて本編へ。
    private mutating func resumeTeaching(from index: Int) {
        var next = index
        while next < jutsu.steps.count, teacher.isComplete(for: jutsu.steps[next].seal) {
            next += 1
        }
        guard next < jutsu.steps.count else {
            if let pair = teacher.indistinguishablePair() {
                stage = .teachingStalled(.tooAlike(pair.0, pair.1))
            } else {
                startWeaving()
            }
            return
        }
        beginTeaching(index: next)
    }

    /// 覚えた印を見せたあと、次のお手本（または本編）へ進む。
    mutating func continueTeaching() {
        guard case .taught(let index) = stage else { return }
        advanceTeaching(from: index)
    }

    /// 行き詰まったお手本をやり直す。
    ///
    /// **捨てる範囲は理由で変える。** 手が映らなかった・保てなかったのは、いま撮っている
    /// 印だけの問題なので、前に覚えた印まで撮り直させない。近すぎて見分けられない組が
    /// できたときだけ、全部覚え直す（1 つだけ撮り直しても、また近い組になりやすい）。
    mutating func retryTeaching() {
        guard case .teachingStalled(let failure) = stage else { return }
        if case .tooAlike = failure {
            resetAndTeachFromFirst()
        } else {
            resumeTeaching(from: 0)
        }
    }

    /// 紹介から、覚えてある印を捨てて最初の印から撮り直す。
    mutating func teachEverySealAgain() {
        guard case .briefing = stage else { return }
        resetAndTeachFromFirst()
    }

    #if DEBUG
    /// 段階を問わず、覚えた印を捨てて 1 つ目から撮り直す。**開発ビルドだけ。**
    ///
    /// 判定がずれていることに気づくのは本編の最中なので、紹介まで戻らずにその場から
    /// 撮り直せるようにする。利用者向けの `teachEverySealAgain()` は紹介でしか
    /// 受け付けない（結んでいる最中に覚えた印が消えるのは破壊的すぎる）ので、
    /// **段階の制限だけを外した別の口**にしてある。捨てる範囲は同じ。
    mutating func teachEverySealAgainFromAnyStage() {
        resetAndTeachFromFirst()
    }
    #endif

    /// 覚えてある印を捨てて、1 つ目の印から撮り直す。段階は見ない。
    ///
    /// 近すぎる組ができたときの撮り直し（`retryTeaching()`）と同じ中身。1 つだけ
    /// 撮り直してもまた近い組になりやすいので、どの入口からでも全部捨てる。
    private mutating func resetAndTeachFromFirst() {
        teacher.reset()
        beginTeaching(index: 0)
    }

    /// カメラを使わず、画面のタップで結ぶ経路へ移る。
    ///
    /// カメラが無い・許可されない・お手本が成立しないときに、ここで体験を続けられるようにする。
    mutating func weaveByHand() {
        switch stage {
        case .briefing, .teaching, .taught, .teachingStalled:
            startWeaving()
        case .weaving, .complete:
            break
        }
    }

    /// いまの印を画面の操作で結ぶ。
    mutating func completeCurrentByHand() {
        guard case .weaving(let index) = stage else { return }
        finishStep(index: index)
    }

    /// もう一度最初の印から結ぶ。お手本は覚えたままにする。
    mutating func restart() {
        guard case .complete = stage else { return }
        startWeaving()
    }

    /// 画面が隠れているあいだのフレームでテンプレートを作らないよう、いまの貯めを捨てる。
    mutating func discardCurrentTeaching() {
        guard case .teaching(let index) = stage, index < jutsu.steps.count else { return }
        teacher.discard(jutsu.steps[index].seal)
        teachingProgress = 0
        teachingHint = .lookingForHands
        teachingSince = nil
        handsFirstSeen = nil
        handsLastSeen = nil
    }

    private mutating func beginTeaching(index: Int) {
        stage = .teaching(index: index)
        // 結ぶ段階から戻ってくる経路（開発用の撮り直し）があるので、保持の進みも戻す。
        // 残したままだと、次に本編へ入ったときリングが途中から始まって見える。
        holdProgress = 0
        teachingProgress = 0
        teachingHint = .lookingForHands
        teachingSince = nil
        handsFirstSeen = nil
        handsLastSeen = nil
        clearMismatch()
    }

    private mutating func startWeaving() {
        stage = .weaving(index: 0)
        holdProgress = 0
        teachingProgress = 0
        teachingHint = .lookingForHands
        teachingSince = nil
        handsFirstSeen = nil
        handsLastSeen = nil
        clearMismatch()
    }
}
