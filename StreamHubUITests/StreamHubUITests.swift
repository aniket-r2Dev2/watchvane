import XCTest

final class StreamHubUITests: XCTestCase {
    @MainActor
    func testPrivacyConfirmationAndCancel() {
        let app = XCUIApplication()
        app.launchArguments = ["--offline-ui-tests"]
        app.launch()
        // AppKit exposes a toolbar wrapper and nested button with the same identifier.
        let privacy = app.windows["main"].toolbars.buttons.matching(identifier: "native-privacy").firstMatch
        XCTAssertTrue(privacy.waitForExistence(timeout: 10))
        privacy.click()
        let select = app.buttons["privacy-select-library"]
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        select.click()
        let confirm = app.buttons["privacy-confirm-delete"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.isEnabled)
        let field = app.textFields["privacy-confirmation"]
        field.click()
        field.typeText("delete")
        XCTAssertFalse(confirm.isEnabled)
        field.typeKey("a", modifierFlags: .command)
        field.typeText("DELETE")
        XCTAssertTrue(confirm.isEnabled)
        app.buttons["privacy-cancel-action"].click()
        XCTAssertFalse(confirm.exists)
        select.click()
        XCTAssertFalse(confirm.isEnabled)
        app.buttons["privacy-done"].click()
        XCTAssertTrue(privacy.waitForExistence(timeout: 5))
    }

