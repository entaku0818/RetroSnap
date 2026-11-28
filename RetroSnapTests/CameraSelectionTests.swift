//
//  CameraSelectionTests.swift
//  RetroSnapTests
//
//  カメラ切替カルーセルの土台になる選択状態の保証。
//  - ラインナップが CameraCatalog 由来であること（UI 側にカメラを書き足させない）
//  - 選択が壊れた状態にならないこと
//

import AVFoundation
import CoreImage
import UIKit
import XCTest
@testable import RetroSnap

final class CameraSelectionTests: XCTestCase {

    func testHeiseiDigitalCanBeSelectedAndSavedWithoutPurchase() throws {
        let spec = try XCTUnwrap(CameraCatalog.camera(for: CameraID("heiseidigital")))
        let selection = CameraSelection()
        selection.selected = spec
        XCTAssertEqual(selection.selected, .heiseiDigital)
        XCTAssertFalse(spec.isPurchasable)
        let entitlements = StaticCameraEntitlements()
        XCTAssertEqual(CaptureGate.disposition(for: selection.selected, entitlements: entitlements), .save)
        XCTAssertEqual(Set(entitlements.lockedCameras().map(\.id)),
                       Set([CameraSpec.nightNeon.id, CameraSpec.toyPlastic.id,
                            CameraSpec.dateStamp98.id, CameraSpec.monoFilm.id, CameraSpec.pastelFilm.id]))
        let repository = PhotoRepository(inMemory: true)
        repository.insert(name: "heisei", path: URL(fileURLWithPath: "/tmp/heisei.png"), cameraID: spec.id)
        XCTAssertEqual(repository.fetchAllPhotos().first?.cameraID, spec.id)
        XCTAssertEqual(CameraCatalog.camera(forSlug: spec.id.rawValue), spec)
    }

    func testDefaultLineupComesFromTheCatalog() {
        let selection = CameraSelection()

        // UI に台数・並び順を持たせない。カタログの並びがそのままカルーセルの並びになる
        XCTAssertEqual(selection.cameras, CameraCatalog.all)
        XCTAssertEqual(selection.selected, CameraCatalog.default)
    }

    func testSelectionChangesToAnyCameraInTheLineup() {
        let selection = CameraSelection()

        for spec in CameraCatalog.all {
            selection.selected = spec
            XCTAssertEqual(selection.selected.id, spec.id)
        }
    }

    func testSelectedCameraOutsideTheLineupFallsBack() {
        // カタログから外したカメラを選択状態で渡されても、切替不能にならないこと
        let lineup = Array(CameraCatalog.all.dropFirst())
        let selection = CameraSelection(cameras: lineup, selected: CameraCatalog.all[0])

        XCTAssertEqual(selection.selected, lineup.first)
    }

    func testSelectedCameraInsideTheLineupIsKept() {
        let selection = CameraSelection(cameras: CameraCatalog.all, selected: .nightNeon)

        XCTAssertEqual(selection.selected, .nightNeon)
    }

    func testEverySelectableCameraIsRenderable() throws {
        // カルーセルに出る = ライブプレビューでも撮影でも現像を通る、ということ
        let renderer = FilmRenderer()
        let selection = CameraSelection()
        let source = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }

        for spec in selection.cameras {
            XCTAssertNotNil(renderer.render(source, with: spec), "\(spec.id.rawValue) が現像できない")
        }
    }

    // MARK: - ライブプレビュー

    func testDevelopProducesAnImageForEveryCamera() throws {
        let renderer = FilmRenderer()
        let source = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 60, height: 80))

        for spec in CameraCatalog.all {
            let developed = try XCTUnwrap(renderer.develop(source, with: spec), "\(spec.id.rawValue)")
            // プレビューでも撮影と同じ画角を保つ（ステージが extent を広げたままにしない）
            XCTAssertEqual(developed.extent, source.extent)
            XCTAssertNotNil(renderer.rasterize(developed))
        }
    }

    func testDevelopMatchesTheDevelopedStillForTheSameCamera() throws {
        // プレビュー（CIImage 経路）と撮影後の1枚（UIImage 経路）が同じステージ列を通ること。
        // ここがずれると「選んだときに見えた写り」と「保存された写り」が食い違う。
        let renderer = FilmRenderer()
        let date = Date(timeIntervalSince1970: 902_000_000)
        let size = CGSize(width: 60, height: 80)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let still = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.8, green: 0.4, blue: 0.2, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let cgSource = try XCTUnwrap(still.normalizedUp().cgImage)

        for spec in CameraCatalog.all {
            let viaStill = try XCTUnwrap(renderer.render(still, with: spec, capturedAt: date))
            let developed = try XCTUnwrap(
                renderer.develop(CIImage(cgImage: cgSource), with: spec, capturedAt: date)
            )
            let viaPreview = UIImage(cgImage: try XCTUnwrap(renderer.rasterize(developed)))

            XCTAssertEqual(
                viaStill.pngData(),
                viaPreview.pngData(),
                "\(spec.id.rawValue): プレビューと保存で現像結果が違う"
            )
        }
    }

    func testDevelopRejectsAnEmptyImage() {
        XCTAssertNil(FilmRenderer().develop(CIImage.empty(), with: CameraCatalog.default))
    }
}

