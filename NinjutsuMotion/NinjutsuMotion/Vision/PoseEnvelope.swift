import CoreGraphics
import Foundation

/// 構えを「指の同定に頼らず」形だけで見るための特徴量。
///
/// 両手を密着させる印では、どの関節がどの指のものかを Vision が取り違える／読めない。
/// それでも **関節の点群がどんな形に広がっているか** は読める。組んで握った手から
/// 人差し指が 2 本だけ突き出た形と、手のひらを合わせた細長い形と、拳を横に
/// 突き合わせた形は、包絡の時点で大きく違う。
///
/// 画像のマスクから輪郭を取る手もあるが、人物セグメンテーションは手の後ろの胴体と
/// 一体化してしまい、正面に構えた手だけを切り出せない。深度で切る手は TrueDepth の
/// ある端末に限られる。どちらも体験の本筋には置けないので、ここでは
/// **検出できた関節の点群**だけを材料にする。
///
/// 見るのは外周だけで、**立てた指のあいだのくぼみは測れない**（凸包は内側のへこみを
/// 埋めてしまう）。それでも 3 つの構えは外周の時点で、縦長・横長・上に伸びた楔と
/// 分かれる。指の本数を数えたいわけではないので、これで足りる。
nonisolated struct PoseEnvelope: Codable, Sendable, Equatable {
    /// どれだけ細長いか。0 で丸い、1 に近いほど一直線。
    var elongation: Double
    /// 主軸の向きを 2θ の余弦で。向きを見るための値なので回転不変ではない。
    ///
    /// θ ではなく **2θ** で持つ。主軸の固有ベクトルは ±v の符号が定まらないので、
    /// θ のまま持つとフレームごとに 180° 跳ねる（`palmAngle` を単位ベクトルの
    /// 成分で渡しているのと同じ事情で、こちらは周期が π なぶん 2 倍して畳む）。
    /// 点群の偏りが弱くて向きが決まらないフレームでは nil。
    var axisX: Double?
    /// 主軸の向きを 2θ の正弦で。
    var axisY: Double?
    /// 丸さ。4π × 面積 ÷ 周囲長²。円で 1、角張ったり細長かったりするほど小さい。
    var compactness: Double
    /// 凸包の面積 ÷ 手の大きさ²。どれだけ場所を取っているか。
    var fill: Double
    /// 凸包の最長の差し渡し ÷ 手の大きさ。
    var span: Double
    /// 重心からの平均距離 ÷ 手の大きさ。
    var spread: Double
}