    @MainActor
    func testLaunchAndUpdatedPlatformCatalogue() {
        let app = XCUIApplication()
        app.launchArguments = ["--offline-ui-tests"]
        app.launch()
        XCTAssertTrue(app.buttons["add-platform"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["JioHotstar"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["YouTube"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["JioCinema"].exists)
        XCTAssertFalse(app.staticTexts["Disney+ Hotstar"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "StreamHub-home"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testCustomPlatformFormRejectsHTTPAndAcceptsHTTPS() {
        let app = XCUIApplication()
        app.launchArguments = ["--offline-ui-tests"]
        app.launch()
        let add = app.buttons["add-platform"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.click()
        let name = app.textFields["platform-name"]
        let url = app.textFields["platform-url"]
        let save = app.buttons["save-platform"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)

        name.click()
        name.typeText("CI Example")
        url.click()
        url.typeText("http://example.com")
        XCTAssertFalse(save.isEnabled)

        url.typeKey("a", modifierFlags: .command)
        url.typeText("https://example.com")
        XCTAssertTrue(save.isEnabled)
        app.buttons["cancel-platform"].click()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertFalse(name.exists)
    }
    @MainActor
    func testHomePaletteBrowserFallbackAndReturn() {
        let app = XCUIApplication()
        app.launchArguments = ["--offline-ui-tests"]
        app.launch()
        let search = app.buttons["home-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.click()
        let field = app.textFields["palette-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        field.typeText("Netflix")
        let netflix = app.buttons["palette-result-5A10D000-0000-4000-8000-000000000002"]
        XCTAssertTrue(netflix.waitForExistence(timeout: 5))
        netflix.click()
        XCTAssertTrue(app.buttons["browser-only-open"].waitForExistence(timeout: 5))
        app.typeKey("0", modifierFlags: .command)
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let recent = app.buttons["recent-platform-5A10D000-0000-4000-8000-000000000002"]
        XCTAssertTrue(recent.waitForExistence(timeout: 8), "Opening Netflix should record it in recent history")
        let clear = app.buttons["clear-recents"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "StreamHub-dashboard"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        clear.click()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: clear)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed)
        XCTAssertFalse(recent.exists)
    }
    @MainActor
    func testPersonalLibraryAddAndMarkWatched() {
        let app = XCUIApplication()
        app.launchArguments = ["--offline-ui-tests"]
        app.launch()
        let library = app.buttons["sidebar-library"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.click()
        let addTitle = app.buttons["library-add"]
        XCTAssertTrue(addTitle.waitForExistence(timeout: 5))
        addTitle.click()
        let title = app.textFields["library-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.click()
        title.typeText("CI Movie")
        let save = app.buttons["library-save"]
        XCTAssertTrue(save.isEnabled)
        save.click()
        XCTAssertTrue(app.staticTexts["CI Movie"].waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "StreamHub-personal-library"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let watched = app.buttons["library-toggle-watched"]
        XCTAssertTrue(watched.waitForExistence(timeout: 5))
        watched.click()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.staticTexts["CI Movie"])
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed)
        let watchedTab = app.buttons["library-tab-watched"]
        XCTAssertTrue(watchedTab.waitForExistence(timeout: 5))
        watchedTab.click()
        XCTAssertTrue(app.staticTexts["CI Movie"].waitForExistence(timeout: 5))
        app.buttons["library-toggle-watched"].click()
        let disappeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.staticTexts["CI Movie"])
        XCTAssertEqual(XCTWaiter.wait(for: [disappeared], timeout: 5), .completed)
        let watchlistTab = app.buttons["library-tab-watchlist"]
        XCTAssertTrue(watchlistTab.waitForExistence(timeout: 5))
        watchlistTab.click()
        XCTAssertTrue(app.staticTexts["CI Movie"].waitForExistence(timeout: 5))
        let historyTab = app.buttons["library-tab-history"]
        XCTAssertTrue(historyTab.waitForExistence(timeout: 5))
        historyTab.click()
        let count = app.staticTexts["library-history-count"]
        let recorded = app.descendants(matching: .any).matching(identifier: "library-history-action-markedWatched").firstMatch
        let reverted = app.descendants(matching: .any).matching(identifier: "library-history-action-markedUnwatched").firstMatch
        let historyScreenshot = XCTAttachment(screenshot: app.screenshot())
        historyScreenshot.name = "StreamHub-library-history"
        historyScreenshot.lifetime = .keepAlways
        add(historyScreenshot)
        XCTAssertTrue(count.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(count.value as? String, "2 activity entries")
        XCTAssertTrue(recorded.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(reverted.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(recorded.value as? String, "Marked watched", recorded.debugDescription)
        XCTAssertEqual(reverted.value as? String, "Marked unwatched", reverted.debugDescription)
    }
    @MainActor
    func testDiscoverySearchAndSaveToLibrary() {
        let app = XCUIApplication()
        app.launchArguments = ["--offline-ui-tests"]
        app.launch()
        let discover = app.buttons["sidebar-discovery"]
        XCTAssertTrue(discover.waitForExistence(timeout: 10))
        discover.click()
        let query = app.textFields["discovery-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.click()
        query.typeText("CI Discovery")
        app.buttons["discovery-search"].click()
        let save = app.buttons["discovery-save-990001"]
        XCTAssertTrue(save.waitForExistence(timeout: 8), app.debugDescription)
        // Exercise the actual preference editor and ranking before saving.
        app.buttons["discovery-preferences"].click()
        let drama = app.checkBoxes["preference-genre-Drama"]
        XCTAssertTrue(drama.waitForExistence(timeout: 5), app.debugDescription)
        if (drama.value as? Int) != 1 && (drama.value as? String) != "1" { drama.click() }
        app.buttons["preference-save"].click()
        let toggle = app.checkBoxes["discovery-recommendations"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
        toggle.click()
        let reason = app.staticTexts["recommendation-reasons-990001"]
        XCTAssertTrue(reason.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue((reason.value as? String ?? reason.label).contains("Genre: Drama"))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "StreamHub-discovery"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        save.click()
        let excluded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [excluded], timeout: 5), .completed)
        app.buttons["sidebar-library"].click()
        XCTAssertTrue(app.staticTexts["CI Discovery Show"].waitForExistence(timeout: 5), app.debugDescription)
    }
    @MainActor
    func testMovieDiscoverySearchAndSave() {
        let app = XCUIApplication()
        app.launchArguments = ["--offline-ui-tests"]
        app.launch()
        let movies = app.buttons["sidebar-movies"]
        XCTAssertTrue(movies.waitForExistence(timeout: 10))
        movies.click()
        let query = app.textFields["movie-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.click()
        query.typeText("CI Movie")
        app.buttons["movie-search"].click()
        let save = app.buttons["movie-save-Q999999999"]
        XCTAssertTrue(save.waitForExistence(timeout: 8), app.debugDescription)
        let title = app.staticTexts["movie-title-Q999999999"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String ?? title.label, "CI Discovery - Movie")
        XCTAssertTrue(app.staticTexts["Test - film"].waitForExistence(timeout: 5), app.debugDescription)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "StreamHub-movie-discovery"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        save.click()
        XCTAssertFalse(save.isEnabled)
        app.buttons["sidebar-library"].click()
        XCTAssertTrue(app.staticTexts["CI Discovery - Movie"].waitForExistence(timeout: 5), app.debugDescription)
    }
}
