import AVFoundation

/// カメラが使えるかどうか。使えない場合は Phase 4 で入れるタップ操作の経路に倒す。
///
/// 審査がシミュレータで行われる可能性や、許可を拒否される可能性があるため、
/// 「カメラが無い」は異常系ではなく想定内の分岐として扱う。
nonisolated enum CameraAvailability: Sendable, Equatable {
    case available
    case denied
    case noCaptureDevice

    var canUseCamera: Bool { self == .available }
}

nonisolated enum CameraAuthorization {
    /// 許可状態を問い合わせ、未決なら利用者に尋ねる。
    static func resolve() async -> CameraAvailability {
        guard hasFrontCaptureDevice else { return .noCaptureDevice }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return .available
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            return granted ? .available : .denied
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .denied
        }
    }

    /// シミュレータには前面カメラが無いので、ここで弾かれて代替経路に進む。
    static var hasFrontCaptureDevice: Bool {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera],
            mediaType: .video,
            position: .front
        ).devices.isEmpty == false
    }
}
