import Foundation

/// 片手分の特徴量。
///
/// どれも**スケール不変**（手の大小・カメラからの距離に影響されない）で、
/// `straightness` と `adjacentSpread` は**回転不変**でもある（手の向きを変えても値が変わらない）。
/// これにより、計測した人と遊ぶ人の手が違っても同じテンプレートで判定できる。
nonisolated struct HandFeatures: Sendable, Equatable, Codable {
    /// 指ごとの「伸びているか」。0 に近いほど曲がっている。おおむね 0...1。
    ///
    /// 付け根から先端までの直線距離 ÷ 関節をたどった実長。まっすぐなら両者が一致して 1、
    /// 握ると直線距離だけが縮むので小さくなる。回転させても比は変わらない。
    var straightness: [Finger: Double]

    /// 隣り合う指の開き（ラジアン）。親指-人差し指から薬指-小指までの 4 組を、
    /// 組の番号（0...3）で引く。
    ///
    /// 配列ではなく番号引きにしてあるのは、どちらかの指が隠れた組を飛ばしたときに、
    /// 後ろの組の番号がずれないようにするため。ずれると、別の組の値として照合される。
    var adjacentSpread: [Int: Double]

    /// 親指と人差し指の先端の距離（手の大きさで正規化）。輪を作る印で効く。
    ///
    /// どちらかの先端が隠れていれば nil。**番兵の数値では置かない。**
    /// `greatestFiniteMagnitude` を入れていたころは、それが `isFinite` を満たすせいで
    /// 照合から外れず、先端の隠れた印に 10^308 の差が立って永久に当たらなかった。
    var thumbIndexPinch: Double?

    /// 手のひらの向き（ラジアン）。手首から中指の付け根へのベクトルの角度。
    /// これだけは回転不変ではない。印の「縦か横か」を見るために意図的に残している。
    var palmAngle: Double

    /// 手の大きさ。正規化座標上の値なので、画面内での手の占有度でもある。
    var scale: Double

    /// 観測できた関節の割合。遮蔽の多い印ほど下がるので、信頼度の目安に使う。
    var jointCoverage: Double
}