nonisolated extension PoseEnvelope {
    /// 形を論じるのに要る点の数。2 点以下では必ず一直線になり、何も言えない。
    static let minimumPointCount = 3

    /// 向きを名乗るのに要る、点群の偏りの強さ。
    ///
    /// ほぼ等方に広がった点群では、主軸の向きが数値の綾で決まってフレームごとに跳ねる。
    /// 2θ で持っても跳ねは消えない（跳ねの原因が符号ではなく偏りの弱さなので）。
    /// 偏りが弱いフレームではそもそも向きを出さず、丸いか細長いかは
    /// `elongation` に任せる。
    static let minimumAxisAnisotropy = 0.05

    /// 点群から形を測る。
    ///
    /// - Parameters:
    ///   - points: 信頼度の床を通した関節。**両手ぶんをまとめて**渡す。
    ///   - scale: 正規化に使う手の大きさ（手首→中指の付け根）。
    init?(points: [JointPoint], scale: Double) {
        guard points.count >= Self.minimumPointCount, scale > 0 else { return nil }

        let hull = Self.convexHull(of: points.map { CGPoint(x: $0.x, y: $0.y) })
        let perimeter = Self.perimeter(of: hull)
        guard perimeter > 0 else { return nil }
        let area = Self.area(of: hull)

        var centroid = CGPoint.zero
        for point in points {
            centroid.x += point.x
            centroid.y += point.y
        }
        centroid.x /= Double(points.count)
        centroid.y /= Double(points.count)

        // 2 次モーメント。主軸と細長さはここから出る。
        var xx = 0.0, yy = 0.0, xy = 0.0
        var distanceSum = 0.0
        for point in points {
            let dx = point.x - centroid.x
            let dy = point.y - centroid.y
            xx += dx * dx
            yy += dy * dy
            xy += dx * dy
            distanceSum += (dx * dx + dy * dy).squareRoot()
        }
        let count = Double(points.count)
        xx /= count
        yy /= count
        xy /= count

        // 固有値。大きいほうが主軸、小さいほうが幅。
        let mean = (xx + yy) / 2
        let half = (((xx - yy) / 2) * ((xx - yy) / 2) + xy * xy).squareRoot()
        let major = mean + half
        let minor = mean - half
        let elongation: Double = major > 0
            ? 1 - (max(0, minor) / major).squareRoot()
            : 0

        // 2θ の成分。固有ベクトルを取り出さずに済むので、符号の不定が入らない。
        let direction = ((xx - yy) * (xx - yy) + 4 * xy * xy).squareRoot()
        let momentSum = xx + yy
        let anisotropic = momentSum > 0
            && direction / momentSum >= Self.minimumAxisAnisotropy
        let axisX: Double? = anisotropic ? (xx - yy) / direction : nil
        let axisY: Double? = anisotropic ? 2 * xy / direction : nil

        self.init(
            elongation: elongation.clamped(to: 0...1),
            axisX: axisX,
            axisY: axisY,
            compactness: (4 * .pi * area / (perimeter * perimeter)).clamped(to: 0...1),
            fill: area / (scale * scale),
            span: Self.longestChord(of: hull) / scale,
            spread: (distanceSum / count) / scale
        )
    }

    /// 凸包。Andrew の単調鎖で、下側と上側をつないで反時計回りに返す。
    ///
    /// 自前で書いているのは、純粋な関数として単体テストできるようにするため。
    /// 同じ点が重なっていても落ちないよう、並べ替えてから詰める。
    static func convexHull(of points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 3 else { return points }
        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }

        /// 3 点が左に曲がるか。0 以下なら右回りか一直線なので、真ん中を捨てる。
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }

        func chain(_ input: [CGPoint]) -> [CGPoint] {
            var result: [CGPoint] = []
            for point in input {
                while result.count >= 2,
                      cross(result[result.count - 2], result[result.count - 1], point) <= 0 {
                    result.removeLast()
                }
                result.append(point)
            }
            return result
        }

        let lower = chain(sorted)
        let upper = chain(sorted.reversed())
        // 両端はどちらの鎖にも入っているので、片方ぶんずつ落とす。
        guard lower.count > 1, upper.count > 1 else { return lower }
        return lower.dropLast() + upper.dropLast()
    }

    /// 多角形の面積（符号なし）。靴紐の公式。
    static func area(of polygon: [CGPoint]) -> Double {
        guard polygon.count >= 3 else { return 0 }
        var total = 0.0
        for index in 0..<polygon.count {
            let a = polygon[index]
            let b = polygon[(index + 1) % polygon.count]
            total += a.x * b.y - b.x * a.y
        }
        return abs(total) / 2
    }

    /// 多角形の周囲長。2 点なら往復ぶんになるが、面積 0 の退化した形なので害はない。
    static func perimeter(of polygon: [CGPoint]) -> Double {
        guard polygon.count >= 2 else { return 0 }
        var total = 0.0
        for index in 0..<polygon.count {
            let a = polygon[index]
            let b = polygon[(index + 1) % polygon.count]
            total += (((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y))).squareRoot()
        }
        return total
    }

    /// いちばん離れた 2 点の距離。凸包の頂点はたかだか 42 個なので総当たりで足りる。
    static func longestChord(of polygon: [CGPoint]) -> Double {
        var longest = 0.0
        guard polygon.count >= 2 else { return 0 }
        for i in 0..<(polygon.count - 1) {
            for j in (i + 1)..<polygon.count {
                let dx = polygon[j].x - polygon[i].x
                let dy = polygon[j].y - polygon[i].y
                longest = max(longest, (dx * dx + dy * dy).squareRoot())
            }
        }
        return longest
    }

    /// テンプレート照合のための名前付きの値。
    func flattened(prefix: String) -> [String: Double] {
        var values: [String: Double] = [
            "\(prefix)elongation": elongation,
            "\(prefix)compactness": compactness,
            "\(prefix)fill": fill,
            "\(prefix)span": span,
            "\(prefix)spread": spread
        ]
        // 向きが決まらないフレームでは入れない。0 を入れると「そういう向き」として
        // 照合され、等方な点群が特定の向きの印に当たってしまう。
        if let axisX, let axisY {
            values["\(prefix)axis.x"] = axisX
            values["\(prefix)axis.y"] = axisY
        }
        return values
    }
}
