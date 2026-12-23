import Foundation

/// 手の関節名。Vision の `HumanHandPoseObservation.JointName` と 1 対 1 で対応する。
///
/// Vision の型をそのまま下流に流さず、ここで自前の型に移し替えているのは、
/// 特徴量計算・分類・テストを Vision から切り離すため。おかげで記録した JSON を
/// 再生するだけでカメラ無しに分類器をテストできる。
nonisolated enum HandJointName: String, CaseIterable, Codable, Sendable {
    case wrist
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

/// 辞書のキーとして JSON のオブジェクトに落とすため。
/// 付けないと `[HandJointName: JointPoint]` がキーと値の交互配列になり、記録が読めなくなる。
extension HandJointName: CodingKeyRepresentable {}

/// 指 1 本分の関節の並び（付け根から先端へ）。特徴量はこの順序に依存する。
nonisolated enum Finger: Int, CaseIterable, Codable, Sendable {
    case thumb, index, middle, ring, little

    /// 付け根から先端までの関節。隣り合う関節の距離を足すと指の実長になる。
    var chain: [HandJointName] {
        switch self {
        case .thumb: [.thumbCMC, .thumbMP, .thumbIP, .thumbTip]
        case .index: [.indexMCP, .indexPIP, .indexDIP, .indexTip]
        case .middle: [.middleMCP, .middlePIP, .middleDIP, .middleTip]
        case .ring: [.ringMCP, .ringPIP, .ringDIP, .ringTip]
        case .little: [.littleMCP, .littlePIP, .littleDIP, .littleTip]
        }
    }

    var tip: HandJointName { chain[chain.count - 1] }
    var base: HandJointName { chain[0] }
}

/// `[Finger: Double]` を JSON のオブジェクトに落とすため。
extension Finger: CodingKeyRepresentable {}

/// 正規化座標上の関節 1 点。
///
/// 座標系は Vision のまま（左下原点の 0...1）。表示に使うときだけ y を反転する。
nonisolated struct JointPoint: Codable, Sendable, Equatable {
    var x: Double
    var y: Double
    var confidence: Double

    static func distance(_ a: JointPoint, _ b: JointPoint) -> Double {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// 片手 1 フレーム分の観測。記録・再生・テストの単位になる。
nonisolated struct HandSample: Codable, Sendable, Equatable {
    enum Chirality: String, Codable, Sendable {
        case left, right
        /// Vision が左右を判定できなかった場合。印の判定では「不明」も捨てずに使う。
        case unknown
    }

    var chirality: Chirality
    var confidence: Double
    var joints: [HandJointName: JointPoint]

    /// 関節 1 つ。`minimumConfidence` 未満の関節は無かったことにする。
    ///
    /// 床を既定値 0 の引数にしてあるのは、**定義を 1 本に保つ**ため。
    /// 記録した JSON を床を変えて測り直す経路（`HandRecording.features`）と、
    /// 本編の経路（`SealRecognizer`）が同じ入口を通る。
    func joint(_ name: HandJointName, minimumConfidence: Double = 0) -> JointPoint? {
        guard let joint = joints[name], joint.confidence >= minimumConfidence else { return nil }
        return joint
    }

    /// 手の大きさの基準。手首から中指の付け根までを 1 とみなし、
    /// 他の距離をこれで割ることで手の大小と前後位置の差を吸収する。
    ///
    /// 信頼できない手首で正規化すると、すべての距離が巻き添えで狂う。床を通す。
    func scale(minimumConfidence: Double = 0) -> Double {
        guard let wrist = joint(.wrist, minimumConfidence: minimumConfidence),
              let middleMCP = joint(.middleMCP, minimumConfidence: minimumConfidence) else { return 0 }
        return JointPoint.distance(wrist, middleMCP)
    }
}
