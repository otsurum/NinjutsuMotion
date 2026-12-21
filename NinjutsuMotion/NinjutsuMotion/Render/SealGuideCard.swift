import SwiftUI

/// いま結ぶ印の案内。
///
/// 名前・読み・手の形・進み具合をひとまとめにして、画面の中央に出す。
/// リングは色の変化だけでなく数字でも進み具合を示す。
struct SealGuideCard: View {
    let step: Jutsu.Step
    /// リングの進み具合 0...1。
    let progress: Double
    /// リングが何の進み具合なのかを示す語。
    let progressCaption: String
    /// この印をどうしてほしいかの一文。
    let headline: String
    /// 期待と違う印が確定したときの、その印。
    var mismatch: Seal?
    /// 画面の操作で結ぶときの動作。nil ならボタンを出さない。
    var onWeaveByHand: (() -> Void)?

    var body: some View {
        VStack(spacing: 18) {
            Text(headline)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)

            ring

            // 印の名前と進み具合はリングの下に置く。リングの中は図だけにして、
            // 「どの形をつくるか」に目が行くようにする。
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    Text(step.seal.displayName)
                        .font(.title.weight(.semibold))
                    Text(step.seal.reading)
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.65))
                }
                HStack(spacing: 8) {
                    // 進み具合は色の変化だけでなく、語と数字でも示す。
                    Text(progressCaption)
                        .font(.caption2)
                        .textCase(.uppercase)
                        .foregroundStyle(.white.opacity(0.6))
                    Text(progress.clamped(to: 0...1), format: .percent.precision(.fractionLength(0)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .foregroundStyle(.white)
            .accessibilityElement(children: .combine)

            VStack(spacing: 6) {
                Text(step.phase)
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.cyan)
                Text(step.instruction)
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: 360)

            if let mismatch {
                // 違う印が取れたことを黙って捨てない。何が取れたのかを見せる。
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(String(localized: "Not this seal"))
                    Text(mismatch.displayName)
                        .fontWeight(.semibold)
                }
                .font(.footnote)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.white.opacity(0.18), in: .capsule)
                .accessibilityElement(children: .combine)
            }

            if let onWeaveByHand {
                Button(String(localized: "Weave this seal by hand"), action: onWeaveByHand)
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .font(.footnote)
            }
        }
        .padding(24)
        .background(.black.opacity(0.55), in: .rect(cornerRadius: 24))
    }

    private var ring: some View {
        ZStack {
            // 手を構えるまでは結び方を動く絵で見せ、キャプチャが始まったら静止画に
            // 切り替えて「この形で止める」を示す。進み具合が 0 に戻れば（手を解いたり
            // 保持が切れたりすれば）また動き出す。
            // 絵はリングの内側に収める。白い皿にリングの溝が重なると、溝が白に
            // 溶けて「どこまで進んだか」の下地が見えなくなる。
            SealMotion(seal: step.seal, isAnimating: !isCapturing, size: Self.ringSize - 14)

            Circle()
                .stroke(.white.opacity(0.18), lineWidth: 10)
            Circle()
                .trim(from: 0, to: progress.clamped(to: 0...1))
                .stroke(.cyan, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: Self.ringSize, height: Self.ringSize)
        // 中身は絵とリングだけ。読み上げは下の名前と進み具合が担う。
        .accessibilityHidden(true)
    }

    /// キャプチャが始まっているか。
    ///
    /// `progress` はお手本登録なら貯めたコマ数、本編なら保持の長さで、どちらも
    /// 「求める形が取れている」あいだだけ 0 より大きい。別に状態を持たなくても、
    /// これがそのまま「いま撮っているか」になる。
    private var isCapturing: Bool { progress > 0 }

    /// リングと絵の直径。これより小さいと絵の中で指の重なりが読めない。
    private static let ringSize: Double = 240
}
