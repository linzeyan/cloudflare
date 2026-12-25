import XCTest

/// Every screen over the largest account the app can show. Opt-in, driven by
/// docs/scripts/stress-ui.sh, which answers the API from files, injects a main-thread
/// monitor and cuts its log by the marks written here. Asserts only that each screen was
/// reached.
@MainActor
final class StressUITests: XCTestCase {
    private var app: XCUIApplication!
    private var marks: FileHandle?
    private let environment = ProcessInfo.processInfo.environment

    override func setUp() async throws {
        try XCTSkipUnless(environment["STRESS_OUT"] != nil, "Opt-in: run docs/scripts/stress-ui.sh.")
        continueAfterFailure = false
        let path = (environment["STRESS_OUT"] ?? "") + "/marks.tsv"
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
        marks = FileHandle(forWritingAtPath: path)
        try marks?.seekToEnd()
        launch()
    }

    func test1DNS() {
        phase("dns-idle", settle: 20) {}
        phase("zones-scroll") { scroll(4) }
        phase("zones-search") { search("zone-4") }
        endSearch()
        phase("records-open") { app.staticTexts["zone-01.localhost"].firstMatch.tap() }
        XCTAssertTrue(app.staticTexts["host-001.zone-01.localhost"].firstMatch.waitForExistence(timeout: 20))
        phase("records-scroll") { scroll(6) }
        phase("records-search") { search("host-05") }
        phase("record-edit") {
            app.staticTexts["host-050.zone-01.localhost"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Edit record"].waitForExistence(timeout: 10))
            app.buttons["Save"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Edit record"].waitForNonExistence(timeout: 20))
        }
        endSearch()
        app.navigationBars.buttons.firstMatch.tap()
        phase("records-reopen") {
            for _ in 0..<10 {
                app.staticTexts["zone-02.localhost"].firstMatch.tap()
                XCTAssertTrue(app.staticTexts["host-001.zone-02.localhost"].firstMatch.waitForExistence(timeout: 20))
                app.navigationBars.buttons.firstMatch.tap()
            }
        }
        phase("dns-idle-after", settle: 20) {}
    }

    func test2Network() {
        phase("network-open", settle: 5) { tab("Network") }
        let names = app.staticTexts["Names"].firstMatch
        XCTAssertTrue(names.waitForExistence(timeout: 30))
        phase("chooser-open") { names.tap() }
        XCTAssertTrue(app.navigationBars["Choose names"].waitForExistence(timeout: 20))
        phase("chooser-scroll") { scroll(6) }
        phase("chooser-pick") {
            for index in 1...5 { app.staticTexts["host-001.zone-0\(index).localhost"].firstMatch.tap() }
        }
        phase("chooser-search") { search("host-09") }
        phase("chooser-close") {
            endSearch()
            app.buttons["Done"].firstMatch.tap()
        }
        phase("lookup") {
            for _ in 0..<10 {
                app.buttons["Look up"].firstMatch.tap()
                XCTAssertTrue(app.buttons["Look up"].firstMatch.waitForExistence(timeout: 30))
            }
        }
        phase("network-idle", settle: 20) {}
    }

    func test3ComputeAndAnalytics() {
        phase("compute-open", settle: 3) { tab("Compute") }
        XCTAssertTrue(app.staticTexts["worker-000"].firstMatch.waitForExistence(timeout: 20))
        phase("compute-scroll") { scroll(6) }
        phase("traffic-open", settle: 3) { tab("Analytics") }
        XCTAssertTrue(app.staticTexts["Requests per day"].firstMatch.waitForExistence(timeout: 20))
        phase("traffic-30") {
            for _ in 0..<5 {
                app.buttons["30 days"].firstMatch.tap()
                sleep(1)
                app.buttons["7 days"].firstMatch.tap()
                sleep(1)
            }
            app.buttons["30 days"].firstMatch.tap()
        }
        phase("web-open", settle: 4) { app.buttons["Web Analytics"].firstMatch.tap() }
        XCTAssertTrue(app.staticTexts["Page views per day"].firstMatch.waitForExistence(timeout: 30))
        phase("web-scroll") { scroll(3) }
        phase("web-site") {
            for index in 0..<4 {
                let picker = app.buttons.matching(NSPredicate(
                    format: index == 0 ? "label CONTAINS 'All sites'" : "label CONTAINS 'site-'")).firstMatch
                picker.tap()
                let site = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'site-'")).element(boundBy: index + 2)
                XCTAssertTrue(site.waitForExistence(timeout: 20))
                site.tap()
                sleep(1)
            }
        }
        phase("web-range") {
            for _ in 0..<5 {
                app.buttons["7 days"].firstMatch.tap()
                sleep(1)
                app.buttons["30 days"].firstMatch.tap()
                sleep(1)
            }
        }
        phase("web-idle", settle: 20) {}
        phase("settings") { tab("Settings") }
        phase("tabs") {
            for _ in 0..<4 { for name in ["DNS", "Network", "Compute", "Analytics", "Settings"] { tab(name) } }
        }
        phase("tabs-idle", settle: 20) {}
    }

    /// The 30-day answer arrives after the user is back on 7 days. Showing it would put a
    /// month of traffic under a "7 days" label.
    func test4LateAnswer() {
        launch(slow: "httpRequests1dGroups.*\"limit\":30|\"limit\":30.*httpRequests1dGroups\t4000")
        tab("Analytics")
        XCTAssertTrue(app.staticTexts["Requests per day"].firstMatch.waitForExistence(timeout: 20))
        let week = metric()
        app.buttons["30 days"].firstMatch.tap()
        app.buttons["7 days"].firstMatch.tap()
        sleep(6)
        XCTAssertEqual(metric(), week)
        app.buttons["30 days"].firstMatch.tap()
        sleep(6)
        XCTAssertNotEqual(metric(), week, "the 30-day answer never arrived, so this proves nothing")
    }

    /// Past the first page of each list: the 51st domain and the 101st record used to be
    /// missing, from search too.
    func test5PastTheFirstPage() {
        search("zone-129")
        app.staticTexts["zone-129.localhost"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["host-001.zone-129.localhost"].firstMatch.waitForExistence(timeout: 20))
        search("host-249")
        XCTAssertTrue(app.staticTexts["host-249.zone-129.localhost"].firstMatch.waitForExistence(timeout: 20))
        endSearch()
        tab("Network")
        let names = app.staticTexts["Names"].firstMatch
        XCTAssertTrue(names.waitForExistence(timeout: 30))
        names.tap()
        XCTAssertTrue(app.navigationBars["Choose names"].waitForExistence(timeout: 20))
        search("host-249")
        XCTAssertTrue(app.staticTexts["host-249.zone-129.localhost"].firstMatch.waitForExistence(timeout: 20))
        endSearch()
        app.buttons["Done"].firstMatch.tap()
        tab("Compute")
        XCTAssertTrue(app.staticTexts["worker-000"].firstMatch.waitForExistence(timeout: 20))
        let lastProject = app.staticTexts["project-099"].firstMatch
        for _ in 0..<80 where !lastProject.exists { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(lastProject.exists)
    }

    // MARK: - Driving

    /// The "Data served" card's value.
    private func metric() -> String {
        app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' TB' OR label ENDSWITH ' GB'")).firstMatch.label
    }

    private func tab(_ name: String) {
        app.tabBars.buttons[name].tap()
        sleep(1)
    }

    private func scroll(_ times: Int) {
        for _ in 0..<times { app.swipeUp(velocity: .fast) }
        for _ in 0..<times { app.swipeDown(velocity: .fast) }
    }

    private func search(_ text: String) {
        let field = app.searchFields.firstMatch
        // Scrolling hides the field; pulling the list down brings it back.
        if !field.waitForExistence(timeout: 2) { app.swipeDown() }
        XCTAssertTrue(field.waitForExistence(timeout: 5), app.debugDescription)
        field.tap()
        field.typeText(text)
    }

    /// iOS 26 replaced the search field's "Cancel" with an unlabelled-looking close button.
    private func endSearch() {
        let close = app.buttons.matching(NSPredicate(format: "label IN {'Cancel', 'Close', 'close'}")).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.buttons.debugDescription)
        close.tap()
        sleep(1)
    }

    private func launch(slow: String? = nil) {
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let output = environment["STRESS_OUT"] ?? ""
        app.launchEnvironment = [
            "DYLD_INSERT_LIBRARIES": (environment["STRESS_DYLIB"] ?? "") + ":" + (environment["STRESS_STUB"] ?? ""),
            "STALLMON_OUT": output + "/stallmon.tsv",
            "STALLMON_APP": "CloudflareMobile",
            "STUB_DIR": environment["STUB_DIR"] ?? "",
            "STUB_LOG": output + "/requests.tsv",
        ]
        app.launchEnvironment["STUB_SLOW"] = slow
        phase("launch", settle: 3) { app.launch() }
        if app.buttons["Connect"].firstMatch.waitForExistence(timeout: 5) {
            app.buttons["Show token"].firstMatch.tap()
            let field = app.textFields.firstMatch
            field.tap()
            field.typeText("stress-token")
            phase("sign-in", settle: 3) { app.buttons["Connect"].firstMatch.tap() }
        }
        XCTAssertTrue(app.tabBars.buttons["DNS"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["zone-01.localhost"].firstMatch.waitForExistence(timeout: 20))
    }

    private func phase(_ name: String, settle: UInt32 = 2, _ body: () -> Void) {
        mark(name, "begin")
        body()
        sleep(settle)
        mark(name, "end")
    }

    private func mark(_ name: String, _ edge: String) {
        marks?.write(Data("\(Date().timeIntervalSince1970)\t\(name)\t\(edge)\n".utf8))
    }
}
