import CoreGraphics

/// `resizeAspectFill` のプレビュー上で、映像の正規化座標を画面座標へ写す。
///
/// プレビューは映像を画面いっぱいに「覆う」ので、縦横比が合わない分は切り落とされる。
/// 正規化座標をそのまま画面全体に線形に写すと、その切り落とし分だけ骨格がずれる。
/// ここで同じ切り落としを再現して、重ね描きを映像に合わせる。
nonisolated enum AspectFill {

    /// - Parameters:
    ///   - normalized: Vision の正規化座標（左下原点、0...1）。
    ///   - sourceAspect: 映像の横÷縦。
    ///   - size: 表示領域の大きさ。
    /// - Returns: SwiftUI の座標（左上原点、ピクセル）。
    static func point(
        normalized: CGPoint,
        sourceAspect: Double,
        in size: CGSize
    ) -> CGPoint {
        let displayed = displayedSize(sourceAspect: sourceAspect, in: size)
        let xOffset = (size.width - displayed.width) / 2
        let yOffset = (size.height - displayed.height) / 2

        return CGPoint(
            x: xOffset + normalized.x * displayed.width,
            // Vision は左下原点、SwiftUI は左上原点なので y を反転する。
            y: yOffset + (1 - normalized.y) * displayed.height
        )
    }

    /// 画面を覆うまで拡大したあとの映像の大きさ。表示領域より必ず大きいか等しい。
    static func displayedSize(sourceAspect: Double, in size: CGSize) -> CGSize {
        guard sourceAspect > 0, size.width > 0, size.height > 0 else { return size }
        let viewAspect = size.width / size.height

        if sourceAspect > viewAspect {
            // 映像のほうが横長。高さを合わせて左右がはみ出す。
            return CGSize(width: size.height * sourceAspect, height: size.height)
        } else {
            // 映像のほうが縦長。幅を合わせて上下がはみ出す。
            return CGSize(width: size.width, height: size.width / sourceAspect)
        }
    }
}