nonisolated extension HandFeatures {
    /// 観測から特徴量を計算する。
    ///
    /// 手首と中指の付け根が無い場合と、長さを測れた指が
    /// `minimumMeasurableFingers` に満たない場合は nil を返す。
    /// 手首と中指の付け根は、大きさの基準が作れないので必須にしている。
    /// **それ以外は、測れたぶんだけ入れて測れなかったぶんは入れない。**
    /// 印は指が重なる形ばかりで、隠れた指が 1 本あるたびに手ごと捨てていると、
    /// 見えている指の情報まで巻き添えで消える。テンプレートは「お手本の半分以上の
    /// フレームで見えた特徴」だけを使うので、隠れがちな指は自然と判定から外れる。
    ///
    /// - Parameter minimumJointConfidence: この信頼度未満の関節は無かったことにする。
    ///   既定の 0 は「床なし」。本編の経路は `TuningSettings` の値を渡す。
    init?(_ sample: HandSample, minimumJointConfidence: Double = 0) {
        guard let wrist = sample.joint(.wrist, minimumConfidence: minimumJointConfidence),
              let middleMCP = sample.joint(.middleMCP, minimumConfidence: minimumJointConfidence)
        else { return nil }

        let scale = JointPoint.distance(wrist, middleMCP)
        guard scale > 0 else { return nil }

        var straightness: [Finger: Double] = [:]
        for finger in Finger.allCases {
            if let value = Self.straightness(
                of: finger,
                in: sample,
                minimumJointConfidence: minimumJointConfidence
            ) {
                straightness[finger] = value
            }
        }
        // 1 本も測れない観測は、手というより検出の取り違えとみなす。
        guard straightness.count >= Self.minimumMeasurableFingers else { return nil }

        var spreads: [Int: Double] = [:]
        let fingers = Finger.allCases
        for index in 0..<(fingers.count - 1) {
            if let angle = Self.angleBetween(
                fingers[index],
                fingers[index + 1],
                in: sample,
                minimumJointConfidence: minimumJointConfidence
            ) {
                spreads[index] = angle
            }
        }

        let pinch: Double? = {
            // 先端が隠れている印もある。欠けたら、この特徴そのものを入れない。
            guard let thumb = sample.joint(.thumbTip, minimumConfidence: minimumJointConfidence),
                  let index = sample.joint(.indexTip, minimumConfidence: minimumJointConfidence)
            else { return nil }
            return JointPoint.distance(thumb, index) / scale
        }()

        let visibleJoints = HandJointName.allCases.count { name in
            sample.joint(name, minimumConfidence: minimumJointConfidence) != nil
        }

        self.init(
            straightness: straightness,
            adjacentSpread: spreads,
            thumbIndexPinch: pinch,
            palmAngle: atan2(middleMCP.y - wrist.y, middleMCP.x - wrist.x),
            scale: scale,
            jointCoverage: Double(visibleJoints) / Double(HandJointName.allCases.count)
        )
    }

    /// 特徴量として認めるのに要る、長さを測れた指の本数。
    ///
    /// 1 本では形について何も言えず、Vision が手でないものを手と取り違えたときにも
    /// 通ってしまう。2 本あれば、少なくとも「伸びているか／曲がっているか」が言える。
    static let minimumMeasurableFingers = 2

    /// 指 1 本の形を論じるのに要る関節の数。
    ///
    /// 2 点では直線距離と実長が必ず一致するので、曲がり具合が常に 1 になる。
    static let minimumChainJoints = 3

    /// 付け根から**連続して取れている**関節。先端が隠れた指でも根元までは読める。
    ///
    /// 途中で欠けたらそこで打ち切るのは、飛ばしてつなぐと曲がり具合を
    /// 過小評価するため（握った指の付け根と先端を直結すると、まっすぐに見える）。
    private static func chainPrefix(
        of finger: Finger,
        in sample: HandSample,
        minimumJointConfidence: Double
    ) -> [JointPoint] {
        var points: [JointPoint] = []
        for name in finger.chain {
            guard let point = sample.joint(name, minimumConfidence: minimumJointConfidence) else {
                break
            }
            points.append(point)
        }
        return points
    }

    /// 指がどれだけまっすぐか。直線距離 ÷ 関節をたどった距離。
    ///
    /// 密着する印は先端から隠れるので、取れている分だけで測る。4 関節ぶんで測った値と
    /// 3 関節ぶんで測った値は厳密には別物だが、お手本も本編も同じ規則で測るので
    /// 許容幅（実測のばらつき × 1.5）の内側に収まる前提にしている。
    private static func straightness(
        of finger: Finger,
        in sample: HandSample,
        minimumJointConfidence: Double
    ) -> Double? {
        let points = chainPrefix(
            of: finger,
            in: sample,
            minimumJointConfidence: minimumJointConfidence
        )
        guard points.count >= minimumChainJoints else { return nil }

        var pathLength = 0.0
        for index in 0..<(points.count - 1) {
            pathLength += JointPoint.distance(points[index], points[index + 1])
        }
        guard pathLength > 0 else { return nil }

        let direct = JointPoint.distance(points[0], points[points.count - 1])
        return direct / pathLength
    }

    /// 2 本の指の向きがなす角。各指は「付け根 → 取れている最先端」のベクトルで表す。
    ///
    /// `straightness` と同じ事情を抱える。先端が見えるフレームと隠れるフレームで
    /// ベクトルの終点が変わるので、密着する印で先端が出入りすると値が動く。
    /// 実測でこの揺れが許容幅に収まらなければ、使った関節数を名前に織り込む
    /// （`NOTES/phase2-measurement.md` の宿題）。
    private static func angleBetween(
        _ a: Finger,
        _ b: Finger,
        in sample: HandSample,
        minimumJointConfidence: Double
    ) -> Double? {
        guard let first = direction(of: a, in: sample, minimumJointConfidence: minimumJointConfidence),
              let second = direction(of: b, in: sample, minimumJointConfidence: minimumJointConfidence)
        else { return nil }

        let cosine = ((first.dx * second.dx + first.dy * second.dy)
            / (first.length * second.length)).clamped(to: -1...1)
        return acos(cosine)
    }

    /// 指の向き。付け根から、連続して取れている最先端へ。
    private static func direction(
        of finger: Finger,
        in sample: HandSample,
        minimumJointConfidence: Double
    ) -> (dx: Double, dy: Double, length: Double)? {
        let points = chainPrefix(
            of: finger,
            in: sample,
            minimumJointConfidence: minimumJointConfidence
        )
        guard points.count >= 2 else { return nil }

        let dx = points[points.count - 1].x - points[0].x
        let dy = points[points.count - 1].y - points[0].y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return nil }
        return (dx, dy, length)
    }
}

