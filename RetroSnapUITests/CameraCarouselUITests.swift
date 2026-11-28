//
//  CameraCarouselUITests.swift
//  RetroSnapUITests
//
//  カメラ切替カルーセルが**ライブプレビューに効いている**ことを画面から確かめる。
//  現像そのものは FilmRendererTests が見ているので、ここが見るのは配線:
//  「チップを押した ＝ その場でプレビューの絵が変わった」。
//
//  - チップの識別子は `camera.chip.<slug>`。カタログの slug がそのまま出るので、
//    カメラを足しても このファイルに名前を書き足す必要はない。
//  - `RETROSNAP_SCREENSHOT_DIR` を渡すと、カメラごとのスクリーンショットを書き出す
//    （リリース用ではなく、切替の効きを目視で確認するため）。
//

import XCTest

final class CameraCarouselUITests: XCTestCase {

    private let chipPrefix = "camera.chip."

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
    }

    func testTappingACameraChangesTheLivePreviewImmediately() throws {
        let app = XCUIApplication()
        app.launch()
        dismissTrackingPromptIfPresent()

        let chips = cameraChips(in: app)
        XCTAssertEqual(chips.count, 8, "カルーセルに既存の8カメラが並んでいない")

        let screenshotDirectory = ProcessInfo.processInfo.environment["RETROSNAP_SCREENSHOT_DIR"]
        let preview = cameraElement("camera.preview", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        var previousPreview: Data?

        for chip in chips {
            chip.tap()
            XCTAssertTrue(chip.isSelected)

            let slug = chip.identifier.replacingOccurrences(of: chipPrefix, with: "")
            if let previousPreview {
                let change = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    preview.screenshot().pngRepresentation != previousPreview
                }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [change], timeout: 5), .completed, "\(slug): プレビューが変わらない")
            }
            previousPreview = preview.screenshot().pngRepresentation
            let shot = XCUIScreen.main.screenshot()

            add(attachment(named: slug, shot: shot))
            if let screenshotDirectory {
                let url = URL(fileURLWithPath: screenshotDirectory)
                    .appendingPathComponent("camera-\(slug).png")
                try shot.pngRepresentation.write(to: url)
            }
        }
    }

    func testPortraitCaptureIgnoresDoubleTapAndResumesAfterReview() throws {
        let app = launchCamera()
        let shutter = app.buttons["camera.shutter"]
        let preview = cameraElement("camera.preview", in: app)
        let review = cameraElement("camera.review", in: app)
        let close = app.buttons["camera.close"]
        let earlierPhotos = openPhotoList(in: app)

        let navigationBar = app.navigationBars["Photos"]
        let dragStart = navigationBar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let dragEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        dragStart.press(forDuration: 0.05, thenDragTo: dragEnd)
        XCTAssertTrue(navigationBar.waitForNonExistence(timeout: 5))
        waitForShutter(shutter)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))

        assertControlsFit(in: app)
        assertAspectRatio(3.0 / 4.0, for: preview)
        add(attachment(named: "camera-portrait", shot: XCUIScreen.main.screenshot()))
        shutter.doubleTap()
        waitForSavedReview(review, in: app)
        XCTAssertTrue(close.isHittable)
        XCTAssertFalse(shutter.isHittable)
        assertAspectRatio(3.0 / 4.0, for: review)
        add(attachment(named: "camera-portrait-review", shot: XCUIScreen.main.screenshot()))

        close.tap()
        waitForShutter(shutter)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        shutter.tap()
        waitForSavedReview(review, in: app)
        close.tap()

        let laterPhotos = openPhotoList(in: app)
        if let previousLatest = earlierPhotos.first {
            XCTAssertEqual(laterPhotos.firstIndex(of: previousLatest), 2)
        } else {
            XCTAssertEqual(laterPhotos.count, 2)
        }

        let latestPhoto = app.buttons[try XCTUnwrap(laterPhotos.first)]
        add(attachment(named: "camera-photo-list", shot: XCUIScreen.main.screenshot()))
        latestPhoto.tap()
        let share = app.buttons["photos.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        XCTAssertTrue(share.isEnabled)
        share.tap()
        let activityList = cameraElement("ActivityListView", in: app)
        XCTAssertTrue(activityList.waitForExistence(timeout: 5))
        add(attachment(named: "camera-photo-share", shot: XCUIScreen.main.screenshot()))
    }

    func testLandscapeCameraKeepsControlsReachableAndShowsAReview() {
        let app = launchCamera()
        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.frame.width > app.frame.height
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 8), .completed)

        let preview = cameraElement("camera.preview", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        assertControlsFit(in: app)
        assertAspectRatio(4.0 / 3.0, for: preview)
        add(attachment(named: "camera-landscape", shot: XCUIScreen.main.screenshot()))

        app.buttons["camera.shutter"].tap()
        let review = cameraElement("camera.review", in: app)
        waitForSavedReview(review, in: app)
        XCTAssertTrue(app.buttons["camera.close"].isHittable)
        assertAspectRatio(4.0 / 3.0, for: review)
        add(attachment(named: "camera-landscape-review", shot: XCUIScreen.main.screenshot()))
    }

    // MARK: - 補助

    private func launchCamera() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-ui-testing-skip-photo-library"]
        app.launch()
        dismissTrackingPromptIfPresent()
        waitForShutter(app.buttons["camera.shutter"])
        return app
    }

    private func waitForShutter(_ shutter: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"), object: shutter)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed, file: file, line: line)
    }

    private func assertControlsFit(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let identifiers = ["camera.settings", "camera.photos", "camera.shutter"]
        let controls = identifiers.map { app.buttons[$0] }
        for control in controls {
            XCTAssertTrue(control.isHittable, control.identifier, file: file, line: line)
            XCTAssertGreaterThanOrEqual(control.frame.width, 44, control.identifier, file: file, line: line)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, control.identifier, file: file, line: line)
            XCTAssertTrue(app.frame.contains(control.frame), control.identifier, file: file, line: line)
        }
        XCTAssertFalse(controls[0].frame.intersects(controls[1].frame), file: file, line: line)
        XCTAssertFalse(controls[0].frame.intersects(controls[2].frame), file: file, line: line)
        XCTAssertFalse(controls[1].frame.intersects(controls[2].frame), file: file, line: line)
    }

    private func openPhotoList(in app: XCUIApplication) -> [String] {
        app.buttons["camera.photos"].tap()
        XCTAssertTrue(app.navigationBars["Photos"].waitForExistence(timeout: 5))
        let thumbnail = NSPredicate(format: "identifier BEGINSWITH %@", "photos.thumbnail.")
        return app.buttons.matching(thumbnail).allElementsBoundByIndex.map(\.identifier)
    }

    private func waitForSavedReview(_ review: XCUIElement, in app: XCUIApplication) {
        let saved = app.alerts.containing(.staticText, identifier: "Saved in RetroSnap").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        XCTAssertTrue(saved.waitForNonExistence(timeout: 8))
        XCTAssertTrue(review.waitForExistence(timeout: 5))
    }

    private func cameraElement(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func assertAspectRatio(_ expected: CGFloat, for element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let ratioMatches = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = element.frame
            return frame.height > 0 && abs(frame.width / frame.height - expected) < 0.025
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ratioMatches], timeout: 5), .completed, element.identifier, file: file, line: line)
    }

    private func cameraChips(in app: XCUIApplication) -> [XCUIElement] {
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@", chipPrefix)
        let query = app.buttons.matching(predicate)
        XCTAssertTrue(query.firstMatch.waitForExistence(timeout: 10), "カルーセルが出てこない")
        return query.allElementsBoundByIndex
    }

    /// 起動直後に出る ATT のダイアログを閉じる。既に答え済みなら何もしない。
    private func dismissTrackingPromptIfPresent() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: 5) else { return }

        // 「許可」ではない方（＝トラッキングを許可しない）を押す。文言はロケールで変わるので位置で選ぶ。
        let buttons = alert.buttons
        guard buttons.count > 0 else { return }
        buttons.element(boundBy: 0).tap()
    }

    private func attachment(named name: String, shot: XCUIScreenshot) -> XCTAttachment {
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        return attachment
    }
}
