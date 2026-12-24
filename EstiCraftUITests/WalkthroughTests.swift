import XCTest

/// Walks through the app the way a person would. Screenshots are kept in the test report.
@MainActor class Walkthrough: XCTestCase {
    let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    func launch(_ arguments: String...) {
        app.launchArguments = ["-inMemory", "-seenNews", "9"] + arguments
        app.launch()
    }

    /// Finds something and brings it on screen first. `along` names a visible cell in the same
    /// strip, for strips that only create what they show.
    func tap(_ id: String, along: String? = nil, timeout: Double = 12, file: StaticString = #filePath, line: UInt = #line) {
        let e = find(id)
        if let along, !e.waitForExistence(timeout: 1.5) {
            let y = find(along).frame.midY / app.frame.height
            for _ in 0..<14 where !e.exists { drag(from: 0.88, to: 0.2, y: y) }
        }
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "\(id) is missing", file: file, line: line)
        for _ in 0..<10 {
            let f = e.frame, w = app.frame
            if f.midY > w.height - 30 { app.swipeUp(velocity: .slow); continue }
            if f.midX > w.width - 14 { drag(from: 0.85, to: 0.35, y: f.midY / w.height) } else if f.midX < 14 { drag(from: 0.15, to: 0.65, y: f.midY / w.height) } else { break }
        }
        e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    func find(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func drag(from: Double, to: Double, y: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: y)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: y)))
    }

    func see(_ id: String, timeout: Double = 12, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(find(id).waitForExistence(timeout: timeout), "\(id) is missing", file: file, line: line)
    }

    func shot(_ name: String, after seconds: Double = 0.9) {
        Thread.sleep(forTimeInterval: seconds)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name; picture.lifetime = .keepAlways; add(picture)
    }
}

final class StartTests: Walkthrough {
    func testOnboardingLeadsToTheStudio() {
        launch()
        tap("start", timeout: 30)
        tap("goal-travel"); tap("goal-video"); shot("start-goals"); tap("continue")
        for i in 0..<5 { see("frame-choice-0"); if i == 0 { shot("start-quiz", after: 2) }; tap("frame-choice-\(i == 0 ? 3 : 0)"); Thread.sleep(forTimeInterval: 0.7) }
        see("taste-title"); shot("start-taste", after: 2)
        tap("open-studio"); see("add-photos"); shot("studio-empty", after: 1.5)
        tap("create"); shot("create"); tap("make-sample")
        see("preview", timeout: 20)
    }

    func testIdeasTemplatesAndSettings() {
        launch("-onboarded", "YES", "-seed", "dunes", "-taste", "nightowl")
        see("frame-1", timeout: 40); tap("tab-ideas"); shot("ideas", after: 4)
        tap("story-tungsten"); shot("look-story", after: 2); tap("close-sheet")
        tap("template-weekend-diary"); shot("template-diary", after: 3); tap("close-sheet")
        tap("tab-studio"); tap("settings"); see("settings-done"); shot("settings"); tap("settings-done")
    }

    func testCopyPasteAndDeleteInTheStudio() {
        launch("-onboarded", "YES", "-seed", "dunes,coast,still,city")
        tap("frame-3", timeout: 40); tap("cell-look-daylight"); Thread.sleep(forTimeInterval: 0.5); tap("close")
        tap("select"); tap("frame-3"); tap("do-copy-edits"); tap("frame-1"); tap("frame-2"); shot("studio-select"); tap("do-paste-edits"); shot("studio-paste", after: 4)
        see("select"); XCTAssertTrue(app.buttons["Photo 1, edited, not saved"].waitForExistence(timeout: 15))
        tap("select"); tap("frame-4"); tap("do-delete"); app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Delete", "do-delete")).firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "frame-4").firstMatch.waitForNonExistence(timeout: 8)); shot("studio-pasted")
    }
}

final class PhotoEditorTests: Walkthrough {
    func testLooksCamerasAndLight() {
        launch("-onboarded", "YES", "-seed", "portrait")
        tap("frame-1", timeout: 40); see("preview"); shot("edit-looks", after: 2.5)
        XCTAssertFalse(app.buttons["undo"].isEnabled)
        tap("cell-look-petal", along: "cell-none"); XCTAssertTrue(app.buttons["undo"].isEnabled); shot("edit-look-on")
        tap("section-cameras"); tap("cell-camera-pocket35"); shot("edit-camera", after: 2)
        tap("section-light"); tap("cell-scene-golden"); shot("edit-light", after: 2.5)
        tap("undo"); tap("undo"); tap("undo"); XCTAssertFalse(app.buttons["undo"].isEnabled); XCTAssertTrue(app.buttons["redo"].isEnabled)
        tap("redo"); tap("close"); see("frame-1"); XCTAssertTrue(app.buttons["Photo 1, edited, not saved"].waitForExistence(timeout: 10))
    }

