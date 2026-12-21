import Foundation
@testable import NinjutsuMotion

/// テスト用に手を組み立てる。
///
/// 実機の記録が揃うまで分類器と特徴量を検証できるようにするための足場。
/// 実測の記録が入ったら、こちらは「計算そのものが正しいか」の確認に残す。
enum SyntheticHand {

    /// 指の曲がり具合。0 がまっすぐ、1 が完全に握った状態。
    ///
    /// `hiding` に入れた指は関節を 1 つも置かない。手が重なって指が隠れた
    /// フレームを再現するために使う。
    static func make(
        chirality: HandSample.Chirality = .right,
        curl: [Finger: Double] = [:],
        hiding: Set<Finger> = [],
        origin: CGPoint = CGPoint(x: 0.5, y: 0.2),
        scale: Double = 0.2,
        rotation: Double = 0
    ) -> HandSample {
        var joints: [HandJointName: JointPoint] = [:]

        func place(_ name: HandJointName, _ x: Double, _ y: Double) {
            // 手の形をローカル座標で作ってから、回転と拡大と平行移動をかける。
            // こうすることで「回しても拡大しても特徴量が変わらない」ことを確かめられる。
            let rx = x * cos(rotation) - y * sin(rotation)
            let ry = x * sin(rotation) + y * cos(rotation)
            joints[name] = JointPoint(
                x: origin.x + rx * scale,
                y: origin.y + ry * scale,
                confidence: 1
            )
        }

        place(.wrist, 0, 0)
        place(.middleMCP, 0, 1)

        // 指ごとに、付け根を横に並べて先端へ伸ばす。
        let layout: [(Finger, Double)] = [
            (.thumb, -0.9), (.index, -0.4), (.middle, 0), (.ring, 0.4), (.little, 0.8)
        ]
        for (finger, offsetX) in layout where !hiding.contains(finger) {
            let amount = (curl[finger] ?? 0).clamped(to: 0...1)
            let chain = finger.chain
            var x = offsetX
            var y = finger == .thumb ? 0.2 : 1.0
            var direction = Double.pi / 2  // 上向き

            place(chain[0], x, y)
            // 関節ごとに少しずつ向きを曲げる。amount が 1 なら強く巻き込む。
            let segment = 0.35
            let bendPerJoint = amount * (Double.pi * 0.75)
            for index in 1..<chain.count {
                direction -= bendPerJoint
                x += cos(direction) * segment
                y += sin(direction) * segment
                place(chain[index], x, y)
            }
        }

        return HandSample(chirality: chirality, confidence: 1, joints: joints)
    }
}
