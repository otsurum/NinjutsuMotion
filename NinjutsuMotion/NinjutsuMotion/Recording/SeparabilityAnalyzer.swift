import Foundation

/// 印 1 種類分の計測結果。
nonisolated struct SealMeasurement: Codable, Sendable, Equatable {
    var seal: Seal
    var frameCount: Int
    /// 特徴量を計算できたフレーム数。遮蔽の多い印ほど減る。
    var usableFrameCount: Int
    /// 特徴量ごとの中央値。テンプレートの中心になる。
    var center: [String: Double]
    /// 特徴量ごとの四分位範囲。テンプレートの許容幅のもとになる。
    var spread: [String: Double]

    /// 特徴量を計算できたフレームの割合。**これが低い印はゲーム本編に出さない。**
    var detectionRate: Double {
        frameCount > 0 ? Double(usableFrameCount) / Double(frameCount) : 0
    }
}

/// 観測から「どの印が判別できるか」を割り出す。
///
/// 机上でどの印を使うか決め打ちすると、認識できない印をゲームの必須要素にしてしまう。
/// 採用も、お手本登録で作るテンプレートも、この集計を通す。
nonisolated enum SeparabilityAnalyzer {

    /// 特徴量の並びから 1 種類分を集計する。
    ///
    /// - Parameters:
    ///   - usable: 手が写っていたフレームの特徴量だけ（`handCount > 0`）。
    ///   - frameCount: 撮ったフレーム数。検出率の分母になる。
    static func measure(usable: [SealFeatures], seal: Seal, frameCount: Int) -> SealMeasurement {
        let values = usable.map { $0.flattened() }

        // 特徴量ごとに、観測できたフレームの値を集める。
        var samplesByFeature: [String: [Double]] = [:]
        for frame in values {
            for (name, value) in frame where value.isFinite {
                samplesByFeature[name, default: []].append(value)
            }
        }

        var center: [String: Double] = [:]
        var spread: [String: Double] = [:]
        for (name, samples) in samplesByFeature {
            // 半分以上のフレームで観測できた特徴だけを採用する。
            // たまたま 1 フレーム見えただけの特徴でテンプレートを作らないため。
            guard samples.count * 2 >= values.count else { continue }
            center[name] = median(samples)
            spread[name] = interquartileRange(samples)
        }

        return SealMeasurement(
            seal: seal,
            frameCount: frameCount,
            usableFrameCount: values.count,
            center: center,
            spread: spread
        )
    }

    /// 2 つの印がどれだけ離れているか。
    ///
    /// 特徴量ごとに「中心の差 ÷ ばらつきの和」を出し、その**最大値**を返す。
    /// 最大を採るのは、1 つでもきれいに分ける特徴があれば判別できるから。
    /// 平均にすると、効かない特徴がたくさんあるだけで分離度が薄まってしまう。
    static func separation(between a: SealMeasurement, and b: SealMeasurement) -> Double {
        var best = 0.0
        for (name, centerA) in a.center {
            guard let centerB = b.center[name] else { continue }
            let spreadSum = (a.spread[name] ?? 0) + (b.spread[name] ?? 0)
            // ばらつきがゼロなら、差があるかどうかだけで判断する。
            let score = spreadSum > 0
                ? abs(centerA - centerB) / spreadSum
                : (abs(centerA - centerB) > 0 ? .greatestFiniteMagnitude : 0)
            best = max(best, score)
        }
        return best
    }

    /// 許容幅の下限。**ばらつきの無い印を、当たらない印にしないため。**
    ///
    /// 許容幅はばらつき（四分位範囲）の定数倍で作る。ところが、両手を組んでじっと
    /// 保てる印ほどお手本中のばらつきが小さく、許容幅がほぼ 0 になる。距離は
    /// 「はみ出し ÷ 許容幅」なので、0 に近い許容幅はほんのわずかな違いを何十倍にも
    /// 拡大する。特徴が数十ある中で 1 つでもそうなると平均が跳ね上がり、その印だけ
    /// 当たらなくなる。**きれいに撮れた印ほど当たらない**という逆転が起きていた。
    ///
    /// 特徴量はどれも手の大きさで正規化してあって、おおむね 0...2 の幅に収まる
    /// （伸び具合は 0...1、隣の指の開きはラジアン、向きは単位ベクトルの成分）。
    /// そこへの 0.05 なので、隣の印と混ざるほどには広げない。
    static let minimumTolerance = 0.05

    /// 握った指の許容幅の下限。**緩く握っただけで印が成立しなくなるのを防ぐ。**
    ///
    /// ばらつき（四分位範囲）が測っているのは「1 回の構えをどれだけ静かに保てたか」
    /// だけで、あとで同じ印を結び直したときのずれは入らない。握りの深さはその差が
    /// 大きい代表で、お手本より少し緩く握るたびに当たらなくなっていた
    /// （実機で出たのは両手とも握る Boar。握る指が 8 本あるぶん、1 本あたりの
    /// はみ出しが小さくても距離の平均が上がるため、と見ている）。
    ///
    /// 伸び具合は握ると 0.3 前後、伸ばすと 1 に近い。0.2 は「緩く握った拳」までを
    /// 認めて「半開きの手」は認めない幅。**当て推量なので次の実測で確かめる。**
    static let curledFingerTolerance = 0.2

    /// この伸び具合を下回る指を「握っている」とみなす。
    ///
    /// **伸ばした指の側は広げない。** 伸びているか握っているかは、握る印と
    /// 人差し指を立てる印を分ける主な手がかりなので、そこを緩めると取り違える。
    static let curledStraightness = 0.7

    /// 計測からテンプレートを作る。
    ///
    /// 許容幅はばらつきの定数倍で、下限は `minimumTolerance`
    /// （握った指だけ `curledFingerTolerance`）。
    /// 広げるほど通りやすくなるが、隣の印と混ざりやすくなる。
    static func template(
        from measurement: SealMeasurement,
        toleranceMultiplier: Double = 1.5
    ) -> SealTemplate {
        var tolerance: [String: Double] = [:]
        for (name, value) in measurement.spread {
            let lowerBound = isCurledFinger(name, in: measurement)
                ? curledFingerTolerance
                : minimumTolerance
            tolerance[name] = max(value * toleranceMultiplier, lowerBound)
        }
        return SealTemplate(
            seal: measurement.seal,
            center: measurement.center,
            tolerance: tolerance,
            weight: nil
        )
    }

    /// 握った指の伸び具合か。許容幅の下限を分けるのに使う。
    ///
    /// 中心値で見るので、お手本でその指を握っていた印だけが広がる。
    /// 伸ばしていた指は、同じ名前の特徴でも下限は `minimumTolerance` のまま。
    private static func isCurledFinger(_ name: String, in measurement: SealMeasurement) -> Bool {
        guard name.contains(SealFeatures.straightnessKeyInfix),
              let center = measurement.center[name] else { return false }
        return center < curledStraightness
    }

    // MARK: - 統計

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[middle - 1] + sorted[middle]) / 2
            : sorted[middle]
    }

    /// 四分位範囲。外れ値に強いばらつきの指標。
    static func interquartileRange(_ values: [Double]) -> Double {
        guard values.count >= 4 else {
            guard let low = values.min(), let high = values.max() else { return 0 }
            return high - low
        }
        let sorted = values.sorted()
        return percentile(sorted, 0.75) - percentile(sorted, 0.25)
    }

    /// 線形補間による分位点。`sorted` は昇順であること。
    static func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        guard sorted.count > 1 else { return sorted[0] }
        let position = fraction * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        let weight = position - Double(lower)
        return sorted[lower] * (1 - weight) + sorted[upper] * weight
    }
}