    func testToolsTextCropAndHeal() {
        launch("-onboarded", "YES", "-seed", "bloom")
        tap("frame-1", timeout: 40); see("preview")
        tap("section-effects"); shot("edit-effects"); tap("tool-borders"); shot("edit-borders", after: 2.5); tap("cell-borders-instant", along: "cell-borders-white"); shot("edit-border-on", after: 1.5); tap("tool-done")
        tap("section-adjust"); tap("tool-brightness"); app.descendants(matching: .any)["ruler"].firstMatch.swipeLeft(); shot("edit-brightness"); tap("tool-done")
        tap("section-text"); tap("add-text"); see("caption-field"); shot("edit-text"); tap("text-font"); shot("edit-fonts"); tap("text-color"); tap("text-done")
        tap("section-crop"); shot("edit-crop"); app.buttons["1:1"].tap(); shot("edit-crop-square")
        tap("section-heal"); app.descendants(matching: .any)["heal"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52)).press(forDuration: 0.05, thenDragTo: app.descendants(matching: .any)["heal"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5)))
        let undo = app.buttons["Remove last repair"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5)); expectation(for: NSPredicate(format: "isEnabled == YES"), evaluatedWith: undo); waitForExpectations(timeout: 20)
        shot("edit-heal", after: 1)
        tap("save"); see("save-photos"); shot("save"); app.swipeDown(velocity: .fast); tap("close"); see("frame-1")
    }

    func testRetouchFindsTheFaceAndProItemsAreNamedAtSave() {
        launch("-onboarded", "YES", "-seed", "portrait")
        tap("frame-1", timeout: 40); see("preview"); tap("section-retouch"); shot("edit-retouch", after: 4)
        tap("section-looks"); tap("cell-look-neon", along: "cell-none"); tap("save"); see("paywall-close"); XCTAssertTrue(app.staticTexts["Neon"].exists); shot("paywall", after: 2)
        tap("save-without"); see("save-photos")
    }
}

final class ProjectTests: Walkthrough {
    func testCollage() {
        launch("-onboarded", "YES", "-demo", "scrapbook")
        see("canvas", timeout: 40); shot("canvas", after: 3)
        app.descendants(matching: .any).matching(identifier: "element-photo").element(boundBy: 0).tap(); see("photo-edit"); shot("canvas-photo"); tap("photo-edit"); tap("cell-look-graphite", along: "cell-none"); shot("canvas-photo-edit", after: 2); tap("recipe-done")
        tap("element-done"); tap("sticker-star", along: "sticker-loop"); see("element-done"); shot("canvas-sticker"); tap("element-delete")
        tap("panel-background"); shot("canvas-background"); tap("panel-slides"); tap("add-slide"); shot("canvas-slides", after: 1.5); tap("panel-shape"); shot("canvas-shape")
        tap("save"); see("save-photos"); app.swipeDown(velocity: .fast); tap("close"); see("frame-1"); shot("studio-collage")
    }

    func testCarouselAndCutout() {
        launch("-onboarded", "YES", "-demo", "gallery-walk")
        see("canvas", timeout: 40); shot("carousel-1", after: 3); app.descendants(matching: .any)["canvas"].firstMatch.swipeLeft(); shot("carousel-2", after: 1.5)
        tap("close"); see("frame-1")
    }

    func testVideo() {
        launch("-onboarded", "YES", "-demo", "day-in-clips")
        see("player", timeout: 60); shot("video", after: 4)
        tap("clip-1"); see("clip-split"); shot("video-clip", after: 1.5); tap("clip-look"); see("cell-look-linen"); shot("video-look", after: 2); tap("cell-look-umber", along: "cell-none"); tap("recipe-done")
        tap("panel-layout"); shot("video-layout"); tap("layout-stack"); shot("video-stack", after: 4); tap("panel-text"); tap("add-text"); shot("video-text", after: 1.5); tap("text-done")
        tap("play"); shot("video-playing", after: 1); tap("save"); see("save-photos"); shot("video-save"); app.swipeDown(velocity: .fast); tap("close"); see("frame-1", timeout: 25); shot("studio-video")
    }
}
