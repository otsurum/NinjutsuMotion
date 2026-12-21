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
    var thumbIndexPinch: Double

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
    init?(_ sample: HandSample) {
        guard let wrist = sample.joint(.wrist),
              let middleMCP = sample.joint(.middleMCP) else { return nil }

        let scale = JointPoint.distance(wrist, middleMCP)
        guard scale > 0 else { return nil }

        var straightness: [Finger: Double] = [:]
        for finger in Finger.allCases {
            if let value = Self.straightness(of: finger, in: sample) {
                straightness[finger] = value
            }
        }
        // 1 本も測れない観測は、手というより検出の取り違えとみなす。
        guard straightness.count >= Self.minimumMeasurableFingers else { return nil }

        var spreads: [Int: Double] = [:]
        let fingers = Finger.allCases
        for index in 0..<(fingers.count - 1) {
            if let angle = Self.angleBetween(fingers[index], fingers[index + 1], in: sample) {
                spreads[index] = angle
            }
        }

        let pinch: Double = {
            guard let thumb = sample.joint(.thumbTip), let index = sample.joint(.indexTip) else {
                // 先端が隠れている印もある。欠けたら「離れている」側に倒す。
                return .greatestFiniteMagnitude
            }
            return JointPoint.distance(thumb, index) / scale
        }()

        self.init(
            straightness: straightness,
            adjacentSpread: spreads,
            thumbIndexPinch: pinch,
            palmAngle: atan2(middleMCP.y - wrist.y, middleMCP.x - wrist.x),
            scale: scale,
            jointCoverage: Double(sample.joints.count) / Double(HandJointName.allCases.count)
        )
    }

    /// 特徴量として認めるのに要る、長さを測れた指の本数。
    ///
    /// 1 本では形について何も言えず、Vision が手でないものを手と取り違えたときにも
    /// 通ってしまう。2 本あれば、少なくとも「伸びているか／曲がっているか」が言える。
    static let minimumMeasurableFingers = 2

    /// 指がどれだけまっすぐか。直線距離 ÷ 関節をたどった距離。
    private static func straightness(of finger: Finger, in sample: HandSample) -> Double? {
        let chain = finger.chain
        var points: [JointPoint] = []
        for name in chain {
            guard let point = sample.joint(name) else { return nil }
            points.append(point)
        }

        var pathLength = 0.0
        for index in 0..<(points.count - 1) {
            pathLength += JointPoint.distance(points[index], points[index + 1])
        }
        guard pathLength > 0 else { return nil }

        let direct = JointPoint.distance(points[0], points[points.count - 1])
        return direct / pathLength
    }

    /// 2 本の指の向きがなす角。各指は付け根→先端のベクトルで表す。
    private static func angleBetween(_ a: Finger, _ b: Finger, in sample: HandSample) -> Double? {
        guard let aBase = sample.joint(a.base), let aTip = sample.joint(a.tip),
              let bBase = sample.joint(b.base), let bTip = sample.joint(b.tip) else { return nil }

        let ax = aTip.x - aBase.x, ay = aTip.y - aBase.y
        let bx = bTip.x - bBase.x, by = bTip.y - bBase.y

        let aLength = (ax * ax + ay * ay).squareRoot()
        let bLength = (bx * bx + by * by).squareRoot()
        guard aLength > 0, bLength > 0 else { return nil }

        let cosine = ((ax * bx + ay * by) / (aLength * bLength)).clamped(to: -1...1)
        return acos(cosine)
    }
}

/// 両手まとめた 1 フレーム分の特徴量。印の判定はこの単位で行う。
nonisolated struct SealFeatures: Sendable, Equatable, Codable {
    var left: HandFeatures?
    var right: HandFeatures?

    /// 両手の手首の距離（両手の大きさの平均で正規化）。
    /// 「合わせる／離す」を分ける主要な手がかりなので、片手しか写っていなければ nil。
    var handSeparation: Double?

    var handCount: Int { (left == nil ? 0 : 1) + (right == nil ? 0 : 1) }
}

nonisolated extension SealFeatures {
    init(samples: [HandSample]) {
        // 左右不明の手は、もう片方が埋まっていない側へ入れる。片手だけの印でも捨てない。
        var left: HandSample?
        var right: HandSample?
        for sample in samples {
            switch sample.chirality {
            case .left where left == nil: left = sample
            case .right where right == nil: right = sample
            default:
                if left == nil { left = sample } else if right == nil { right = sample }
            }
        }

        let separation: Double? = {
            guard let leftSample = left, let rightSample = right,
                  let leftWrist = leftSample.joint(.wrist),
                  let rightWrist = rightSample.joint(.wrist) else { return nil }
            let meanScale = (leftSample.scale + rightSample.scale) / 2
            guard meanScale > 0 else { return nil }
            return JointPoint.distance(leftWrist, rightWrist) / meanScale
        }()

        self.init(
            left: left.flatMap(HandFeatures.init),
            right: right.flatMap(HandFeatures.init),
            handSeparation: separation
        )
    }

    /// テンプレート照合のために、特徴量を名前付きの数値へ平らにする。
    ///
    /// 名前でやり取りすることで、計測から作るテンプレート JSON がコード変更なしに
    /// 特徴を足し引きできる。
    /// `flattened()` が手の数を入れる名前。分類器が明示のゲートに使う。
    static let handCountKey = "handCount"

    func flattened() -> [String: Double] {
        var values: [String: Double] = [:]
        values[Self.handCountKey] = Double(handCount)
        if let handSeparation { values["handSeparation"] = handSeparation }
        add(left, prefix: "left", into: &values)
        add(right, prefix: "right", into: &values)
        return values
    }

    private func add(_ features: HandFeatures?, prefix: String, into values: inout [String: Double]) {
        guard let features else { return }
        for finger in Finger.allCases {
            if let value = features.straightness[finger] {
                values["\(prefix).straightness.\(finger)"] = value
            }
        }
        // 組の番号をそのまま名前にする。隠れた組を飛ばしても名前がずれない。
        for (pair, spread) in features.adjacentSpread {
            values["\(prefix).spread.\(pair)"] = spread
        }
        // 先端が隠れて pinch が無限大になった場合は、テンプレート照合から外す。
        if features.thumbIndexPinch.isFinite {
            values["\(prefix).pinch"] = features.thumbIndexPinch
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