#if DEBUG
/// 十二支 12 種の分離度を測って採用を決める部分。**開発用の経路。**
///
/// 本編（お手本登録）は上の集計だけを使う。こちらは記録した JSON を Mac で
/// かけ直すためのもので、提出するビルドには入らない。
nonisolated extension SeparabilityAnalyzer {

    /// 記録 1 本を集計する。ラベルの無い記録は対象外。
    ///
    /// 床の既定を本編と同じ値にしてあるのは、**集計と本編を別の条件で測らない**ため。
    /// 別の値を渡せるようにしてあるのは、撮り直さずに床を振って比べられるようにするため
    /// （記録には素の信頼度がそのまま入っている）。
    static func measure(
        _ recording: HandRecording,
        minimumJointConfidence: Double = TuningSettings.default.minimumJointConfidence
    ) -> SealMeasurement? {
        guard let seal = recording.label else { return nil }

        // 手が 1 つも写っていないフレームは検出率の分母にだけ数え、分子には入れない。
        let usable = recording
            .features(minimumJointConfidence: minimumJointConfidence)
            .filter { $0.handCount > 0 }
        return measure(usable: usable, seal: seal, frameCount: recording.frames.count)
    }

    /// 印を見送った理由。
    ///
    /// 文字列ではなく列挙にしてあるのは、直書きの文言を残さないため
    /// （表示が要るようになったら String Catalog から引く）。
    enum Rejection: Sendable, Equatable {
        /// 特徴量を計算できたフレームが少なすぎる。
        case detectionRateTooLow(rate: Double, required: Double)
        /// すでに採用した印と特徴量空間で近すぎる。
        case tooCloseTo(Seal, separation: Double)
        /// 採用枠が埋まっている。
        case limitReached(limit: Int)
    }

    struct Report: Sendable, Equatable {
        /// 採用する印。検出率が高く、互いに十分離れているもの。
        var selected: [Seal]
        /// 見送る印と理由。
        var rejected: [(seal: Seal, reason: Rejection)]
        /// 採用した印どうしの最小分離度。
        var minimumSeparation: Double

        static func == (lhs: Report, rhs: Report) -> Bool {
            lhs.selected == rhs.selected
                && lhs.minimumSeparation == rhs.minimumSeparation
                && lhs.rejected.map(\.seal) == rhs.rejected.map(\.seal)
                && lhs.rejected.map(\.reason) == rhs.rejected.map(\.reason)
        }
    }

    /// 採用する印を選ぶ。
    ///
    /// 検出率の高い順に採り、すでに採った印と十分離れているものだけを足していく。
    /// 印の種類数より**認識の確実さを優先する**（認識しない印はそのまま
    /// 「動かないアプリ」になるため）。
    static func report(
        for measurements: [SealMeasurement],
        minimumDetectionRate: Double = 0.8,
        minimumSeparation: Double = 1.0,
        limit: Int = 6
    ) -> Report {
        var selected: [SealMeasurement] = []
        var rejected: [(seal: Seal, reason: Rejection)] = []

        for measurement in measurements.sorted(by: { $0.detectionRate > $1.detectionRate }) {
            guard measurement.detectionRate >= minimumDetectionRate else {
                rejected.append((measurement.seal, .detectionRateTooLow(
                    rate: measurement.detectionRate,
                    required: minimumDetectionRate
                )))
                continue
            }
            guard selected.count < limit else {
                rejected.append((measurement.seal, .limitReached(limit: limit)))
                continue
            }

            var closest: (seal: Seal, separation: Double)?
            for existing in selected {
                let gap = separation(between: existing, and: measurement)
                guard gap < minimumSeparation else { continue }
                if let current = closest, current.separation <= gap { continue }
                closest = (existing.seal, gap)
            }
            if let closest {
                rejected.append((measurement.seal, .tooCloseTo(closest.seal, separation: closest.separation)))
                continue
            }
            selected.append(measurement)
        }

        var worst = Double.greatestFiniteMagnitude
        for i in 0..<selected.count {
            for j in (i + 1)..<selected.count {
                worst = min(worst, separation(between: selected[i], and: selected[j]))
            }
        }

        return Report(
            selected: selected.map(\.seal),
            rejected: rejected,
            minimumSeparation: selected.count > 1 ? worst : 0
        )
    }
}
#endif
