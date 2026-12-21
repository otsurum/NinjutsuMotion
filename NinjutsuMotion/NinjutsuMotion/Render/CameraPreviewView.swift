import AVFoundation
import SwiftUI
import UIKit

/// ライブ映像の表示。
///
/// 毎フレームを自分で描かずに `AVCaptureVideoPreviewLayer` に任せているのは、
/// 表示が GPU 側で完結してメインスレッドの負荷がほぼゼロになるため。
/// 手の発光やエフェクトはこの上に重ねる。
struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    /// 表示の向きが変わったことを知らせる。解析用バッファも同じ角度に合わせるため。
    var onRotationChange: (CGFloat) -> Void = { _ in }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.onRotationChange = onRotationChange
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.onRotationChange = onRotationChange
    }

    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var onRotationChange: (CGFloat) -> Void = { _ in }
        private var lastReportedAngle: CGFloat?

        var previewLayer: AVCaptureVideoPreviewLayer {
            guard let layer = layer as? AVCaptureVideoPreviewLayer else {
                // layerClass で型を固定しているので到達しない。
                // それでも fatalError は使わない（クラッシュは失格事由に直結する）。
                return AVCaptureVideoPreviewLayer()
            }
            return layer
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            syncOrientation()
        }

        /// iPad は回転するので、表示の向きを画面に追従させる。
        private func syncOrientation() {
            guard let connection = previewLayer.connection else { return }

            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true

            let angle: CGFloat = switch window?.windowScene?.effectiveGeometry.interfaceOrientation {
            case .landscapeLeft: 180
            case .landscapeRight: 0
            case .portraitUpsideDown: 270
            default: 90
            }
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }

            // 同じ角度を何度も通知しない（レイアウトのたびに呼ばれるため）。
            if lastReportedAngle != angle {
                lastReportedAngle = angle
                onRotationChange(angle)
            }
        }
    }
}
