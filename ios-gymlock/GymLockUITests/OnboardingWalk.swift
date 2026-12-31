import XCTest

@MainActor
final class OnboardingWalk: XCTestCase {
    let app = XCUIApplication()
    let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    var n = 0
    func shot(_ name: String) {
        n += 1
        let data = XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.6)
        try? data?.write(to: URL(fileURLWithPath: String(format: "/tmp/walk/%03d-%@.jpg", n, name)))
    }
    func wait(_ s: Double) { Thread.sleep(forTimeInterval: s) }
    func press(_ title: String, limit: Double = 20) {
        let b = app.buttons[title]
        XCTAssertTrue(b.waitForExistence(timeout: limit), "no \(title)")
        shot("before-" + title.filter(\.isLetter))
        let end = Date().addingTimeInterval(limit)
        while Date() < end {
            if b.exists, b.isEnabled { b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            wait(0.8)
            if !b.exists { break }
        }
        shot("after-" + title.filter(\.isLetter))
    }
    func at(_ x: Double, _ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }

    func testWalk() {
        try? FileManager.default.createDirectory(atPath: "/tmp/walk", withIntermediateDirectories: true)
        continueAfterFailure = false
        app.launch()
        wait(3); shot("chains")
        for _ in 0..<5 { at(0.5, 0.45).tap(); wait(0.5) }
        wait(1); shot("chains-broken"); wait(6); shot("wall-start"); wait(9); shot("wall-wait")
        for i in 0..<4 { at(0.5, 0.4).tap(); wait(1.7); shot("wall-hit\(i)") }
        for i in 0..<10 { wait(0.6); shot("wall-end\(i)") }
        press("Let’s begin"); press("Make it mine")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8)); wait(1)
        if app.buttons["Continue"].exists { app.buttons["Continue"].tap() }
        field.typeText("Sam"); shot("typed")
        app.buttons["Next"].firstMatch.tap()
        for i in 0..<9 { wait(0.3); shot("greet\(i)") }
        for t in ["Studying", "I keep putting it off"] { let b = app.buttons[t]; XCTAssertTrue(b.waitForExistence(timeout: 8)); wait(0.8); b.tap(); wait(0.35); shot("fly"); wait(1); shot("q") }
        wait(3)
        at(0.8, 0.5).press(forDuration: 0.1, thenDragTo: at(0.5, 0.68)); shot("missed")
        press("That’s about right"); wait(4); press("Take them back"); wait(1.5)
        for t in ["I hit snooze", "Feel stronger"] { let b = app.buttons[t]; XCTAssertTrue(b.waitForExistence(timeout: 8)); wait(0.8); b.tap(); wait(1.4); shot("q") }
        app.buttons["I’d stop feeling weak."].tap(); wait(0.5)
        app.buttons["That’s it"].tap()
        for i in 0..<9 { wait(0.35); shot("tell\(i)") }
        press("Save my reason")
        press("I’ll do it later"); wait(1)
        for d in ["Monday", "Tuesday", "Thursday"] { app.buttons[d].tap(); wait(0.3) }
        press("Save my days"); wait(1)
        at(0.35, 0.75).press(forDuration: 0.05, thenDragTo: at(0.65, 0.72)); wait(0.8); shot("spun")
        press("Set bedtime"); wait(2); press("Set wake-up"); wait(2)
        at(0.35, 0.75).press(forDuration: 0.05, thenDragTo: at(0.6, 0.72)); wait(0.8); shot("spun-gym")
        app.buttons["Set gym time"].tap(); for i in 0..<6 { wait(0.15); shot("flood\(i)") }
        wait(6); press("Looks right"); wait(3)
        press("Choose apps to lock"); wait(1.5); shot("picker")
        for t in ["Photo feed", "Games"] { app.buttons[t].tap() }
        app.buttons["Done"].tap(); wait(1.5); shot("picked")
        press("See it work"); wait(2)
        let map = app.buttons["Sleep until morning"]
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        map.coordinate(withNormalizedOffset: CGVector(dx: 294.0/334, dy: 128.0/178)).tap()
        for i in 0..<8 { wait(0.5); shot("night\(i)") }
        wait(1)
        app.buttons["Arrive at the gym"].coordinate(withNormalizedOffset: CGVector(dx: 286.0/334, dy: 42.0/178)).tap()
        for i in 0..<8 { wait(0.45); shot("gym\(i)") }
        wait(1); press("That’s my commitment"); wait(1); press("Not now")
        for i in 0..<3 { wait(1); shot("stone\(i)") }
        let hold = app.buttons["Hold to commit"]
        XCTAssertTrue(hold.waitForExistence(timeout: 25)); wait(1); shot("stone-ready")
        hold.press(forDuration: 1.7); shot("burst"); wait(1); shot("burst2"); wait(2.2); shot("rating")
        wait(9); shot("rating-up"); at(0.5, 0.5 + 127 / app.frame.height).tap(); wait(2); shot("rating-closed"); if app.buttons["Continue"].exists { app.buttons["Continue"].tap() }; wait(4); shot("visits"); press("Take me there"); press("I want this day", limit: 25)
        wait(1); press("Continue (test build)", limit: 25); wait(2); shot("setup")
        for _ in 0..<16 {
            var acted = false
            for t in ["Allow While Using App", "Change to Always Allow", "Always Allow", "Allow", "OK", "Turn On All", "Don’t Allow"] where board.buttons[t].exists { board.buttons[t].tap(); acted = true; break }
            if !acted {
                if app.buttons["Finish setup"].exists { break }
                if app.staticTexts["Health Access"].exists || app.navigationBars["Health Access"].exists || app.otherElements["Health Access"].exists {
                    if app.buttons["OK"].exists { app.buttons["OK"].tap() } else if app.buttons["Don’t Allow"].exists { app.buttons["Don’t Allow"].tap() } else { at(0.5, app.frame.height < 700 ? 0.875 : 0.91).tap() }
                    wait(1.5); shot("health"); continue
                }
                if app.buttons["Continue"].isHittable { app.buttons["Continue"].tap() }
            }
            wait(1.3); shot("setup-step")
        }
        wait(1); press("Finish setup"); wait(1); shot("done"); wait(5); shot("home")
    }

    func testFit() {
        try? FileManager.default.createDirectory(atPath: "/tmp/walk", withIntermediateDirectories: true)
        continueAfterFailure = true
        app.launchEnvironment = ["OB_PAGE": "demo", "OB_NAME": "Rishi"]
        app.launch(); wait(6); shot("demo")
        app.buttons["Sleep until morning"].coordinate(withNormalizedOffset: CGVector(dx: 294.0/334, dy: 128.0/178)).tap()
        for i in 0..<14 { wait(0.3); shot("street\(i)") }
        app.buttons["Arrive at the gym"].coordinate(withNormalizedOffset: CGVector(dx: 286.0/334, dy: 42.0/178)).tap()
        wait(4); shot("won")
        app.buttons["That’s my commitment"].tap(); wait(2); shot("video")
        app.buttons["Record a 30-second message"].tap(); wait(2); shot("asked")
        for _ in 0..<3 { for t in ["Allow", "OK"] where board.buttons[t].exists { board.buttons[t].tap(); wait(1.5) } }
        for i in 0..<5 { wait(1.6); shot("record\(i)") }
        XCTAssertTrue(app.buttons["Go on without it"].exists)
        app.buttons["Try again"].tap(); wait(2); shot("again")
        app.buttons["Go on without it"].tap(); wait(3); shot("stone")
        app.terminate()
        for p in ["wall", "miss", "name", "sched", "price", "offer", "setup"] {
            app.launchEnvironment = ["OB_PAGE": p, "OB_NAME": "Rishi"]
            app.launch(); wait(5); shot("page-" + p); app.terminate()
        }
    }

    func testEdge() {
        try? FileManager.default.createDirectory(atPath: "/tmp/walk", withIntermediateDirectories: true)
        app.launch(); wait(7); shot("chains")
        app.terminate(); wait(1)
        for p in ["wall", "name", "days", "price"] {
            app.launchEnvironment = ["OB_PAGE": p, "OB_NAME": "Rishi"]
            app.launch(); wait(p == "wall" ? 14 : 7); shot(p); app.terminate(); wait(1)
        }
    }

    func testGate() {
        try? FileManager.default.createDirectory(atPath: "/tmp/walk", withIntermediateDirectories: true)
        continueAfterFailure = true
        let gate = app.buttons["Subscribe to use GymLock"]
        app.launchEnvironment = ["OB_PAGE": "price", "OB_NAME": "Rishi"]
        app.launch(); wait(7); shot("price")
        XCTAssertTrue(app.buttons["Not now"].exists); app.buttons["Not now"].tap()
        wait(0.4); shot("leaving"); wait(4); shot("home-locked")
        XCTAssertTrue(gate.exists)
        app.launchEnvironment = [:]
        for (i, p) in [(0.5, 0.35), (0.35, 0.95), (0.9, 0.07)].enumerated() {
            at(p.0, p.1).tap(); wait(2.5); shot("popup\(i)")
            XCTAssertTrue(app.buttons["Not now"].exists, "no popup \(i)")
            app.buttons["Not now"].tap(); wait(1.5); shot("closed\(i)")
        }
        at(0.5, 0.7).press(forDuration: 0.05, thenDragTo: at(0.5, 0.3)); wait(2.5); shot("popup-scroll")
        XCTAssertTrue(app.buttons["Not now"].exists)
        app.terminate(); wait(2); app.launch(); wait(9); shot("again-locked")
        XCTAssertTrue(gate.exists); XCTAssertFalse(app.buttons["Not now"].exists)
        at(0.5, 0.5).tap(); wait(2.5)
        app.buttons["Test unlock"].tap(); wait(0.6); shot("unlocking"); wait(3); shot("setup")
        app.terminate(); wait(2); app.launch(); wait(10); shot("setup-by-itself")
        for _ in 0..<18 {
            var acted = false
            for t in ["Allow While Using App", "Change to Always Allow", "Always Allow", "Allow", "OK", "Turn On All", "Don’t Allow"] where board.buttons[t].exists { board.buttons[t].tap(); acted = true; break }
            if !acted {
                if app.buttons["Finish setup"].exists { break }
                if app.buttons["Done"].exists { app.buttons["Done"].tap(); wait(1); continue }
                if app.staticTexts["Health Access"].exists || app.navigationBars["Health Access"].exists || app.otherElements["Health Access"].exists {
                    if app.buttons["OK"].exists { app.buttons["OK"].tap() } else if app.buttons["Don’t Allow"].exists { app.buttons["Don’t Allow"].tap() } else { at(0.5, app.frame.height < 700 ? 0.875 : 0.91).tap() }
                    wait(1.5); shot("health"); continue
                }
                if app.buttons["Continue"].isHittable { app.buttons["Continue"].tap() }
            }
            wait(1.3); shot("setup-step")
        }
        app.buttons["Finish setup"].tap(); wait(1.5); shot("done"); wait(6); shot("home-open"); XCTAssertFalse(gate.exists)
        at(0.35, 0.95).tap(); wait(1.5); shot("second-tab")
        app.terminate(); wait(2)
        // A plan that ended: it was there last time, and now it is not.
        app.launchArguments = ["-gymlock.membership.last", "<true/>", "-gymlock.membership.testPass", "<false/>"]
        app.launch(); for i in 0..<9 { wait(1); shot("ended\(i)") }
        XCTAssertTrue(app.buttons["Not now"].exists)
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testSetup() {
        try? FileManager.default.createDirectory(atPath: "/tmp/walk", withIntermediateDirectories: true)
        app.launchEnvironment = ["OB_PAGE": "setup"]
        app.launch(); wait(6); shot("setup")
        for _ in 0..<16 {
            var acted = false
            for t in ["Allow While Using App", "Change to Always Allow", "Always Allow", "Allow", "OK", "Turn On All", "Don’t Allow"] where board.buttons[t].exists { board.buttons[t].tap(); acted = true; break }
            if !acted {
                if app.buttons["Finish setup"].exists { break }
                if app.staticTexts["Health Access"].exists || app.navigationBars["Health Access"].exists || app.otherElements["Health Access"].exists {
                    if app.buttons["OK"].exists { app.buttons["OK"].tap() } else if app.buttons["Don’t Allow"].exists { app.buttons["Don’t Allow"].tap() } else { at(0.5, app.frame.height < 700 ? 0.875 : 0.91).tap() }
                    wait(1.5); shot("health"); continue
                }
                if app.buttons["Continue"].isHittable { app.buttons["Continue"].tap() }
            }
            wait(1.3); shot("setup-step")
        }
        wait(1); press("Finish setup"); wait(1); shot("done"); wait(5); shot("home")
        wait(4); shot("home-later")
        app.launchEnvironment = [:]
        app.terminate(); wait(2); app.launch(); wait(8); shot("home-again")
        XCTAssertFalse(app.buttons["Finish setup"].exists)
        XCTAssertFalse(app.buttons["set alarm"].exists)
        XCTAssertEqual(app.state, .runningForeground)
    }
}
