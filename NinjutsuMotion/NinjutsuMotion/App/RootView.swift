import SwiftUI

/// 画面の分岐点。
///
/// Phase 1 の時点では「カメラが映るか、映らないなら代替経路を案内するか」だけを担う。
/// 体験の各場面（Awaken / First Seal / Trial / Epilogue）は Phase 3 でここに生やす。
struct RootView: View {
    @State private var camera = CameraController()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch camera.state {
            case .idle, .preparing:
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)

            case .running:
                CameraPreviewView(session: camera.session.captureSession)
                    .ignoresSafeArea()

            case .unavailable(let reason):
                CameraUnavailableView(reason: reason)
            }
        }
        .task { await camera.begin() }
        .statusBarHidden()
    }
}

/// カメラが使えないときの案内。
///
/// ここで行き止まりにしないことが重要。Phase 4 でタップ操作の経路を足して、
/// カメラ無しでも 3 分の体験を完走できるようにする。
private struct CameraUnavailableView: View {
    let reason: CameraController.UnavailableReason

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: reason.symbolName)
                .font(.system(size: 48))
                .foregroundStyle(.secondary)

            Text(reason.title)
                .font(.title2.weight(.semibold))

            Text(reason.message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(32)
        .foregroundStyle(.white)
    }
}
