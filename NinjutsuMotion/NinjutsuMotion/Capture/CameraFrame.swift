import CoreMedia
import CoreVideo

/// キャプチャ 1 フレーム分。
///
/// `@unchecked Sendable` にしているのは `CVPixelBuffer` が CoreFoundation 型で
/// Sendable 保証を持たないため。ここでは「キャプチャキューが所有権を手放してから
/// 送り出し、受け取った側だけが読む」という受け渡しに限定して使うので安全。
/// 書き込みは誰も行わない。
nonisolated struct CameraFrame: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
    let timestamp: CMTime
}
