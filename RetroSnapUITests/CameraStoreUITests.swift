//
//  CameraStoreUITests.swift
//  RetroSnapUITests
//
//  単品カメラ課金の要になる2点を、画面から確かめる。
//
//  1. 未購入カメラでも**ライブプレビューは効く**。塞がるのは保存だけ
//  2. シミュレータで購入すると、そのカメラで撮った1枚が保存まで通る
//
//  課金の中身は RevenueCat なので、価格が出るかどうかは API キーと
//  ダッシュボードの設定に依存する。1 はキー無しでも確かめられる（ゲートはアプリ内の判断）。
//  2 は価格が出ない環境では飛ばす。
//
//  `RETROSNAP_SCREENSHOT_DIR` を渡すと各段のスクリーンショットを書き出す。
//

import XCTest

final class CameraStoreUITests: XCTestCase {

    /// 有料カメラ1台。slug は CameraCatalog と揃える（product ID は slug から機械的に決まる）。
    private let paidCameraSlug = "nightneon"

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testHeiseiDigitalSavesWithoutOpeningStore() throws {
        let app = launchApp(arguments: ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"])
        let chip = app.buttons["camera.chip.heiseidigital"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        chip.tap()
        record(XCUIScreen.main.screenshot(), as: "heisei-preview")
        app.buttons["camera.shutter"].tap()
        XCTAssertTrue(app.alerts.staticTexts["Saved in RetroSnap"].waitForExistence(timeout: 15))
        XCTAssertFalse(element("store.row.nightneon", in: app).exists)
        XCTAssertFalse(element("camera.lockedNotice", in: app).exists)
        record(XCUIScreen.main.screenshot(), as: "heisei-saved")
    }

    func testMonochromeFilmPreviewsButRequiresPurchaseToSave() throws {
        try assertPaidCameraPreviewsButRequiresPurchase("monofilm")
    }

    func testPastelFilmPreviewsButRequiresPurchaseToSave() throws {
        try assertPaidCameraPreviewsButRequiresPurchase("pastelfilm")
    }

    private func assertPaidCameraPreviewsButRequiresPurchase(_ slug: String) throws {
        let app = launchApp()
        selectCamera(slug, in: app)
        record(XCUIScreen.main.screenshot(), as: "\(slug)-preview")
        app.buttons["camera.shutter"].tap()
        revealStoreRow(slug, in: app)
        app.buttons["store.close"].tap()
        XCTAssertTrue(element("camera.lockedNotice", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    // MARK: - 未購入: プレビューは効く / 保存は止まる

    func testUnpurchasedCameraPreviewsButBlocksSaving() throws {
        let app = launchApp()

        let beforeSelection = XCUIScreen.main.screenshot().pngRepresentation
        selectPaidCamera(in: app)

        // 1. プレビューが変わる = 未購入でも写りが分かる
        let afterSelection = XCUIScreen.main.screenshot()
        XCTAssertNotEqual(
            beforeSelection,
            afterSelection.pngRepresentation,
            "未購入カメラを選んでもプレビューが変わらない（プレビューを塞いではいけない）"
        )
        record(afterSelection, as: "locked-preview")

        // 2. シャッターを切ると購入を求められる（＝保存されずにカメラストアが出る）
        app.buttons["camera.shutter"].tap()

        // 型で引かないこと。価格が出ない環境では行の中の Button が消え、
        // 行の要素型が Button から変わるため `app.buttons[...]` では当たらない。
        revealStoreRow(paidCameraSlug, in: app)
        record(XCUIScreen.main.screenshot(), as: "locked-store")

        // 3. 買わずに閉じたら、保存できていないことが画面に残る
        app.buttons["store.close"].tap()
        let notice = element("camera.lockedNotice", in: app)
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "保存されなかったことが画面に出ていない")
        record(XCUIScreen.main.screenshot(), as: "locked-notice")

        // 「保存しました」は出ていない = 保存されていない
        XCTAssertFalse(app.alerts.element.exists, "未購入なのに保存された")
    }

    // MARK: - 購入すると保存まで通る

    func testPurchasingLetsTheShotBeSaved() throws {
        let app = launchApp()
        selectPaidCamera(in: app)

        app.buttons["camera.shutter"].tap()

        revealStoreRow(paidCameraSlug, in: app)
        let buyButton = app.buttons["store.buy.\(paidCameraSlug)"]
        // RevenueCat の API キーが未設定、または商品が未登録だと価格が出ない。
        // 実装ではなく設定の問題なので、ここでは飛ばす。
        try XCTSkipUnless(
            buyButton.waitForExistence(timeout: 30),
            "価格が出ない環境（RevenueCat の API キー未設定、または商品未登録）"
        )
        record(XCUIScreen.main.screenshot(), as: "purchase-before")

        buyButton.tap()

        // 購入が通ると行が「購入済み」に変わる
        let owned = app.staticTexts["store.owned"]
        let ownedAppeared = owned.waitForExistence(timeout: 15)
            || app.buttons["store.buy.\(paidCameraSlug)"].waitForNonExistence(timeout: 15)
        XCTAssertTrue(ownedAppeared, "購入しても表示が変わらない")
        record(XCUIScreen.main.screenshot(), as: "purchase-done")

        // 閉じると、保留していた1枚がそのまま保存される
        app.buttons["store.close"].tap()

        let savedAlert = app.alerts.element
        XCTAssertTrue(savedAlert.waitForExistence(timeout: 10), "購入後も保存されない")
        record(XCUIScreen.main.screenshot(), as: "purchase-saved")

        // 保存されなかったときの掲示が消えていること（＝保存に進んだ）
        XCTAssertFalse(element("camera.lockedNotice", in: app).exists)
    }

    // MARK: - 補助

    func testPhotoIconCreatorShowsGuideAndDisablesSaveUntilPhotoSelected() {
        let app = launchApp(arguments: ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"])
        XCTAssertTrue(app.buttons["camera.settings"].waitForExistence(timeout: 10))
        app.buttons["camera.settings"].tap()
        app.buttons["settings.photoIcon"].tap()
        XCTAssertTrue(app.buttons["icon.choose"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["icon.save"].isEnabled)
        app.swipeUp()
        app.buttons["icon.guide"].tap()
        XCTAssertTrue(app.staticTexts["2. Add the “Open App” action, then choose RetroSnap as the app."].waitForExistence(timeout: 5))
        record(XCUIScreen.main.screenshot(), as: "photo-icon-guide")
    }

    /// Seed Photos with `xcrun simctl addmedia <device> <photo>` before running.
    func testPhotoIconSelectAdjustAndSave() throws {
        let app = launchApp(arguments: ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"])
        XCTAssertTrue(app.buttons["camera.settings"].waitForExistence(timeout: 10))
        app.buttons["camera.settings"].tap()
        app.buttons["settings.photoIcon"].tap()
        app.buttons["icon.choose"].tap()
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).firstMatch
        guard photo.waitForExistence(timeout: 10) else {
            throw XCTSkip("Seed the simulator photo library with simctl addmedia before running this integration test.")
        }
        photo.tap()
        XCTAssertTrue(app.sliders["Zoom"].waitForExistence(timeout: 10))
        app.sliders["Zoom"].adjust(toNormalizedSliderPosition: 0.4)
        app.sliders["Horizontal Position"].adjust(toNormalizedSliderPosition: 0.7)
        record(XCUIScreen.main.screenshot(), as: "photo-icon-editor")
        app.swipeUp()
        XCTAssertTrue(app.buttons["icon.save"].isEnabled)
        app.buttons["icon.save"].tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = system.alerts.buttons["Allow Photos to Be Added"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.alerts.staticTexts["Your icon is saved to Photos. Open the Home Screen guide to use it with Shortcuts."].waitForExistence(timeout: 10))
        app.alerts.buttons["OK"].tap()
        record(XCUIScreen.main.screenshot(), as: "photo-icon-saved")
    }

    private func launchApp(arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + ["-ui-testing-skip-photo-library"]
        app.launch()
        dismissTrackingPromptIfPresent()
        return app
    }

    private func revealStoreRow(_ slug: String, in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["store.close"].waitForExistence(timeout: 15))
        let row = element("store.row.\(slug)", in: app)
        let buyButton = app.buttons["store.buy.\(slug)"]
        // 商品取得で行のアクセシビリティ構造が変わる場合は購入ボタンでも確認する。
        // 小さくスクロールして、目的の商品を一度に通り過ぎないようにする。
        for _ in 0..<10 where !row.exists && !buyButton.exists {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        XCTAssertTrue(row.exists || buyButton.exists, "購入画面に \(slug) が無い")
    }

    private func selectPaidCamera(in app: XCUIApplication) {
        selectCamera(paidCameraSlug, in: app)
    }

    private func selectCamera(_ slug: String, in app: XCUIApplication) {
        let chip = app.buttons["camera.chip.\(slug)"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "カルーセルに \(slug) が無い")
        let carousel = app.scrollViews.containing(.button, identifier: chip.identifier).firstMatch
        for _ in 0..<12 where !app.frame.contains(chip.frame) {
            let targetIsToTheRight = chip.frame.midX > app.frame.midX
            let startX: CGFloat = targetIsToTheRight ? 0.75 : 0.25
            let endX: CGFloat = targetIsToTheRight ? 0.45 : 0.55
            let start = carousel.coordinate(withNormalizedOffset: CGVector(dx: startX, dy: 0.5))
            let end = carousel.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        XCTAssertTrue(app.frame.contains(chip.frame), "スクロールしても有料カメラを選択できない")
        chip.tap()
    }

    /// 識別子だけで引く。要素の型は画面の状態で変わるので当てにしない。
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func dismissTrackingPromptIfPresent() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: 5), alert.buttons.count > 0 else { return }
        alert.buttons.element(boundBy: 0).tap()
    }

    private func record(_ shot: XCUIScreenshot, as name: String) {
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        guard let directory = ProcessInfo.processInfo.environment["RETROSNAP_SCREENSHOT_DIR"] else { return }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
        try? shot.pngRepresentation.write(to: url)
    }
}

private extension XCUIElement {
    func waitForNonExistence(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !exists { return true }
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "tick")], timeout: 0.3)
        }
        return !exists
    }
}
