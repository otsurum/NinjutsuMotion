import AVFoundation
import CoreMedia

/// 前面カメラのキャプチャ。
///
/// `nonisolated` にしてあるのは、このプロジェクトが
/// `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` でビルドされるため。
/// 何もしないと `AVCaptureSession` の設定と毎フレームの受け取りがメインアクターに
/// 乗ってしまい、描画がカクつく。セッション操作はすべて専用の直列キューで行う。
///
/// `@unchecked Sendable` の根拠: `session` と `output` の構成・開始・停止はすべて
/// `sessionQueue` の上だけで行う。`captureSession` を外に出しているのは
/// プレビューレイヤーへの受け渡しのためで、これは AVFoundation が想定している使い方。
nonisolated final class CameraSession: @unchecked Sendable {
    /// 検出側が購読するフレーム列。
    let frames: AsyncStream<CameraFrame>

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.sealweaver.camera.session")
    private let output = AVCaptureVideoDataOutput()
    private let sampleHandler: SampleHandler
    /// 解析用バッファの回転。既定は縦持ち。`sessionQueue` の上でだけ触る。
    private var rotationAngle: CGFloat = 90

    /// プレビュー表示に渡すためのセッション。表示以外の目的では触らないこと。
    var captureSession: AVCaptureSession { session }

    init() {
        // 遅れたフレームは積まずに捨てる。古い手の位置を描くより落とすほうがよい。
        let (stream, continuation) = AsyncStream.makeStream(
            of: CameraFrame.self,
            bufferingPolicy: .bufferingNewest(1)
        )
        frames = stream
        sampleHandler = SampleHandler(continuation: continuation)
    }

    /// カメラを構成して動かし始める。すでに動いていれば何もしない。
    func start() async throws {
        try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [self] in
                do {
                    if session.inputs.isEmpty {
                        try configure()
                    }
                    if !session.isRunning {
                        session.startRunning()
                    }
                    resume.resume()
                } catch {
                    resume.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    // MARK: - 構成

    private func configure() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // 720p で十分。解像度を上げても印の判別精度は上がらず、発熱だけ増える。
        session.sessionPreset = .hd1280x720

        guard let device = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera],
            mediaType: .video,
            position: .front
        ).devices.first else {
            throw CameraError.noFrontCamera
        }

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
        session.addInput(input)

        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        output.setSampleBufferDelegate(sampleHandler, queue: sampleHandler.queue)
        guard session.canAddOutput(output) else { throw CameraError.cannotAddOutput }
        session.addOutput(output)

        // 自分の手を鏡像で見せる。鏡に映った自分と同じに見えるほうが印を真似しやすい。
        if let connection = output.connection(with: .video) {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        applyRotation(rotationAngle)
    }

    /// 表示と推論の向きを揃える。
    ///
    /// プレビューだけ回して解析用のバッファを回さないと、画面に見えている手の位置と
    /// Vision が返す座標がずれて、骨格の重ね描きが合わなくなる。同じ角度を両方に入れる。
    func updateRotation(_ angle: CGFloat) {
        sessionQueue.async { [self] in
            rotationAngle = angle
            applyRotation(angle)
        }
    }

    /// 呼び出しは `sessionQueue` の上から。
    private func applyRotation(_ angle: CGFloat) {
        guard let connection = output.connection(with: .video),
              connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    enum CameraError: Error {
        case noFrontCamera
        case cannotAddInput
        case cannotAddOutput
    }

    // MARK: - フレーム受け取り

    /// 専用キューで毎フレーム呼ばれる。ここで重い処理をしないこと。
    private final class SampleHandler: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
        let queue = DispatchQueue(label: "com.sealweaver.camera.frames")
        private let continuation: AsyncStream<CameraFrame>.Continuation

        init(continuation: AsyncStream<CameraFrame>.Continuation) {
            self.continuation = continuation
        }

        deinit { continuation.finish() }

        func captureOutput(
            _ output: AVCaptureOutput,
            didOutput sampleBuffer: CMSampleBuffer,
            from connection: AVCaptureConnection
        ) {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            continuation.yield(
                CameraFrame(
                    pixelBuffer: pixelBuffer,
                    timestamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                )
            )
        }
    }
}
