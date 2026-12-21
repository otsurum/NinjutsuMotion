import SwiftUI

/// 術が成立したときの演出。水がせり上がる帯と、広がる波紋。
///
/// `Canvas` で描くのは、依存を足さずにシミュレータでも同じ絵が出るため。
/// **`Reduce Motion` では動かさず、静止した絵に落とす。**
/// 演出は色だけで何かを伝えないこと（完了したことは文字と記号で示す）。
struct JutsuEffectView: View {
    /// 演出の長さ（秒）。これを過ぎたら最後の絵で落ち着く。
    static let duration: TimeInterval = 2.6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date()
    /// 演出が続いているあいだだけ true。終わったら描き直しを止める。
    @State private var isRunning = true

    var body: some View {
        Group {
            if reduceMotion {
                Canvas { context, size in
                    // 動きの代わりに、落ち着いた最後の絵だけを描く。
                    draw(elapsed: Self.duration, context: &context, size: size)
                }
            } else {
                // 終わったら `paused` にする。放っておくと完了カードを出したまま
                // 60fps で描き続けて、発熱と電池だけを使う。
                TimelineView(.animation(paused: !isRunning)) { timeline in
                    Canvas { context, size in
                        let elapsed = timeline.date.timeIntervalSince(startedAt)
                        draw(elapsed: min(elapsed, Self.duration), context: &context, size: size)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            startedAt = Date()
            isRunning = true
            try? await Task.sleep(for: .seconds(Self.duration))
            guard !Task.isCancelled else { return }
            isRunning = false
        }
    }

    /// 経過秒から 1 枚分を描く。
    private func draw(elapsed: TimeInterval, context: inout GraphicsContext, size: CGSize) {
        let phase = (elapsed / Self.duration).clamped(to: 0...1)

        wash(phase: phase, context: &context, size: size)
        veils(elapsed: elapsed, phase: phase, context: &context, size: size)
        ripples(elapsed: elapsed, phase: phase, context: &context, size: size)
        droplets(elapsed: elapsed, phase: phase, context: &context, size: size)
    }

    /// 画面全体にかかる水の色。下ほど濃い。
    private func wash(phase: Double, context: inout GraphicsContext, size: CGSize) {
        // 立ち上がりは速く、終わりは残す。
        let strength = min(1, phase * 4) * (1 - phase * 0.35)
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(colors: [
                    .cyan.opacity(0.05 * strength),
                    .teal.opacity(0.28 * strength),
                ]),
                startPoint: CGPoint(x: size.width / 2, y: 0),
                endPoint: CGPoint(x: size.width / 2, y: size.height)
            )
        )
    }

    /// せり上がる帯。
    private func veils(elapsed: TimeInterval, phase: Double, context: inout GraphicsContext, size: CGSize) {
        let count = 5
        for index in 0..<count {
            let offset = Double(index) / Double(count)
            let rise = ((elapsed * 0.45 + offset).truncatingRemainder(dividingBy: 1))
            let height = size.height * 0.28
            let y = size.height * (1 - rise) - height / 2
            // 画面の上に抜けるほど薄くする。
            let fade = (1 - rise) * (1 - phase * 0.5)
            let band = Path(
                roundedRect: CGRect(x: -size.width * 0.1, y: y, width: size.width * 1.2, height: height),
                cornerRadius: height / 2
            )
            context.fill(band, with: .color(.cyan.opacity(0.07 * fade)))
        }
    }

    /// 中央から広がる波紋。
    private func ripples(elapsed: TimeInterval, phase: Double, context: inout GraphicsContext, size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height * 0.52)
        let maximum = max(size.width, size.height) * 0.75
        let count = 3
        for index in 0..<count {
            let offset = Double(index) / Double(count)
            let spread = ((elapsed * 0.6 + offset).truncatingRemainder(dividingBy: 1))
            let radius = maximum * spread
            guard radius > 1 else { continue }
            let fade = (1 - spread) * (1 - phase * 0.4)
            let circle = Path(
                ellipseIn: CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
            )
            context.stroke(
                circle,
                with: .color(.white.opacity(0.22 * fade)),
                lineWidth: 2 + 3 * (1 - spread)
            )
        }
    }

    /// 立ちのぼる水の粒。
    private func droplets(elapsed: TimeInterval, phase: Double, context: inout GraphicsContext, size: CGSize) {
        let count = 26
        for index in 0..<count {
            let seed = Double(index)
            let column = Self.scatter(seed * 1.7)
            let speed = 0.35 + Self.scatter(seed * 3.1) * 0.5
            let rise = ((elapsed * speed + Self.scatter(seed * 5.3)).truncatingRemainder(dividingBy: 1))
            let radius = 1.5 + Self.scatter(seed * 7.9) * 3
            // 横にわずかに揺らす。まっすぐ上がると粒に見えない。
            let sway = sin((elapsed + seed) * 1.6) * size.width * 0.012
            let point = CGPoint(
                x: column * size.width + sway,
                y: size.height * (1 - rise)
            )
            let fade = sin(rise * .pi) * (1 - phase * 0.3)
            let dot = Path(
                ellipseIn: CGRect(
                    x: point.x - radius,
                    y: point.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
            )
            context.fill(dot, with: .color(.white.opacity(0.5 * fade)))
        }
    }

    /// 0...1 に散らした決まった値。
    ///
    /// 乱数を使わないのは、同じ時刻なら必ず同じ絵になるようにするため
    /// （再描画のたびに粒が飛ばない。`Reduce Motion` の静止画も毎回同じになる）。
    private static func scatter(_ seed: Double) -> Double {
        let value = sin(seed * 127.1 + 311.7) * 43758.5453
        return value - value.rounded(.down)
    }
}
