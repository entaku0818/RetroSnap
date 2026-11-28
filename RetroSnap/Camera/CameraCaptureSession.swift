import AVFoundation
import CoreImage
import OSLog
import UIKit

enum CameraPhotoQuality {
    static func preferredDimensions(from supported: [CMVideoDimensions]) -> CMVideoDimensions? {
        // Allow common 12 MP formats such as 4032 × 3024 while limiting Core Image's working set.
        let valid = supported.filter { $0.width > 0 && $0.height > 0 }
        let withinBudget = valid.filter { pixelCount($0) <= 12_500_000 }
        return withinBudget.max { pixelCount($0) < pixelCount($1) }
            ?? valid.min { pixelCount($0) < pixelCount($1) }
    }

    static func makeSettings(
        dimensions: CMVideoDimensions?,
        maximumPriority: AVCapturePhotoOutput.QualityPrioritization
    ) -> AVCapturePhotoSettings {
        let settings = AVCapturePhotoSettings()
        if let dimensions {
            settings.maxPhotoDimensions = dimensions
        }
        settings.photoQualityPrioritization = maximumPriority
        return settings
    }

    private static func pixelCount(_ dimensions: CMVideoDimensions) -> Int64 {
        Int64(dimensions.width) * Int64(dimensions.height)
    }
}

enum CameraOrientation: CaseIterable {
    case portrait
    case portraitUpsideDown
    case landscapeLeft
    case landscapeRight

    init?(interfaceOrientation: UIInterfaceOrientation) {
        switch interfaceOrientation {
        case .portrait: self = .portrait
        case .portraitUpsideDown: self = .portraitUpsideDown
        case .landscapeLeft: self = .landscapeLeft
        case .landscapeRight: self = .landscapeRight
        default: return nil
        }
    }

    var isPortrait: Bool { self == .portrait || self == .portraitUpsideDown }

    var rotationAngle: CGFloat {
        switch self {
        case .portrait: return 90
        case .portraitUpsideDown: return 270
        case .landscapeLeft: return 180
        case .landscapeRight: return 0
        }
    }

    var legacyVideoOrientation: AVCaptureVideoOrientation {
        switch self {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        }
    }
}

enum CameraFraming {
    static func photoAspectRatio(dimensions: CMVideoDimensions, orientation: CameraOrientation) -> CGFloat {
        let short = CGFloat(min(dimensions.width, dimensions.height))
        let long = CGFloat(max(dimensions.width, dimensions.height))
        guard short > 0 else { return 0 }
        return orientation.isPortrait ? short / long : long / short
    }

    static func centerCrop(in extent: CGRect, aspectRatio: CGFloat) -> CGRect {
        guard !extent.isEmpty, !extent.isInfinite, aspectRatio > 0, aspectRatio.isFinite else { return extent }
        let sourceRatio = extent.width / extent.height
        if sourceRatio > aspectRatio {
            let width = extent.height * aspectRatio
            return CGRect(x: extent.midX - width / 2, y: extent.minY, width: width, height: extent.height)
        }
        if sourceRatio < aspectRatio {
            let height = extent.width / aspectRatio
            return CGRect(x: extent.minX, y: extent.midY - height / 2, width: extent.width, height: height)
        }
        return extent
    }
}

final class CameraCaptureSession: NSObject {
    enum State: Equatable {
        case idle
        case starting
        case ready
        case failed
        case permissionDenied
    }

    private enum CaptureError: Error {
        case unavailable
        case captureInProgress
        case missingPhoto
    }