/// 両手まとめた 1 フレーム分の特徴量。印の判定はこの単位で行う。
nonisolated struct SealFeatures: Sendable, Equatable, Codable {
    var left: HandFeatures?
    var right: HandFeatures?

    /// 両手の手首の距離（両手の大きさの平均で正規化）。
    /// 「合わせる／離す」を分ける主要な手がかりなので、片手しか写っていなければ nil。
    var handSeparation: Double?

    /// 指の同定に頼らない形の特徴。両手まとめて 1 つ。
    /// 関節が 3 点に満たないフレームでは nil。
    var envelope: PoseEnvelope?

    var handCount: Int { (left == nil ? 0 : 1) + (right == nil ? 0 : 1) }
}

nonisolated extension SealFeatures {
    init(samples: [HandSample], minimumJointConfidence: Double = 0) {
        let (left, right) = Self.assign(samples, minimumJointConfidence: minimumJointConfidence)

        let leftScale = left?.scale(minimumConfidence: minimumJointConfidence) ?? 0
        let rightScale = right?.scale(minimumConfidence: minimumJointConfidence) ?? 0

        let separation: Double? = {
            guard let leftSample = left, let rightSample = right,
                  let leftWrist = leftSample.joint(.wrist, minimumConfidence: minimumJointConfidence),
                  let rightWrist = rightSample.joint(.wrist, minimumConfidence: minimumJointConfidence)
            else { return nil }
            let meanScale = (leftScale + rightScale) / 2
            guard meanScale > 0 else { return nil }
            return JointPoint.distance(leftWrist, rightWrist) / meanScale
        }()

        // 包絡は両手ぶんの関節をまとめて measure する。片手しか写らなくても出す。
        let present = [left, right].compactMap { $0 }
        let points = present.flatMap { sample in
            HandJointName.allCases.compactMap {
                sample.joint($0, minimumConfidence: minimumJointConfidence)
            }
        }
        let scales = [leftScale, rightScale].filter { $0 > 0 }
        let meanScale = scales.isEmpty ? 0 : scales.reduce(0, +) / Double(scales.count)

        self.init(
            left: left.flatMap { HandFeatures($0, minimumJointConfidence: minimumJointConfidence) },
            right: right.flatMap { HandFeatures($0, minimumJointConfidence: minimumJointConfidence) },
            handSeparation: separation,
            envelope: PoseEnvelope(points: points, scale: meanScale)
        )
    }

    /// 左右の振り分け。
    ///
    /// 手が 2 つあるときは **画像内の位置**（手首が左にあるほうを `left`）で決める。
    /// 両手を密着させると Vision の chirality はフレームごとに入れ替わり、
    /// 入れ替わるたびに `left.*` / `right.*` の名前が丸ごと移って、
    /// せっかく作ったテンプレートから外れるため。前面カメラの映像は左右が反転して
    /// いるが、お手本も本編も同じ映像を見るので、一貫してさえいれば足りる。
    ///
    /// 手が 1 つのときは比べる相手がいないので、従来どおり chirality に従う。
    static func assign(
        _ samples: [HandSample],
        minimumJointConfidence: Double
    ) -> (left: HandSample?, right: HandSample?) {
        // Vision には `maximumHandCount = 2` を渡しているので、3 つ以上は来ない。
        let candidates = Array(samples.prefix(2))

        guard candidates.count == 2 else {
            guard let only = candidates.first else { return (nil, nil) }
            switch only.chirality {
            case .right: return (nil, only)
            // 左右が分からない手は左に入れる（片手だけの印でも捨てないため）。
            case .left, .unknown: return (only, nil)
            }
        }

        let first = candidates[0]
        let second = candidates[1]
        let firstX = anchorX(of: first, minimumJointConfidence: minimumJointConfidence)
        let secondX = anchorX(of: second, minimumJointConfidence: minimumJointConfidence)
        return firstX <= secondX ? (first, second) : (second, first)
    }

    /// 振り分けに使う横位置。手首が読めないフレームでは、見えている関節の平均で代える。
    private static func anchorX(of sample: HandSample, minimumJointConfidence: Double) -> Double {
        if let wrist = sample.joint(.wrist, minimumConfidence: minimumJointConfidence) {
            return wrist.x
        }
        let xs = HandJointName.allCases.compactMap {
            sample.joint($0, minimumConfidence: minimumJointConfidence)?.x
        }
        guard !xs.isEmpty else { return 0 }
        return xs.reduce(0, +) / Double(xs.count)
    }

    /// テンプレート照合のために、特徴量を名前付きの数値へ平らにする。
    ///
    /// 名前でやり取りすることで、計測から作るテンプレート JSON がコード変更なしに
    /// 特徴を足し引きできる。
    /// `flattened()` が手の数を入れる名前。分類器が明示のゲートに使う。
    static let handCountKey = "handCount"

    /// 包絡の特徴に付く接頭辞。分類器がそろい具合の計算から外すのに使う。
    static let envelopeKeyPrefix = "envelope."

    /// 指の伸び具合に付く名前の中置き。
    /// `SeparabilityAnalyzer` が、握った指だけ許容幅の下限を分けるのに使う。
    static let straightnessKeyInfix = ".straightness."

    func flattened() -> [String: Double] {
        var values: [String: Double] = [:]
        values[Self.handCountKey] = Double(handCount)
        if let handSeparation { values["handSeparation"] = handSeparation }
        add(left, prefix: "left", into: &values)
        add(right, prefix: "right", into: &values)
        if let envelope {
            values.merge(envelope.flattened(prefix: Self.envelopeKeyPrefix)) { _, new in new }
        }
        return values
    }

    private func add(_ features: HandFeatures?, prefix: String, into values: inout [String: Double]) {
        guard let features else { return }
        for finger in Finger.allCases {
            if let value = features.straightness[finger] {
                values["\(prefix)\(Self.straightnessKeyInfix)\(finger)"] = value
            }
        }
        // 組の番号をそのまま名前にする。隠れた組を飛ばしても名前がずれない。
        for (pair, spread) in features.adjacentSpread {
            values["\(prefix).spread.\(pair)"] = spread
        }
        // 先端が隠れて測れなかった場合は、テンプレート照合から外す。
        if let pinch = features.thumbIndexPinch {
            values["\(prefix).pinch"] = pinch
        }
        // 角度そのものではなく単位ベクトルの成分として渡す。
        // atan2 の値は ±π をまたぐ瞬間に符号が反転するので、生の角度を照合に使うと
        // ほぼ同じ向きの手が「約 2π 離れている」と判定され、横向きでちらつく。
        values["\(prefix).palmDirection.x"] = cos(features.palmAngle)
        values["\(prefix).palmDirection.y"] = sin(features.palmAngle)
    }
}

nonisolated extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
