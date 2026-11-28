import AppTrackingTransparency
import Combine
import ComposableArchitecture
import os
import SwiftUI
import UIKit

struct CameraShutter {
    private(set) var request: CameraCaptureRequest?

    mutating func begin(_ request: CameraCaptureRequest) -> Bool {
        guard self.request == nil else { return false }
        self.request = request
        return true
    }

    mutating func finish() -> CameraCaptureRequest? {
        defer { request = nil }
        return request
    }
}

final class CameraViewController: UIViewController {
    fileprivate static let backgroundColor = UIColor(red: 0.065, green: 0.069, blue: 0.075, alpha: 1)
    private static let panelColor = UIColor(red: 0.112, green: 0.121, blue: 0.132, alpha: 1)
    private static let lineColor = UIColor(white: 1, alpha: 0.12)
    private static let log = Logger(subsystem: "com.entaku.RetroSnap", category: "CameraUI")

    private let cameraSelection = CameraSelection()
    private let store = StoreClient.shared
    private let captureSession = CameraCaptureSession()
    private lazy var filmPreviewView = FilmPreviewView(camera: cameraSelection.selected)
    private lazy var carouselHost = UIHostingController(
        rootView: CameraCarouselView(selection: cameraSelection, store: store)
    )

    private let stage = UIView()
    private let capturedImageView = UIImageView()
    private let cameraMessage = UILabel()
    private let cameraSpinner = UIActivityIndicatorView(style: .medium)
    private let panel = UIView()
    private let layout = UIStackView()
    private let captureButton = CameraShutterButton()
    private let settingsButton = UIButton(type: .system)
    private let photosButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private let savingLabel = UILabel()
    private let lockedNotice = UIStackView()

    private var panelWidth: NSLayoutConstraint?
    private var panelContentTop: NSLayoutConstraint?
    private var previewAspect: NSLayoutConstraint?
    private var reviewAspect: NSLayoutConstraint?
    private var subscriptions: Set<AnyCancellable> = []

    private var orientation: CameraOrientation = .portrait
    private var sessionState: CameraCaptureSession.State = .idle
    private var sessionRequested = false
    private var cameraVisible = false
    private var sheetPresented = false
    private var shutter = CameraShutter()
    private var pendingCapture: (image: UIImage, request: CameraCaptureRequest)?
    private var isSaving = false
    private var feedback: CameraFeedback?

    private enum CameraFeedback {
        case saved
        case saveFailed
        case captureFailed
    }

    private var isReviewing: Bool { capturedImageView.image != nil }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Self.backgroundColor
        view.overrideUserInterfaceStyle = .dark

        configureLayout()
        configureStage()
        configureControlPanel()
        configureCamera()
        updateControls()
        requestTrackingAuthorization()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        cameraVisible = true
        refreshSession()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshSession()
        presentFeedbackIfVisible()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cameraVisible = false
        refreshSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        let safeSize = view.safeAreaLayoutGuide.layoutFrame.size
        let isWide = safeSize.width > safeSize.height && safeSize.width >= 440
        if isWide, let panelWidth {
            let width = max(216, min(282, floor(safeSize.width * 0.38)))
            if panelWidth.constant != width {
                panelWidth.constant = width
            }
        }
        if (layout.axis == .horizontal) != isWide {
            panelWidth?.isActive = false
            layout.axis = isWide ? .horizontal : .vertical
            panelWidth?.isActive = isWide
            panelContentTop?.isActive = !isWide
        }

