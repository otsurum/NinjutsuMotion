import SwiftUI

/// 検出した手を線と光で重ねる。
///
/// Phase 2 では「Vision が自分の手をどう見ているか」を確かめるための表示。
/// 演出として仕上げるのは Phase 6。ここでは位置が合っているかが分かれば足りる。
struct HandAuraOverlay: View {
    let hands: [HandSample]
    /// 映像の横÷縦。プレビューの切り落としを再現するために要る。
    var sourceAspect: Double
    /// 関節をこの信頼度未満なら描かない。ちらつく点を出さないため。
    ///
    /// **判定に使う床と同じ値を渡す**（`TuningSettings.minimumJointConfidence`）。
    /// 食い違っていると、画面には見えている骨が判定では無いことになり、
    /// 「映っているのに進まない」が説明できなくなる。
    var minimumConfidence: Double

    var body: some View {
        Canvas { context, size in
            for hand in hands {
                draw(hand, in: &context, size: size)
            }
        }
        .allowsHitTesting(false)
    }

    private func draw(_ hand: HandSample, in context: inout GraphicsContext, size: CGSize) {
        // 手のひら（手首と各指の付け根を結ぶ）。
        var palm = Path()
        var palmStarted = false
        for name in [HandJointName.wrist, .thumbCMC, .indexMCP, .middleMCP, .ringMCP, .littleMCP] {
            guard let point = position(of: name, in: hand, size: size) else { continue }
            if palmStarted {
                palm.addLine(to: point)
            } else {
                palm.move(to: point)
                palmStarted = true
            }
        }
        context.stroke(palm, with: .color(.white.opacity(0.35)), lineWidth: 2)

        // 指ごとの骨。
        for finger in Finger.allCases {
            var path = Path()
            var started = false
            for name in finger.chain {
                guard let point = position(of: name, in: hand, size: size) else { continue }
                if started {
                    path.addLine(to: point)
                } else {
                    path.move(to: point)
                    started = true
                }
            }
            context.stroke(path, with: .color(.white.opacity(0.7)), lineWidth: 3)
        }

        // 関節の点。
        for name in HandJointName.allCases {
            guard let point = position(of: name, in: hand, size: size) else { continue }
            let dot = Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6))
            context.fill(dot, with: .color(.white))
        }
    }

    /// Vision の正規化座標を、プレビューと同じ切り落としをかけて画面座標へ。
    private func position(of name: HandJointName, in hand: HandSample, size: CGSize) -> CGPoint? {
        guard let joint = hand.joint(name, minimumConfidence: minimumConfidence) else { return nil }
        return AspectFill.point(
            normalized: CGPoint(x: joint.x, y: joint.y),
            sourceAspect: sourceAspect,
            in: size
        )
    }
}
