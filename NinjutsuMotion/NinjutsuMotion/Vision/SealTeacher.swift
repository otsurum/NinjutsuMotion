import Foundation

/// 遊ぶ人自身の手から印のテンプレートを作る。
///
/// `SealTemplates.json` を同梱せずにこうしているのは、実測していない数値を
/// 書き起こさないため（`NOTES/phase2-measurement.md`）。手の大小・指の長さ・
/// カメラとの距離は人によって違うので、その人の手で覚えたほうが素直に当たる。
///
/// 集計そのものは Phase 2 で書いた `SeparabilityAnalyzer` をそのまま使う。
nonisolated struct SealTeacher: Sendable, Equatable {
    /// テンプレートを作るのに要る、特徴量を計算できたフレーム数。
    let requiredFrameCount: Int
    /// この分離度を下回る組は「見分けられない」とみなす。
    /// 値は Phase 2 の採用判定（`SeparabilityAnalyzer.report`）と揃えてある。
    ///
    /// 1.0 は「中心の差がばらつきの和とちょうど同じ」。両手を組む印どうし
    /// （Bird と Boar）がここで止まって先へ進めなかったので、1.5 から下げた。
    /// 下げたぶん、見分けの難しい組も本編に入る。取り違えるなら、しきい値を
    /// もう一段下げるのではなく、分ける特徴を足すほうで直す。
    let minimumSeparation: Double

    /// 撮っている途中の印の、生の特徴量。要るフレーム数に届いたら集計して捨てる。
    private var samples: [Seal: [SealFeatures]] = [:]
    /// 覚え終えた印の集計。**ここに入った印だけが「覚えた」。**
    ///
    /// 生の特徴量ではなく集計で持つのは、これがそのまま保存する単位になるから。
    /// テンプレートも分離度もここから出るので、再開のときに撮り直さずに済む。
    private var learned: [Seal: SealMeasurement] = [:]

    init(
        requiredFrameCount: Int = 30,
        minimumSeparation: Double = 1.0,
        learned: [SealMeasurement] = []
    ) {
        self.requiredFrameCount = max(1, requiredFrameCount)
        self.minimumSeparation = minimumSeparation
        self.learned = Dictionary(learned.map { ($0.seal, $0) }, uniquingKeysWith: { _, last in last })
    }

    /// 1 フレーム分を貯める。手が写っていないフレームは数えない。
    ///
    /// 要るフレーム数に届いた時点で集計して `learned` へ移し、生の貯めは捨てる。
    mutating func ingest(_ features: SealFeatures, for seal: Seal) {
        guard features.handCount > 0 else { return }
        guard learned[seal] == nil else { return }

        var collected = samples[seal] ?? []
        collected.append(features)
        guard collected.count >= requiredFrameCount else {
            samples[seal] = collected
            return
        }
        samples[seal] = nil
        learned[seal] = SeparabilityAnalyzer.measure(
            usable: collected,
            seal: seal,
            frameCount: collected.count
        )
    }

    func frameCount(for seal: Seal) -> Int {
        learned[seal] != nil ? requiredFrameCount : (samples[seal]?.count ?? 0)
    }

    /// 貯まり具合 0...1。リングの表示に使う。
    func progress(for seal: Seal) -> Double {
        Double(frameCount(for: seal)) / Double(requiredFrameCount)
    }

    func isComplete(for seal: Seal) -> Bool {
        learned[seal] != nil
    }

    /// 撮っている途中の貯めを捨てる。手が外れたときの撮り直しに使う。
    /// 覚え終えた印はここでは消さない。
    mutating func discard(_ seal: Seal) {
        samples[seal] = nil
    }

    mutating func reset() {
        samples = [:]
        learned = [:]
    }

    /// 覚えた印の集計。保存して、次に開いたとき `init(learned:)` へ戻す。
    var taughtMeasurements: [SealMeasurement] {
        taughtSeals.compactMap { learned[$0] }
    }

    /// 覚え終えた印の集計。撮っている途中の印は返さない。
    func measurement(for seal: Seal) -> SealMeasurement? {
        learned[seal]
    }

    /// 覚えた印からテンプレート一式を作る。
    ///
    /// **覚え終えた印だけを入れる。** 撮っている途中の貯めから作ったテンプレートは、
    /// 手を動かしている最中の形を含みうる。それを判定器に渡すと本編で当たらなくなる。
    var library: SealTemplateLibrary {
        SealTemplateLibrary(
            templates: taughtMeasurements.map { SeparabilityAnalyzer.template(from: $0) }
        )
    }

    /// 見分けのつかない組があれば返す。**本編に入る前にここで止める。**
    ///
    /// 黙って通すと、本編で別の印に取り違え続ける（＝動かないアプリ）になる。
    func indistinguishablePair() -> (Seal, Seal)? {
        let seals = taughtSeals
        guard seals.count > 1 else { return nil }
        for index in 0..<(seals.count - 1) {
            guard let a = measurement(for: seals[index]) else { continue }
            for other in (index + 1)..<seals.count {
                guard let b = measurement(for: seals[other]) else { continue }
                if SeparabilityAnalyzer.separation(between: a, and: b) < minimumSeparation {
                    return (seals[index], seals[other])
                }
            }
        }
        return nil
    }

    /// 覚えてある印。順序を決めておかないと、テンプレートの並びも組の報告も毎回変わる。
    private var taughtSeals: [Seal] {
        learned.keys.sorted { $0.rawValue < $1.rawValue }
    }
}