final class CameraCaptureSettingsTests: XCTestCase {

    func testUsesAnExactSupportedDimensionNearTwelveMegapixels() throws {
        let supported = [
            CMVideoDimensions(width: 8064, height: 6048),
            CMVideoDimensions(width: 4032, height: 3024),
            CMVideoDimensions(width: 1920, height: 1440),
            CMVideoDimensions(width: 5712, height: 4284),
        ]

        let dimensions = try XCTUnwrap(CameraPhotoQuality.preferredDimensions(from: supported))

        XCTAssertEqual(dimensions.width, 4032)
        XCTAssertEqual(dimensions.height, 3024)
    }

    func testUsesTheBestAvailableSizeWhenTwelveMegapixelsIsUnavailable() throws {
        let smaller = [CMVideoDimensions(width: 1920, height: 1440), CMVideoDimensions(width: 3200, height: 2400)]
        let larger = [CMVideoDimensions(width: 8064, height: 6048), CMVideoDimensions(width: 5712, height: 4284)]

        let largestUnderBudget = try XCTUnwrap(CameraPhotoQuality.preferredDimensions(from: smaller))
        let leastOverBudget = try XCTUnwrap(CameraPhotoQuality.preferredDimensions(from: larger))

        XCTAssertEqual(largestUnderBudget.width, 3200)
        XCTAssertEqual(largestUnderBudget.height, 2400)
        XCTAssertEqual(leastOverBudget.width, 5712)
        XCTAssertEqual(leastOverBudget.height, 4284)
        XCTAssertNil(CameraPhotoQuality.preferredDimensions(from: []))
        XCTAssertNil(CameraPhotoQuality.preferredDimensions(from: [CMVideoDimensions(width: 0, height: 2000)]))
    }

    func testPhotoSettingsHonorOutputDimensionAndQualityLimits() {
        let limit = CMVideoDimensions(width: 4032, height: 3024)
        let settings = CameraPhotoQuality.makeSettings(dimensions: limit, maximumPriority: .quality)

        XCTAssertEqual(settings.maxPhotoDimensions.width, limit.width)
        XCTAssertEqual(settings.maxPhotoDimensions.height, limit.height)
        XCTAssertEqual(settings.photoQualityPrioritization, .quality)

        let fallback = CameraPhotoQuality.makeSettings(dimensions: nil, maximumPriority: .speed)
        let defaults = AVCapturePhotoSettings()
        XCTAssertEqual(fallback.maxPhotoDimensions.width, defaults.maxPhotoDimensions.width)
        XCTAssertEqual(fallback.maxPhotoDimensions.height, defaults.maxPhotoDimensions.height)
        XCTAssertEqual(fallback.photoQualityPrioritization, .speed)
        XCTAssertEqual(
            CameraPhotoQuality.makeSettings(dimensions: nil, maximumPriority: .balanced).photoQualityPrioritization,
            .balanced
        )
    }

    func testInterfaceOrientationMapsToModernRotationAndLegacyVideoOrientation() throws {
        let expectations: [(UIInterfaceOrientation, CGFloat, AVCaptureVideoOrientation)] = [
            (.portrait, 90, .portrait),
            (.portraitUpsideDown, 270, .portraitUpsideDown),
            (.landscapeLeft, 180, .landscapeLeft),
            (.landscapeRight, 0, .landscapeRight),
        ]

        for (interfaceOrientation, angle, legacyOrientation) in expectations {
            let orientation = try XCTUnwrap(CameraOrientation(interfaceOrientation: interfaceOrientation))
            XCTAssertEqual(orientation.rotationAngle, angle)
            XCTAssertEqual(orientation.legacyVideoOrientation, legacyOrientation)
        }
        XCTAssertNil(CameraOrientation(interfaceOrientation: .unknown))
    }