    private let sessionQueue = DispatchQueue(label: "com.entaku.RetroSnap.CaptureSession", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.entaku.RetroSnap.VideoOutput", qos: .userInitiated)
    private let logger = Logger(subsystem: "com.entaku.RetroSnap", category: "CameraCapture")

    // Session graph, capture requests and state transitions are confined to sessionQueue.
    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var deviceRotationAngles: [CameraOrientation: CGFloat] = [:]
    private var photoDimensions: CMVideoDimensions?
    private var photoCapture: PhotoCapture?
    private var orientation = CameraOrientation.portrait
    private var shouldRun = false
    private var isRequestingAccess = false
    private var state = State.idle
    private var onStateChange: ((State) -> Void)?

    // Accessed on videoQueue, including frames generated in the simulator.
    private var onFrame: ((CIImage) -> Void)?
    private var previewPhotoDimensions: CMVideoDimensions?

    #if targetEnvironment(simulator)
    private var sampleImage: UIImage?
    #endif

    override init() {
        super.init()
        #if !targetEnvironment(simulator)
        let notifications = NotificationCenter.default
        notifications.addObserver(
            self,
            selector: #selector(sessionWasInterrupted(_:)),
            name: AVCaptureSession.wasInterruptedNotification,
            object: session
        )
        notifications.addObserver(
            self,
            selector: #selector(sessionInterruptionEnded(_:)),
            name: AVCaptureSession.interruptionEndedNotification,
            object: session
        )
        notifications.addObserver(
            self,
            selector: #selector(sessionRuntimeError(_:)),
            name: AVCaptureSession.runtimeErrorNotification,
            object: session
        )
        #endif
    }

    func setFrameHandler(_ handler: @escaping (CIImage) -> Void) {
        videoQueue.async { self.onFrame = handler }
    }

    func setStateHandler(_ handler: @escaping (State) -> Void) {
        sessionQueue.async {
            self.onStateChange = handler
            let state = self.state
            DispatchQueue.main.async { handler(state) }
        }
    }

    func setRunning(_ running: Bool, orientation: CameraOrientation) {
        sessionQueue.async {
            self.updateOrientation(orientation)
            self.shouldRun = running
            self.updateRunningState()
        }
    }

    func setOrientation(_ orientation: CameraOrientation) {
        sessionQueue.async {
            guard self.orientation != orientation else { return }
            self.updateOrientation(orientation)
        }
    }

    func capture(orientation: CameraOrientation, completion: @escaping (Result<UIImage, Error>) -> Void) {
        sessionQueue.async {
            self.takePhoto(orientation: orientation) { result in
                DispatchQueue.main.async { completion(result) }
            }
        }
    }

    private func takePhoto(
        orientation: CameraOrientation,
        completion: @escaping (Result<UIImage, Error>) -> Void
    ) {
        guard state == .ready else {
            completion(.failure(CaptureError.unavailable))
            return
        }

        #if targetEnvironment(simulator)
        updateOrientation(orientation)
        if let sampleImage {
            completion(.success(sampleImage))
        } else {
            completion(.failure(CaptureError.missingPhoto))
        }
        #else
        guard photoCapture == nil else {
            completion(.failure(CaptureError.captureInProgress))
            return
        }
        guard session.isRunning, !session.isInterrupted,
              let connection = photoOutput.connection(with: .video), connection.isActive else {
            completion(.failure(CaptureError.unavailable))
            return
        }

        updateOrientation(orientation)
        let settings = CameraPhotoQuality.makeSettings(
            dimensions: photoDimensions,
            maximumPriority: photoOutput.maxPhotoQualityPrioritization
        )
        let capture = PhotoCapture { [weak self] result in
            guard let self else { return }
            self.sessionQueue.async {
                self.photoCapture = nil
                if self.shouldRun {
                    self.apply(self.orientation, to: self.photoOutput.connection(with: .video))
                } else {
                    self.updateRunningState()
                }
                completion(result)
            }
        }
        photoCapture = capture
        photoOutput.capturePhoto(with: settings, delegate: capture)
        #endif
    }

    private func updateRunningState() {
        guard shouldRun else {
            // Let AVFoundation finish an active shot before stopping the session.
            if photoCapture == nil, session.isRunning {
                session.stopRunning()
            }
            setState(.idle)
            return
        }

        #if targetEnvironment(simulator)
        if state != .ready {
            refreshSampleImage()
        }
        setState(sampleImage == nil ? .failed : .ready)
        #else
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startSession()
        case .notDetermined:
            guard !isRequestingAccess else { return }
            isRequestingAccess = true
            setState(.starting)
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                self.sessionQueue.async {
                    self.isRequestingAccess = false
                    guard self.shouldRun else { return }
                    if granted {
                        self.startSession()
                    } else {
                        self.setState(.permissionDenied)
                    }
                }
            }
        default:
            setState(.permissionDenied)
        }
        #endif
    }

    private func setState(_ state: State) {
        guard self.state != state else { return }
        self.state = state
        if let onStateChange {
            DispatchQueue.main.async { onStateChange(state) }
        }
    }

    #if !targetEnvironment(simulator)
    private func startSession() {
        guard !session.isInterrupted else {
            setState(.starting)
            return
        }
        guard !session.isRunning else {
            setState(.ready)
            return
        }

        setState(.starting)
        do {
            if device == nil {
                try configureSession()
            }
            session.startRunning()
            setState(session.isRunning ? .ready : .failed)
        } catch {
            logger.error("Unable to configure camera: \(error.localizedDescription)")
            setState(.failed)
        }
    }

    private func configureSession() throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw CaptureError.unavailable
        }
        let input = try AVCaptureDeviceInput(device: device)

        try configureSessionGraph(input)

        // The preset is committed before querying activeFormat. The output limits are set before startRunning.
        self.device = device
        photoOutput.maxPhotoQualityPrioritization = .quality
        let dimensions = CameraPhotoQuality.preferredDimensions(from: device.activeFormat.supportedMaxPhotoDimensions)
        if let dimensions {
            photoOutput.maxPhotoDimensions = dimensions
        }
        photoDimensions = dimensions
        videoQueue.async { self.previewPhotoDimensions = dimensions }
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
            for orientation in CameraOrientation.allCases {
                deviceRotationAngles[orientation] = coordinator.videoRotationAngleRelative(
                    toDeviceOrientation: orientation.legacyVideoOrientation
                )
            }
        }
        #endif
        updateOrientation(orientation)
    }

    private func configureSessionGraph(_ input: AVCaptureDeviceInput) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        guard session.canAddInput(input) else { throw CaptureError.unavailable }
        session.addInput(input)

        guard session.canAddOutput(photoOutput) else {
            session.removeInput(input)
            throw CaptureError.unavailable
        }
        session.addOutput(photoOutput)

        guard session.canAddOutput(videoOutput) else {
            session.removeOutput(photoOutput)
            session.removeInput(input)
            throw CaptureError.unavailable
        }
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        session.addOutput(videoOutput)
        if session.canSetSessionPreset(.photo) {
            session.sessionPreset = .photo
        }
    }

    @objc private func sessionWasInterrupted(_ notification: Notification) {
        sessionQueue.async {
            if self.shouldRun {
                self.setState(.starting)
            }
        }
    }

    @objc private func sessionInterruptionEnded(_ notification: Notification) {
        sessionQueue.async {
            if self.shouldRun {
                self.updateRunningState()
            }
        }
    }

    @objc private func sessionRuntimeError(_ notification: Notification) {
        let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError
        sessionQueue.async {
            guard self.shouldRun else { return }
            if error?.code == .mediaServicesWereReset {
                self.updateRunningState()
            } else {
                self.logger.error("Camera stopped: \(error?.localizedDescription ?? "Unknown capture session error")")
                self.setState(.failed)
            }
        }
    }
    #endif

    private func updateOrientation(_ orientation: CameraOrientation) {
        #if targetEnvironment(simulator)
        let changedShape = self.orientation.isPortrait != orientation.isPortrait
        #endif
        self.orientation = orientation

        #if targetEnvironment(simulator)
        if shouldRun, changedShape {
            refreshSampleImage()
        }
        #else
        apply(orientation, to: videoOutput.connection(with: .video))
        if photoCapture == nil {
            apply(orientation, to: photoOutput.connection(with: .video))
        }
        #endif
    }

    #if targetEnvironment(simulator)
    private func refreshSampleImage() {
        let size = orientation.isPortrait ? CGSize(width: 900, height: 1200) : CGSize(width: 1200, height: 900)
        let image = SamplePreviewFrame.makeImage(size: size)
        sampleImage = image
        videoQueue.async {
            if let frame = image?.orientedCIImage {
                self.onFrame?(frame)
            }
        }
    }
    #endif

    private func apply(_ orientation: CameraOrientation, to connection: AVCaptureConnection?) {
        guard let connection else { return }
        if #available(iOS 17.0, *) {
            let angle = deviceRotationAngles[orientation] ?? orientation.rotationAngle
            if connection.isVideoRotationAngleSupported(angle) {
                if connection.videoRotationAngle != angle {
                    connection.videoRotationAngle = angle
                }
                return
            }
        }
        if connection.isVideoOrientationSupported, connection.videoOrientation != orientation.legacyVideoOrientation {
            connection.videoOrientation = orientation.legacyVideoOrientation
        }
    }

    private final class PhotoCapture: NSObject, AVCapturePhotoCaptureDelegate {
        private let completion: (Result<UIImage, Error>) -> Void
        private var processedPhoto: Result<UIImage, Error> = .failure(CaptureError.missingPhoto)

        init(completion: @escaping (Result<UIImage, Error>) -> Void) {
            self.completion = completion
        }

        func photoOutput(
            _ output: AVCapturePhotoOutput,
            didFinishProcessingPhoto photo: AVCapturePhoto,
            error: Error?
        ) {
            if let error {
                processedPhoto = .failure(error)
            } else if let data = photo.fileDataRepresentation(), let image = UIImage(data: data) {
                // UIImage retains the photo's EXIF orientation for FilmRenderer to normalize on its queue.
                processedPhoto = .success(image)
            }
        }

        func photoOutput(
            _ output: AVCapturePhotoOutput,
            didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
            error: Error?
        ) {
            completion(error.map { .failure($0) } ?? processedPhoto)
        }
    }
}

extension CameraCaptureSession: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let frame = CIImage(cvPixelBuffer: buffer)
        guard let dimensions = previewPhotoDimensions else {
            onFrame?(frame)
            return
        }

        // The buffer already has the connection's rotation. Its shape also handles frames queued before rotation.
        let orientation: CameraOrientation = frame.extent.height > frame.extent.width ? .portrait : .landscapeRight
        let ratio = CameraFraming.photoAspectRatio(dimensions: dimensions, orientation: orientation)
        let crop = CameraFraming.centerCrop(in: frame.extent, aspectRatio: ratio)
        onFrame?(crop == frame.extent ? frame : frame.cropped(to: crop))
    }
}