        updateOrientation()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.updateOrientation()
        }
    }

    private func configureLayout() {
        layout.translatesAutoresizingMaskIntoConstraints = false
        layout.axis = .vertical
        layout.spacing = 10
        layout.addArrangedSubview(stage)
        layout.addArrangedSubview(panel)
        view.addSubview(layout)

        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            layout.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: 6),
            layout.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -6),
            layout.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 12),
            layout.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -12),
        ])
        panelWidth = panel.widthAnchor.constraint(equalToConstant: 282)
    }

    private func configureStage() {
        let preview = filmPreviewView
        preview.isAccessibilityElement = true
        preview.accessibilityTraits = .image
        preview.accessibilityLabel = String(localized: "camera.control.preview")
        preview.accessibilityIdentifier = "camera.preview"
        previewAspect = placeImageView(preview)

        capturedImageView.contentMode = .scaleAspectFit
        capturedImageView.isAccessibilityElement = true
        capturedImageView.accessibilityTraits = .image
        capturedImageView.accessibilityLabel = String(localized: "camera.control.review")
        capturedImageView.accessibilityIdentifier = "camera.review"
        reviewAspect = placeImageView(capturedImageView)

        preview.onAspectChange = { [weak self, weak preview] ratio in
            guard let self, let preview else { return }
            Self.setAspect(ratio, for: preview, constraint: &self.previewAspect)
        }

        cameraMessage.textColor = UIColor(white: 0.86, alpha: 1)
        cameraMessage.textAlignment = .center
        cameraMessage.font = .preferredFont(forTextStyle: .subheadline)
        cameraMessage.adjustsFontForContentSizeCategory = true
        cameraMessage.numberOfLines = 0
        cameraMessage.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(cameraMessage)

        cameraSpinner.color = UIColor(white: 0.88, alpha: 1)
        cameraSpinner.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(cameraSpinner)

        NSLayoutConstraint.activate([
            cameraMessage.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            cameraMessage.leadingAnchor.constraint(equalTo: stage.leadingAnchor, constant: 20),
            cameraMessage.trailingAnchor.constraint(equalTo: stage.trailingAnchor, constant: -20),
            cameraSpinner.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            cameraSpinner.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
        ])
    }

    private func placeImageView(_ imageView: UIView) -> NSLayoutConstraint {
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.backgroundColor = .black
        imageView.layer.cornerRadius = 9
        imageView.layer.borderWidth = 1 / max(1, view.traitCollection.displayScale)
        imageView.layer.borderColor = Self.lineColor.cgColor
        imageView.clipsToBounds = true
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        stage.addSubview(imageView)

        let fitWidth = imageView.widthAnchor.constraint(equalTo: stage.widthAnchor)
        fitWidth.priority = UILayoutPriority(rawValue: 749)
        let fitHeight = imageView.heightAnchor.constraint(equalTo: stage.heightAnchor)
        fitHeight.priority = UILayoutPriority(rawValue: 748)
        let aspect = imageView.widthAnchor.constraint(equalTo: imageView.heightAnchor, multiplier: 3.0 / 4.0)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            imageView.widthAnchor.constraint(lessThanOrEqualTo: stage.widthAnchor),
            imageView.heightAnchor.constraint(lessThanOrEqualTo: stage.heightAnchor),
            fitWidth,
            fitHeight,
            aspect,
        ])
        return aspect
    }

    private static func setAspect(_ ratio: CGFloat, for imageView: UIView, constraint: inout NSLayoutConstraint?) {
        guard ratio.isFinite, ratio > 0,
              constraint.map({ abs($0.multiplier - ratio) > 0.001 }) ?? true else { return }
        constraint?.isActive = false
        let aspect = imageView.widthAnchor.constraint(equalTo: imageView.heightAnchor, multiplier: ratio)
        aspect.isActive = true
        constraint = aspect
    }

    private func configureControlPanel() {
        panel.backgroundColor = Self.panelColor
        panel.layer.cornerRadius = 18
        panel.layer.borderWidth = 1 / max(1, view.traitCollection.displayScale)
        panel.layer.borderColor = Self.lineColor.cgColor

        carouselHost.sizingOptions = .intrinsicContentSize
        carouselHost.view.backgroundColor = .clear
        addChild(carouselHost)

        configureLockedNotice()
        let controls = UIStackView(arrangedSubviews: [carouselHost.view, lockedNotice, makeButtonRow()])
        controls.axis = .vertical
        controls.spacing = 10
        controls.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(controls)
        carouselHost.didMove(toParent: self)

        let verticalPadding: CGFloat = 12
        let preferredTop = controls.topAnchor.constraint(equalTo: panel.topAnchor, constant: verticalPadding)
        preferredTop.priority = UILayoutPriority(rawValue: 999)
        panelContentTop = preferredTop
        NSLayoutConstraint.activate([
            controls.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            controls.centerYAnchor.constraint(equalTo: panel.centerYAnchor),
            controls.topAnchor.constraint(greaterThanOrEqualTo: panel.topAnchor, constant: verticalPadding),
            controls.bottomAnchor.constraint(lessThanOrEqualTo: panel.bottomAnchor, constant: -verticalPadding),
            preferredTop,
        ])
    }

    private func makeButtonRow() -> UIView {
        let row = UIView()
        configureUtilityButton(
            settingsButton, symbol: "gearshape", label: String(localized: "camera.control.settings"),
            identifier: "camera.settings", action: #selector(openSettings)
        )
        configureUtilityButton(
            photosButton, symbol: "photo.on.rectangle.angled", label: String(localized: "camera.control.photos"),
            identifier: "camera.photos", action: #selector(openPhotosView)
        )
        configureUtilityButton(
            closeButton, symbol: "xmark", label: String(localized: "camera.control.close"),
            identifier: "camera.close", action: #selector(closeReview)
        )

        captureButton.translatesAutoresizingMaskIntoConstraints = false
        captureButton.accessibilityLabel = String(localized: "camera.control.shutter")
        captureButton.accessibilityIdentifier = "camera.shutter"
        captureButton.addTarget(self, action: #selector(takePhoto), for: .touchUpInside)

        savingLabel.text = String(localized: "camera.status.saving")
        savingLabel.textColor = UIColor(white: 0.90, alpha: 1)
        savingLabel.textAlignment = .center
        savingLabel.font = .preferredFont(forTextStyle: .footnote)
        savingLabel.adjustsFontForContentSizeCategory = true
        savingLabel.numberOfLines = 2
        savingLabel.translatesAutoresizingMaskIntoConstraints = false

        for child in [settingsButton, photosButton, closeButton, captureButton, savingLabel] as [UIView] {
            row.addSubview(child)
        }
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 72),
            settingsButton.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 18),
            settingsButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            closeButton.leadingAnchor.constraint(equalTo: settingsButton.leadingAnchor),
            closeButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            photosButton.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -18),
            photosButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            captureButton.centerXAnchor.constraint(equalTo: row.centerXAnchor),
            captureButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            captureButton.widthAnchor.constraint(equalToConstant: 72),
            captureButton.heightAnchor.constraint(equalTo: captureButton.widthAnchor),
            savingLabel.leadingAnchor.constraint(equalTo: closeButton.trailingAnchor, constant: 8),
            savingLabel.trailingAnchor.constraint(equalTo: photosButton.leadingAnchor, constant: -8),
            savingLabel.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    private func configureUtilityButton(
        _ button: UIButton, symbol: String, label: String, identifier: String, action: Selector
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(
            pointSize: 19, weight: .medium
        )), for: .normal)
        button.tintColor = UIColor(white: 0.92, alpha: 1)
        button.backgroundColor = UIColor(white: 1, alpha: 0.065)
        button.layer.cornerRadius = 14
        button.layer.borderWidth = 1 / max(1, view.traitCollection.displayScale)
        button.layer.borderColor = Self.lineColor.cgColor
        button.accessibilityLabel = label
        button.accessibilityIdentifier = identifier
        button.addTarget(self, action: action, for: .touchUpInside)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 48),
            button.heightAnchor.constraint(equalTo: button.widthAnchor),
        ])
    }

    private func configureLockedNotice() {
        let label = UILabel()
        label.text = String(localized: "capture.locked.notice")
        label.textColor = UIColor(white: 0.93, alpha: 1)
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textAlignment = .center
        label.accessibilityIdentifier = "camera.lockedNotice"

        var configuration = UIButton.Configuration.filled()
        configuration.title = String(localized: "capture.locked.openStore")
        configuration.baseBackgroundColor = CameraShutterButton.accent
        configuration.baseForegroundColor = Self.backgroundColor
        configuration.cornerStyle = .medium
        let button = UIButton(configuration: configuration)
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.textAlignment = .center
        button.accessibilityIdentifier = "camera.lockedNotice.openStore"
        button.addTarget(self, action: #selector(openStoreForPendingCapture), for: .touchUpInside)
        let buttonHeight = button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        buttonHeight.priority = UILayoutPriority(rawValue: 999)
        buttonHeight.isActive = true

        lockedNotice.axis = .vertical
        lockedNotice.spacing = 8
        lockedNotice.isLayoutMarginsRelativeArrangement = true
        lockedNotice.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 0, trailing: 16)
        lockedNotice.addArrangedSubview(label)
        lockedNotice.addArrangedSubview(button)
    }

    private func configureCamera() {
        let preview = filmPreviewView
        captureSession.setFrameHandler { [weak preview] frame in
            preview?.enqueue(frame)
        }
        captureSession.setStateHandler { [weak self] state in
            guard let self, self.sessionRequested, state != .idle else { return }
            self.sessionState = state
            self.updateControls()
        }

        cameraSelection.$selected
            .sink { [weak preview] spec in preview?.camera = spec }
            .store(in: &subscriptions)

        let notifications = NotificationCenter.default
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.didBecomeActiveNotification] {
            notifications.publisher(for: name)
                .sink { [weak self] _ in
                    self?.refreshSession()
                    self?.presentFeedbackIfVisible()
                }
                .store(in: &subscriptions)
        }
    }

    private func updateOrientation() {
        guard let interfaceOrientation = view.window?.windowScene?.interfaceOrientation,
              let orientation = CameraOrientation(interfaceOrientation: interfaceOrientation),
              orientation != self.orientation else { return }
        self.orientation = orientation
        if sessionRequested {
            captureSession.setOrientation(orientation)
        }
    }

    private func refreshSession() {
        updateOrientation()
        let shouldRun = cameraVisible && !sheetPresented && !isReviewing
            && UIApplication.shared.applicationState != .background
        guard shouldRun != sessionRequested else { return }
        sessionRequested = shouldRun
        sessionState = shouldRun ? .starting : .idle
        captureSession.setRunning(shouldRun, orientation: orientation)
        updateControls()
    }

    private func updateControls() {
        let isCapturing = shutter.request != nil
        let reviewing = isReviewing
        filmPreviewView.isHidden = reviewing || sessionState == .failed || sessionState == .permissionDenied
        capturedImageView.isHidden = !reviewing
        carouselHost.view.isHidden = reviewing
        carouselHost.view.isUserInteractionEnabled = !isCapturing
        captureButton.isHidden = reviewing
        captureButton.isEnabled = sessionState == .ready && !isCapturing && !sheetPresented
        captureButton.setCapturing(isCapturing)
        settingsButton.isHidden = reviewing
        settingsButton.isEnabled = !isCapturing
        photosButton.isEnabled = !isCapturing && !isSaving
        closeButton.isHidden = !reviewing
        closeButton.isEnabled = !isSaving
        savingLabel.isHidden = !isSaving
        lockedNotice.isHidden = pendingCapture == nil

        switch sessionState {
        case .failed:
            cameraMessage.text = String(localized: "camera.error.unavailable")
        case .permissionDenied:
            cameraMessage.text = String(localized: "camera.error.permission")
        case .idle, .starting, .ready:
            cameraMessage.text = nil
        }
        cameraMessage.isHidden = reviewing || cameraMessage.text == nil
        if !reviewing, sessionState == .starting {
            cameraSpinner.startAnimating()
        } else {
            cameraSpinner.stopAnimating()
        }
    }

    @objc private func takePhoto() {
        guard sessionRequested, sessionState == .ready, !isReviewing, presentedViewController == nil else { return }

        updateOrientation()
        let request = CameraCaptureRequest(camera: cameraSelection.selected, date: Date(), orientation: orientation)
        guard shutter.begin(request) else { return }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        updateControls()
        captureSession.capture(orientation: request.orientation) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let image):
                FilmRenderer.shared.render(image, with: request.camera, capturedAt: request.date) { [weak self] developed in
                    guard let self, let request = self.shutter.finish() else { return }
                    guard let developed else {
                        self.captureFailed()
                        return
                    }
                    self.showReview(developed, request: request)
                }
            case .failure(let error):
                Self.log.error("Capture failed: \(String(describing: error), privacy: .public)")
                _ = self.shutter.finish()
                self.captureFailed()
            }
        }
    }

    private func captureFailed() {
        feedback = .captureFailed
        updateControls()
        presentFeedbackIfVisible()
    }

    private func showReview(_ image: UIImage, request: CameraCaptureRequest) {
        capturedImageView.image = image
        Self.setAspect(image.size.width / image.size.height, for: capturedImageView, constraint: &reviewAspect)
        refreshSession()

        switch CaptureGate.disposition(for: request.camera, entitlements: store) {
        case .save:
            save(image, request: request)
        case .requirePurchase(let id):
            pendingCapture = (image, request)
            updateControls()
            presentCameraStore(highlighting: id)
        }
    }

    @objc private func closeReview() {
        guard isReviewing, !isSaving else { return }
        capturedImageView.image = nil
        pendingCapture = nil
        feedback = nil
        updateControls()
        refreshSession()
    }

    @objc private func openSettings() {
        guard shutter.request == nil else { return }
        presentCameraSheet(SettingsView(store: store))
    }

    @objc private func openPhotosView() {
        guard shutter.request == nil, !isSaving else { return }
        let photosView = PhotosView(store: Store(initialState: Photos.State()) { Photos() })
        presentCameraSheet(photosView)
    }

    @objc private func openStoreForPendingCapture() {
        guard let pendingCapture else { return }
        presentCameraStore(highlighting: pendingCapture.request.camera.id)
    }

    private func presentCameraStore(highlighting id: CameraID) {
        let storeView = CameraStoreView(store: store, highlighted: id)
        presentCameraSheet(storeView) { [weak self] in
            self?.savePendingCaptureIfUnlocked()
        }
    }

    private func savePendingCaptureIfUnlocked() {
        guard let pendingCapture, store.isUnlocked(pendingCapture.request.camera) else { return }
        self.pendingCapture = nil
        save(pendingCapture.image, request: pendingCapture.request)
    }

    private func presentCameraSheet<Content: View>(_ content: Content, onDismiss: (() -> Void)? = nil) {
        guard view.window != nil, UIApplication.shared.applicationState == .active,
              presentedViewController == nil, !sheetPresented else { return }
        sheetPresented = true
        refreshSession()
        updateControls()

        let sheet = CameraSheetHost(rootView: content)
        sheet.modalPresentationStyle = .pageSheet
        sheet.sheetPresentationController?.prefersGrabberVisible = true
        sheet.sheetPresentationController?.prefersEdgeAttachedInCompactHeight = true
        sheet.onDismiss = { [weak self] in
            guard let self else { return }
            self.sheetPresented = false
            self.refreshSession()
            self.updateControls()
            onDismiss?()
            self.presentFeedbackIfVisible()
        }
        present(sheet, animated: true)
    }

    private func save(_ image: UIImage, request: CameraCaptureRequest) {
        isSaving = true
        updateControls()
        CameraCaptureStorage.shared.save(image, request: request) { [weak self] result in
            guard let self else { return }
            self.isSaving = false
            switch result {
            case .success:
                self.feedback = .saved
            case .failure(let error):
                Self.log.error("Could not save photo: \(String(describing: error), privacy: .public)")
                self.feedback = .saveFailed
            }
            self.updateControls()
            self.presentFeedbackIfVisible()
        }
    }

    private func presentFeedbackIfVisible() {
        guard let feedback, view.window != nil, cameraVisible, !sheetPresented,
              UIApplication.shared.applicationState == .active, presentedViewController == nil else { return }
        self.feedback = nil
        switch feedback {
        case .saved:
            let alert = UIAlertController(title: nil, message: String(localized: "Save Photo"), preferredStyle: .alert)
            alert.view.accessibilityIdentifier = "camera.savedAlert"
            present(alert, animated: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak alert] in
                alert?.dismiss(animated: true)
            }
        case .saveFailed:
            presentError(String(localized: "camera.error.save"))
        case .captureFailed:
            presentError(String(localized: "camera.error.capture"))
        }
    }

    private func presentError(_ message: String) {
        let alert = UIAlertController(
            title: String(localized: "camera.error.title"), message: message, preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "camera.control.ok"), style: .cancel))
        present(alert, animated: true)
    }

    private func requestTrackingAuthorization() {
        guard ATTrackingManager.trackingAuthorizationStatus == .notDetermined else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            ATTrackingManager.requestTrackingAuthorization { _ in }
        }
    }
}

