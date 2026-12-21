import CoreVideo
import Vision

/// Vision のハンドポーズ検出を、このアプリの型に橋渡しする。
///
/// `actor` にしているのは推論を直列化するため。前のフレームの推論が終わる前に
/// 次を投げると、順番が入れ替わったり端末が熱を持ったりする。
/// 待っているあいだに届いたフレームは呼び出し側（`AsyncStream`）が捨てる。
actor HandPoseDetector {
    private let request: DetectHumanHandPoseRequest

    init(maximumHandCount: Int = 2) {
        var request = DetectHumanHandPoseRequest()
        request.maximumHandCount = maximumHandCount
        self.request = request
    }

    /// 1 フレーム分の検出結果。
    nonisolated struct Detection: Sendable, Equatable {
        var samples: [HandSample]
        /// Vision 自体が失敗したフレームかどうか。
        ///
        /// 「手が写っていない」（`samples` が空）と「Vision が失敗した」を
        /// 区別するために持つ。後者が続くなら設定か向きが疑わしい、と切り分けられる。
        var failed: Bool
    }

    /// 1 フレームから手を取り出す。失敗しても投げずに結果へ畳む。
    ///
    /// throw しないのは、検出の失敗が毎フレーム起こりうる日常の事象で、
    /// 呼び出し側が握り潰すしかなくなるため。代わりに `failed` で数えられるようにし、
    /// 開発ビルドでは失敗率を画面に出す。
    func detect(in frame: CameraFrame) async -> Detection {
        guard let observations = try? await request.perform(
            on: frame.pixelBuffer,
            orientation: nil
        ) else {
            return Detection(samples: [], failed: true)
        }
        return Detection(samples: observations.map(Self.sample(from:)), failed: false)
    }

    static func sample(from observation: HumanHandPoseObservation) -> HandSample {
        var joints: [HandJointName: JointPoint] = [:]
        for (visionName, joint) in observation.allJoints() {
            guard let name = HandJointName(visionName) else { continue }
            joints[name] = JointPoint(
                x: joint.location.x,
                y: joint.location.y,
                confidence: Double(joint.confidence)
            )
        }

        let chirality: HandSample.Chirality = switch observation.chirality {
        case .left: .left
        case .right: .right
        case nil: .unknown
        @unknown default: .unknown
        }

        return HandSample(
            chirality: chirality,
            confidence: Double(observation.confidence),
            joints: joints
        )
    }
}

nonisolated extension HandJointName {
    /// Vision の関節名から自前の名前へ。
    ///
    /// rawValue 一致に頼らず明示的に書いているのは、Vision 側の文字列が
    /// 将来変わってもここが壊れたことにすぐ気づけるようにするため。
    init?(_ visionName: HumanHandPoseObservation.JointName) {
        switch visionName {
        case .wrist: self = .wrist
        case .thumbCMC: self = .thumbCMC
        case .thumbMP: self = .thumbMP
        case .thumbIP: self = .thumbIP
        case .thumbTip: self = .thumbTip
        case .indexMCP: self = .indexMCP
        case .indexPIP: self = .indexPIP
        case .indexDIP: self = .indexDIP
        case .indexTip: self = .indexTip
        case .middleMCP: self = .middleMCP
        case .middlePIP: self = .middlePIP
        case .middleDIP: self = .middleDIP
        case .middleTip: self = .middleTip
        case .ringMCP: self = .ringMCP
        case .ringPIP: self = .ringPIP
        case .ringDIP: self = .ringDIP
        case .ringTip: self = .ringTip
        case .littleMCP: self = .littleMCP
        case .littlePIP: self = .littlePIP
        case .littleDIP: self = .littleDIP
        case .littleTip: self = .littleTip
        @unknown default: return nil
        }
    }
}