    func testPreviewCroppingPreservesCompositionInBothOrientations() {
        let photo = CMVideoDimensions(width: 4032, height: 3024)
        let portraitRatio = CameraFraming.photoAspectRatio(dimensions: photo, orientation: .portrait)
        let landscapeRatio = CameraFraming.photoAspectRatio(dimensions: photo, orientation: .landscapeLeft)
        let portraitVideo = CGRect(x: 10, y: 20, width: 1080, height: 1920)
        let landscapeVideo = CGRect(x: -20, y: 10, width: 1920, height: 1080)

        XCTAssertEqual(portraitRatio, 3.0 / 4.0, accuracy: 0.0001)
        XCTAssertEqual(landscapeRatio, 4.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(
            CameraFraming.centerCrop(in: portraitVideo, aspectRatio: portraitRatio),
            CGRect(x: 10, y: 260, width: 1080, height: 1440)
        )
        XCTAssertEqual(
            CameraFraming.centerCrop(in: landscapeVideo, aspectRatio: landscapeRatio),
            CGRect(x: 220, y: 10, width: 1440, height: 1080)
        )
        XCTAssertEqual(CameraFraming.centerCrop(in: portraitVideo, aspectRatio: 0), portraitVideo)
    }
}

final class CameraShutterTests: XCTestCase {

    func testShutterKeepsTheFirstCameraDateAndOrientationUntilCompletion() throws {
        var shutter = CameraShutter()
        let selection = CameraSelection(selected: .dateStamp98)
        let firstDate = Date(timeIntervalSince1970: 1_795_800_000)
        let first = CameraCaptureRequest(camera: selection.selected, date: firstDate, orientation: .landscapeLeft)

        XCTAssertTrue(shutter.begin(first))
        selection.selected = .plain70
        let next = CameraCaptureRequest(
            camera: selection.selected,
            date: firstDate.addingTimeInterval(24 * 60 * 60),
            orientation: .portrait
        )
        XCTAssertFalse(shutter.begin(next))

        let completed = try XCTUnwrap(shutter.finish())
        XCTAssertEqual(completed.camera, .dateStamp98)
        XCTAssertEqual(completed.date, firstDate)
        XCTAssertEqual(completed.orientation, .landscapeLeft)
        XCTAssertNil(shutter.finish())
        XCTAssertTrue(shutter.begin(next))
        XCTAssertEqual(shutter.finish()?.camera, .plain70)
    }
}

final class CameraLayoutTests: XCTestCase {
    @MainActor
    func testCompactPortraitKeepsControlsInsideCameraBounds() async throws {
        let controller = CameraViewController()
        let camera = try XCTUnwrap(controller.view)
        camera.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        camera.setNeedsLayout()
        camera.layoutIfNeeded()

        let identifiers = ["camera.settings", "camera.shutter", "camera.photos"]
        let frames = try identifiers.map { id in
            let control = try XCTUnwrap(descendant(in: camera, identifier: id), id)
            let frame = control.convert(control.bounds, to: camera)
            XCTAssertTrue(camera.bounds.contains(frame), id)
            XCTAssertGreaterThanOrEqual(frame.width, 44, id)
            XCTAssertGreaterThanOrEqual(frame.height, 44, id)
            return frame
        }
        XCTAssertLessThanOrEqual(frames[0].maxX, frames[1].minX)
        XCTAssertLessThanOrEqual(frames[1].maxX, frames[2].minX)

        let preview = try XCTUnwrap(descendant(in: camera, identifier: "camera.preview"))
        XCTAssertGreaterThan(preview.bounds.height, 0)
        XCTAssertEqual(preview.bounds.width, preview.bounds.height * 0.75, accuracy: 0.5)
    }

    @MainActor
    private func descendant(in view: UIView, identifier: String) -> UIView? {
        if view.accessibilityIdentifier == identifier { return view }
        return view.subviews.lazy.compactMap { self.descendant(in: $0, identifier: identifier) }.first
    }
}
