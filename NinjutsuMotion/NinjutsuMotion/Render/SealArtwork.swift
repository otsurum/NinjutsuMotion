import ImageIO
import SwiftUI
import UIKit
import os

/// 印の絵のしまい場所。
///
/// 1 つの印につき 2 枚を 1 組で持つ。結び方を見せる動く絵（`seal-<印>.gif`）と、
/// 結び終えた形の静止画（`seal-<印>.png`）。
///
/// 絵の背景は白で塗りつぶしてある（透過ではない）。載せる側も白い円にして境目を消す。
///
/// いま術で使う 3 種だけをアプリに入れてある。残る 9 種は `NOTES/seal-art/` にあり、
/// 術を足すときに一緒に移す。絵の無い印では何も描かない。
nonisolated enum SealArt {
    private static let logger = Logger(subsystem: "com.sealweaver.NinjutsuMotion", category: "SealArt")

    /// 結び終えた形の静止画。
    ///
    /// `UIImage(named:)` は使わない。このプロジェクトに資産カタログが無いため、
    /// 名前引きのたびに CoreUI が「カタログが見つからない」と吐く。GIF 側と同じく
    /// バンドルの資源を直に引く。
    static func still(for seal: Seal) -> Image? {
        guard let url = Bundle.main.url(forResource: name(for: seal), withExtension: "png"),
              let image = UIImage(contentsOfFile: url.path(percentEncoded: false)) else {
            logger.error("no still artwork for \(seal.rawValue, privacy: .public)")
            return nil
        }
        return Image(uiImage: image)
    }

    /// 結び方を見せる動く絵を、出す大きさまで縮めて読む。
    ///
    /// コマを原寸（720x480）のまま持つと 1 本で 33MB ほどになる。出す大きさに縮めることで、
    /// 2 倍の画面なら 1 本 13MB ほどに収まる（3 倍の画面では縮めてもあまり減らない）。
    /// 抱えるのは画面に出ている 1 本だけ。重いのでメインアクターの外から呼ぶ。
    static func film(for seal: Seal, fittingInto pixels: Int) -> SealFilm? {
        guard pixels > 0 else { return nil }
        guard let url = Bundle.main.url(forResource: name(for: seal), withExtension: "gif") else {
            logger.error("no animated artwork for \(seal.rawValue, privacy: .public)")
            return nil
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            logger.error("could not read \(url.lastPathComponent, privacy: .public)")
            return nil
        }

        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            // 出すときに毎コマ展開すると、ちょうど検出が走っている最中に引っかかる。
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary

        var frames: [SealFilm.Frame] = []
        var end: TimeInterval = 0
        for index in 0..<CGImageSourceGetCount(source) {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options) else { continue }
            end += delay(in: source, at: index)
            frames.append(SealFilm.Frame(image: UIImage(cgImage: image), end: end))
        }

        guard !frames.isEmpty, end > 0 else {
            logger.error("no usable frames in \(url.lastPathComponent, privacy: .public)")
            return nil
        }
        return SealFilm(frames: frames, duration: end)
    }

    /// このコマを出しておく秒数。
    ///
    /// GIF は 0 や極端に短い値を書けるので、下限を敷いて早回しにならないようにする。
    private static func delay(in source: CGImageSource, at index: Int) -> TimeInterval {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let unclamped = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? TimeInterval
        let clamped = gif?[kCGImagePropertyGIFDelayTime] as? TimeInterval
        return max(unclamped ?? clamped ?? 0.1, 0.02)
    }

    private static func name(for seal: Seal) -> String { "seal-\(seal.rawValue)" }
}

/// 動く絵 1 本を、出す大きさまで縮めて読み込んだもの。
nonisolated struct SealFilm: Sendable {
    /// 1 コマ。`end` はこのコマを出し終える時刻（先頭からの秒数）。
    struct Frame: Sendable {
        let image: UIImage
        let end: TimeInterval
    }

    let frames: [Frame]
    /// 1 周の長さ。
    let duration: TimeInterval

    /// 先頭から `time` 秒の位置に出すコマ。`time` は何周ぶんでも構わない。
    func image(at time: TimeInterval) -> Image? {
        guard duration > 0 else { return frames.first.map { Image(uiImage: $0.image) } }
        let offset = time.truncatingRemainder(dividingBy: duration)
        let frame = frames.first { offset < $0.end } ?? frames.last
        return frame.map { Image(uiImage: $0.image) }
    }
}

/// 結び終えた形の静止画。
struct SealStill: View {
    let seal: Seal
    /// 出す辺の長さ（ポイント）。
    let size: Double

    @State private var image: Image?

    var body: some View {
        SealPlate(size: size) {
            image?.resizable().scaledToFit()
        }
        .task(id: seal) { image = SealArt.still(for: seal) }
    }
}

/// 結び方を見せる動く絵。
///
/// 読み込めるまでと、動きを減らす設定のときは静止画のまま出す。
struct SealMotion: View {
    let seal: Seal
    /// 動かすか。キャプチャが始まったら false にして、止めるべき形を見せる。
    let isAnimating: Bool
    /// 出す辺の長さ（ポイント）。読み込むコマをこの大きさに縮めるために要る。
    let size: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    @State private var still: Image?
    @State private var film: SealFilm?

    var body: some View {
        SealPlate(size: size) {
            if isAnimating, !reduceMotion, let film {
                // 止めるときは TimelineView ごと外す。動かさないのに毎フレーム
                // 起こされると、ちょうどキャプチャ中に CPU を取り合うことになる。
                // 元の GIF はおよそ 9 fps。120Hz の画面の周期で起こされても描くものは
                // 変わらないので、呼ばれる回数に上限を敷く。
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    film.image(at: context.date.timeIntervalSinceReferenceDate)?
                        .resizable()
                        .scaledToFit()
                }
            } else {
                still?.resizable().scaledToFit()
            }
        }
        .task(id: request) { await load(request) }
    }

    /// 読み込みの単位。印か大きさが変わったら読み直す。
    nonisolated private struct Request: Equatable {
        let seal: Seal
        let pixels: Int
    }

    private var request: Request {
        Request(seal: seal, pixels: Int((size * displayScale).rounded()))
    }

    private func load(_ request: Request) async {
        still = SealArt.still(for: request.seal)
        film = nil
        let loaded = await Task.detached(priority: .userInitiated) {
            SealArt.film(for: request.seal, fittingInto: request.pixels)
        }.value
        // 読んでいるあいだに次の印へ進んでいることがある。入れ替わった後の絵を
        // 上書きしないよう、待ったあとに確かめる。
        guard !Task.isCancelled, request == self.request else { return }
        film = loaded
    }
}

/// 絵を載せる白い円。
///
/// 絵の背景が白で塗ってあるので、受け皿も白にして境目を消す。
private struct SealPlate<Content: View>: View {
    let size: Double
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Circle().fill(.white)
            content
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        // 絵は飾り。形の説明は `Jutsu.Step.instruction` が言葉で担う。
        .accessibilityHidden(true)
    }
}
