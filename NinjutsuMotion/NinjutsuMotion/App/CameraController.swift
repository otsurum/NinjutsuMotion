import CoreMedia
import CoreVideo
import Observation
import SwiftUI

/// カメラの起動状態と検出結果を画面に渡す。
///
/// `AVCaptureSession` の操作は `CameraSession` の直列キュー、推論と照合は
/// `HandPoseDetector` / `SealRecognizer` の actor で行う。ここはメインアクターで
/// 「いまどうなっているか」だけを持つ。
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

    /// 直近のフレームで検出した手。骨格の重ね描きが読む。
    private(set) var hands: [HandSample] = []
    /// 術 1 つ分の進行。画面の分岐も判定もこちらが持ち、ここは運ぶだけ。
    private(set) var run: WeaveRun
    /// 映像の横÷縦。重ね描きをプレビューの切り落としに合わせるために要る。
    private(set) var sourceAspect: Double = 16.0 / 9.0
    #if DEBUG
    /// 1 秒あたりの実測検出回数。発熱と取りこぼしの確認用。
    private(set) var measuredDetectionRate: Double = 0
    /// Vision 自体が失敗したフレーム数。
    ///
    /// 「手が写っていない」と「Vision が失敗した」は別物で、後者が続くなら
    /// 向きや構成が疑わしい。読み手は開発用の操作盤だけ。
    private(set) var visionFailureCount = 0
    /// 判定に使える印。お手本を登録するまでは空。
    private(set) var recognizableSeals: [Seal] = []
    /// 直近フレームで Vision が返した手の数。
    ///
    /// 次の 3 つは**切り分けのため**に出す。両手を密着させた印でリングが進まないとき、
    /// 「Vision がそもそも手を返していない」のか「返しているが特徴量で落としている」のかは
    /// これを見ないと分からず、次に何を直すかが決められない。
    private(set) var detectedHandCount = 0
    /// 直近フレームで Vision が返した関節の数（両手ぶんの合計、信頼度の床を通す前）。
    private(set) var returnedJointCount = 0
    /// そのうち特徴量を作れた手の数。
    private(set) var usableHandCount = 0
    #endif

    let settings: TuningSettings
    private let detector = HandPoseDetector()
    private let recognizer: SealRecognizer
    private var detectionTask: Task<Void, Never>?
    /// 背面に回っているあいだ true。起動完了時にカメラを動かすかどうかの判断に使う。
    private var isSuspended = false

    /// 覚えた印の保存先。場所が取れない端末では nil になり、保存なしで遊べる。
    private let libraryStore: SealLibraryStore?

    init(settings: TuningSettings = .default, libraryStore: SealLibraryStore? = SealLibraryStore()) {
        self.settings = settings
        self.libraryStore = libraryStore
        recognizer = SealRecognizer(settings: settings)
        // 前に覚えた印があれば持ったまま始める。紹介の `Begin` が続きへ連れていく。
        run = WeaveRun(
            jutsu: .risingVeil,
            teacher: SealTeacher(learned: libraryStore?.load() ?? [])
        )
    }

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

        await recognizer.prepare()
        #if DEBUG
        recognizableSeals = await recognizer.recognizableSeals
        #endif

        state = .running

        // 待っているあいだに背面へ回っていたら、ここでカメラを動かさない。
        // 許可の確認とテンプレートの読み込みで待つあいだに `suspend()` が走ることがあり、
        // そのまま `session.start()` まで進むと**背面でカメラが動き出す**。
        // `.running` にしてから抜けるので、前面に戻れば `resume()` が起動を引き受ける。
        guard !isSuspended else { return }

        do {
            try await session.start()
            startDetecting()
        } catch {
            state = .unavailable(.failedToStart)
        }
    }

    /// 画面が隠れているあいだはカメラを止める。
    ///
    /// 発熱と電池のためでもあるが、それ以上に「裏でカメラを見ている」状態を
    /// 作らないため。許可は取り直さないので、戻るときは `resume()` で足りる。
    func suspend() {
        // `.preparing` の最中でも受け付ける。起動を待っているあいだに
        // 背面へ回ることがあるため。
        isSuspended = true
        detectionTask?.cancel()
        detectionTask = nil
        session.stop()
        stopRecording()
        // 画面が隠れているあいだのフレームでテンプレートを作らない。
        // 手が外れたままの観測が混ざると、本編でどの印にも当たらなくなる。
        run.discardCurrentTeaching()
        clearDetectionState()
    }

    func resume() async {
        isSuspended = false
        guard state == .running, detectionTask == nil else { return }
        do {
            try await session.start()
            startDetecting()
        } catch {
            state = .unavailable(.failedToStart)
        }
    }

    /// 古い骨格が再開時に一瞬残らないように消す。
    private func clearDetectionState() {
        hands = []
        #if DEBUG
        measuredDetectionRate = 0
        detectedHandCount = 0
        returnedJointCount = 0
        usableHandCount = 0
        #endif
    }

    func updateRotation(_ angle: CGFloat) {
        session.updateRotation(angle)
    }

    // MARK: - 画面からの操作

    /// 紹介からお手本登録へ進む。
    ///
    /// カメラの起動 `begin()` とは別物なので、名前を分けてある。
    func beginTeaching() {
        apply { $0.begin() }
    }

    /// 行き詰まったお手本をやり直す。
    ///
    /// 何を捨てるかは `WeaveRun` が理由ごとに決める。ここは結果を書き戻すだけ。
    func retryTeaching() {
        apply { $0.retryTeaching() }
    }

    /// 紹介から、覚えてある印を捨てて全部撮り直す。
    ///
    /// 残った印が本編で当たらないときに、ここが唯一の抜け道になる。
    func teachEverySealAgain() {
        apply { $0.teachEverySealAgain() }
    }

    #if DEBUG
    /// 覚えた印を全部捨てて、1 つ目のお手本から撮り直す。**開発ビルドだけ。**
    ///
    /// 判定のずれは本編の最中にしか分からないので、紹介まで戻らずにその場から
    /// 撮り直せるようにする。`apply` を通すので、端末に残した集計も空で上書きされる。
    ///
    /// 判定器のテンプレートもここで空に戻す。`run` を戻すだけだと、本編で使っていた
    /// テンプレートが判定器に残り、操作盤の `templates:` も古い数のままになって、
    /// **撮り直しが効いたのかどうかが読めない**。
    func teachEverySealAgainFromAnyStage() {
        apply { $0.teachEverySealAgainFromAnyStage() }
        installTaughtLibrary()
    }
    #endif

    /// 覚えた印を確かめたあと、次のお手本（または本編）へ進む。
    func continueTeaching() {
        apply { $0.continueTeaching() }
    }

    /// カメラを使わず、画面のタップで印を結ぶ経路へ移る。
    func weaveByHand() {
        apply { $0.weaveByHand() }
    }

    /// いまの印を画面の操作で結ぶ。
    func completeCurrentSealByHand() {
        apply { $0.completeCurrentByHand() }
    }

    /// もう一度最初の印から結ぶ。
    func restartWeaving() {
        apply { $0.restart() }
    }

    /// 画面の操作で進行を進め、そのあと始末をつける。
    ///
    /// **画面からの窓口は必ずここを通す。** 覚えたお手本を判定器へ渡す場所を
    /// 窓口ごとに書くと、どれか 1 つで忘れる（全部覚えた人が `Begin` を押すと
    /// 判定器が空のまま本編に入り、印が一つも当たらなくなっていた）。
    ///
    /// ここを通らない `run` の変更は 2 つだけで、どちらも覚えた内容を変えない。
    /// `suspend()` の `discardCurrentTeaching()`（撮っている途中の貯めを捨てるだけ）と、
    /// 検出ループの `ingest`（覚え終えた瞬間にだけ `persistTaughtSeals()` を呼ぶ）。
    private func apply(_ change: (inout WeaveRun) -> Void) {
        let before = run.stage
        change(&run)
        installTaughtLibraryIfEntering(weavingFrom: before)
        // 覚えている内容が変わったかもしれないので、ファイルを進行に合わせ直す。
        persistTaughtSeals()
    }

    private static func isTaught(_ stage: WeaveRun.Stage) -> Bool {
        if case .taught = stage { return true }
        return false
    }

    /// 本編に入った瞬間に、覚えたお手本を判定器へ渡す。
    ///
    /// お手本から本編への移行は画面の操作で起きるので、検出ループではなくここで渡す。
    /// 渡し終える前に届いたフレームは、テンプレートが無いぶん何も確定しないだけで済む
    /// （同梱テンプレートはまだ無く、空の分類器は何も返さない）。
    private func installTaughtLibraryIfEntering(weavingFrom before: WeaveRun.Stage) {
        guard case .weaving = run.stage else { return }
        if case .weaving = before { return }
        installTaughtLibrary()
    }

    /// いま覚えているお手本を判定器へ渡す。
    private func installTaughtLibrary() {
        let library = run.library
        Task { [weak self] in
            guard let self else { return }
            await recognizer.install(library)
            #if DEBUG
            recognizableSeals = await recognizer.recognizableSeals
            #endif
        }
    }

    /// 覚えている印をファイルに映す。
    ///
    /// 書き出すのは集計だけで数百バイト。覚えた時と画面の操作のときにしか呼ばないので、
    /// メインアクターのままで足りる。
    private func persistTaughtSeals() {
        libraryStore?.save(run.taughtMeasurements)
    }

    // MARK: - 検出ループ

    /// フレーム列を読み、間引きながら推論して状態を更新する。
    ///
    /// 描画は 60fps のまま、推論だけ `detectionsPerSecond` に落とす。印は 0.35 秒
    /// 保持して成立するので、毎フレーム推論しても体験は変わらず発熱だけが増える。
    private func startDetecting() {
        // 起動を待っているあいだに背面へ回っていたら、検出を始めない。
        //
        // ここで始めると、カメラは `suspend()` の `stop()` で止まったのに
        // `detectionTask` だけが残り、復帰時の `resume()` が
        // 「もう動いている」と誤認して何もしなくなる（＝映像が戻らない）。
        // `detectionTask` を nil のままにしておけば、次の `resume()` で必ず復帰できる。
        //
        // 呼び出し経路が増えても守れるよう、呼び出し側ではなくここで確認する。
        guard !isSuspended else { return }

        detectionTask?.cancel()
        detectionTask = Task { [weak self] in
            guard let self else { return }
            var lastDetectionTime: TimeInterval?

            for await frame in session.frames {
                if Task.isCancelled { return }

                let time = CMTimeGetSeconds(frame.timestamp)
                guard time.isFinite else { continue }

                let interval = 1 / max(1, settings.detectionsPerSecond)
                if let last = lastDetectionTime, time - last < interval { continue }
                let previousDetectionTime = lastDetectionTime
                lastDetectionTime = time

                sourceAspect = Self.aspect(of: frame)

                let detection = await detector.detect(in: frame)
                if Task.isCancelled { return }

                hands = detection.samples
                noteDiagnostics(at: time, previous: previousDetectionTime, failed: detection.failed)
                noteRecording(detection, at: time)

                let observation = await recognizer.process(samples: detection.samples, at: time)
                if Task.isCancelled { return }

                noteHandCounts(detection, observation)

                // 本編への移行はここでは起きない。お手本がそろっても `.taught` で
                // 止まり、本編へ移るのは画面の操作から。
                let stageBefore = run.stage
                run.ingest(observation, at: time)
                // 1 つ覚えた時点で残す。練習の途中で閉じても続きから始められるように。
                if case .taught = run.stage, !Self.isTaught(stageBefore) {
                    persistTaughtSeals()
                }
            }
        }
    }

    /// 届いたバッファの縦横比。回転は接続側でかけてあるので、この値も回転後のもの。
    private static func aspect(of frame: CameraFrame) -> Double {
        let width = CVPixelBufferGetWidth(frame.pixelBuffer)
        let height = CVPixelBufferGetHeight(frame.pixelBuffer)
        guard width > 0, height > 0 else { return 16.0 / 9.0 }
        return Double(width) / Double(height)
    }

    // MARK: - 計測値と記録（開発用）

    #if DEBUG
    /// 開発用の操作盤に出す値を更新する。
    private func noteDiagnostics(at time: TimeInterval, previous: TimeInterval?, failed: Bool) {
        if let previous, time > previous {
            measuredDetectionRate = 1 / (time - previous)
        }
        if failed { visionFailureCount += 1 }
    }
    /// 手と関節がどこまで来ているかを控える。
    private func noteHandCounts(
        _ detection: HandPoseDetector.Detection,
        _ observation: SealRecognizer.Observation
    ) {
        detectedHandCount = detection.samples.count
        returnedJointCount = detection.samples.reduce(0) { $0 + $1.joints.count }
        usableHandCount = observation.features.handCount
    }
    #else
    /// リリースビルドでは計測値を持たない。読み手は開発用の操作盤だけなので。
    private func noteDiagnostics(at time: TimeInterval, previous: TimeInterval?, failed: Bool) {}
    private func noteHandCounts(
        _ detection: HandPoseDetector.Detection,
        _ observation: SealRecognizer.Observation
    ) {}
    #endif

    #if DEBUG
    /// 実機で十二支 12 種を撮るための記録係。Phase 2 の計測だけに使う。
    private var recorder: HandRecorder?
    private(set) var recordingLabel: Seal?
    private(set) var recordedFrameCount = 0
    /// 書き出した記録の場所。共有シートに渡して取り出す。
    private(set) var savedRecordings: [URL] = []

    var isRecording: Bool { recorder != nil }

    func startRecording(label: Seal, note: String) {
        recorder = HandRecorder(label: label, note: note)
        recordingLabel = label
        recordedFrameCount = 0
        lastRecordingWasEmpty = false
    }

    /// 記録を止めて JSON に書き出す。取り出しは共有シートから。
    @discardableResult
    func stopRecording() -> URL? {
        guard let recorder, let label = recordingLabel else { return nil }
        self.recorder = nil
        recordingLabel = nil
        recordedFrameCount = recorder.frameCount

        lastRecordingWasEmpty = recorder.frameCount == 0
        guard recorder.frameCount > 0 else { return nil }
        guard let directory = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first else { return nil }

        let name = "seal-\(label.rawValue)-\(Int(Date().timeIntervalSince1970)).json"
        let url = directory.appendingPathComponent(name)
        do {
            try recorder.encoded().write(to: url, options: .atomic)
            savedRecordings.append(url)
            return url
        } catch {
            // 記録に失敗しても体験は続く。開発用の経路なので落とさない。
            return nil
        }
    }

    /// 記録を止めたが 1 フレームも撮れていなかったか。画面に出して気づけるようにする。
    private(set) var lastRecordingWasEmpty = false

    /// 記録中なら 1 フレーム足す。
    private func noteRecording(_ detection: HandPoseDetector.Detection, at time: TimeInterval) {
        guard let recorder else { return }
        recorder.append(hands: detection.samples, at: time)
        recordedFrameCount = recorder.frameCount
    }
    #else
    /// リリースビルドでは記録しない。開発用の経路なので丸ごと落とす。
    private func noteRecording(_ detection: HandPoseDetector.Detection, at time: TimeInterval) {}
    private func stopRecording() {}
    #endif
}
