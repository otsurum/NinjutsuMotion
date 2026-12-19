import Observation
import SwiftUI

/// カメラの起動状態を画面に渡すための持ち物。
///
/// `AVCaptureSession` の操作自体は `CameraSession` 側の直列キューで行い、
/// ここは「いまどの状態か」だけをメインアクターで保持する。
@MainActor
@Observable
final class CameraController {
    enum State: Equatable {
        case idle
        case preparing
        case running
        case unavailable(UnavailableReason)
    }

    enum UnavailableReason: Equatable {
        /// 利用者が許可しなかった。
        case permissionDenied
        /// 端末にカメラが無い（シミュレータを含む）。
        case noCamera
        /// 構成や起動に失敗した。
        case failedToStart

        var symbolName: String {
            switch self {
            case .permissionDenied: "hand.raised.slash"
            case .noCamera: "video.slash"
            case .failedToStart: "exclamationmark.triangle"
            }
        }

        var title: String {
            switch self {
            case .permissionDenied: String(localized: "Camera access is off")
            case .noCamera: String(localized: "No camera on this device")
            case .failedToStart: String(localized: "The camera could not start")
            }
        }

        var message: String {
            switch self {
            case .permissionDenied:
                String(localized: "SealWeaver needs the front camera to see your hands. You can turn it on in Settings, or continue without it.")
            case .noCamera:
                String(localized: "You can still weave every seal by hand on screen.")
            case .failedToStart:
                String(localized: "Something went wrong starting the camera. You can still weave every seal by hand on screen.")
            }
        }
    }

    private(set) var state: State = .idle
    let session = CameraSession()

    /// 許可を確かめてからカメラを起動する。失敗しても投げずに状態へ落とす。
    func begin() async {
        guard state == .idle else { return }
        state = .preparing

        switch await CameraAuthorization.resolve() {
        case .denied:
            state = .unavailable(.permissionDenied)
            return
        case .noCaptureDevice:
            state = .unavailable(.noCamera)
            return
        case .available:
            break
        }

        do {
            try await session.start()
            state = .running
        } catch {
            state = .unavailable(.failedToStart)
        }
    }

    func end() {
        session.stop()
        state = .idle
    }
}