private final class CameraSheetHost<Content: View>: UIHostingController<Content>, UIAdaptivePresentationControllerDelegate {
    var onDismiss: (() -> Void)?

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        presentationController?.delegate = self
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            notifyDismissal()
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        notifyDismissal()
    }

    private func notifyDismissal() {
        guard let onDismiss else { return }
        self.onDismiss = nil
        DispatchQueue.main.async(execute: onDismiss)
    }
}

private final class CameraShutterButton: UIButton {
    static let accent = UIColor(red: 0.96, green: 0.91, blue: 0.79, alpha: 1)

    private let ring = CAShapeLayer()
    private let disc = CAShapeLayer()
    private let spinner = UIActivityIndicatorView(style: .medium)

    init() {
        super.init(frame: .zero)
        layer.addSublayer(ring)
        layer.addSublayer(disc)
        ring.fillColor = UIColor.clear.cgColor
        ring.lineWidth = 2
        spinner.color = Self.accent
        spinner.isUserInteractionEnabled = false
        addSubview(spinner)
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isEnabled: Bool {
        didSet { updateAppearance() }
    }

    override var isHighlighted: Bool {
        didSet { updateAppearance() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        ring.frame = bounds
        ring.path = UIBezierPath(ovalIn: bounds.insetBy(dx: 3, dy: 3)).cgPath
        disc.frame = bounds
        disc.path = UIBezierPath(ovalIn: bounds.insetBy(dx: 10, dy: 10)).cgPath
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    func setCapturing(_ capturing: Bool) {
        if capturing {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        updateAppearance()
    }

    private func updateAppearance() {
        let opacity: CGFloat = isEnabled || spinner.isAnimating ? 1 : 0.38
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeColor = Self.accent.withAlphaComponent(opacity).cgColor
        disc.fillColor = Self.accent.withAlphaComponent(isHighlighted ? 0.66 : opacity).cgColor
        disc.isHidden = spinner.isAnimating
        CATransaction.commit()
    }
}

struct CameraView: View {
    var body: some View {
        CameraControllerView()
            .background(Color(uiColor: CameraViewController.backgroundColor).ignoresSafeArea())
            .preferredColorScheme(.dark)
    }
}

private struct CameraControllerView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> CameraViewController {
        CameraViewController()
    }

    func updateUIViewController(_ viewController: CameraViewController, context: Context) {}
}

struct CameraView_Previews: PreviewProvider {
    static var previews: some View {
        CameraView()
    }
}
