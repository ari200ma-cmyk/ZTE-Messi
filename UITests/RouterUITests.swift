import XCTest

final class RouterUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ arguments:[String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        // A launch-argument value for the AppStorage key itself would
        // pin professional mode off for the whole run (argument domain
        // outranks writes), so reset through a separate fixture flag.
        app.launchArguments = ["-AppleLanguages","(ar)","-AppleLocale","ar_SA","-reset-dashboard-professional","-reset-saved-routers","-reset-gaming-last-game"] + arguments
        app.launch()
        // Wide-fixture tests name their screenshots 430pt; prove
        // the window really is that wide instead of labelling a
        // narrower simulator's layout as the wide presentation.
        if arguments.contains("-wide-fixture") {
            XCTAssertGreaterThanOrEqual(app.frame.width,430,
                                        "wide fixture launched in a window narrower than 430pt")
        }
        return app
    }

    private func settle(_ seconds:TimeInterval = 0.6) {
        let exp = expectation(description:"settle"); exp.isInverted = true
        _ = XCTWaiter.wait(for:[exp],timeout:seconds)
    }

    private func waitBool(_ element:XCUIElement,_ predicate:NSPredicate,
                          timeout:TimeInterval) -> Bool {
        let exp = expectation(for:predicate,evaluatedWith:element)
        return XCTWaiter.wait(for:[exp],timeout:timeout) == .completed
    }

    private func wait(_ element:XCUIElement,_ predicate:String,timeout:TimeInterval = 5,
                      file:StaticString = #filePath,line:UInt = #line) {
        XCTAssertTrue(waitBool(element,NSPredicate(format:predicate),timeout:timeout),
                      "timed out waiting for \(predicate) on \(element)",file:file,line:line)
    }

    private func waitValue(_ element:XCUIElement,_ value:String,timeout:TimeInterval = 5,
                           file:StaticString = #filePath,line:UInt = #line) {
        XCTAssertTrue(waitBool(element,NSPredicate(format:"value == %@",value),timeout:timeout),
                      "timed out waiting for value \(value) on \(element)",file:file,line:line)
    }

    private func tapWhenHittable(_ element:XCUIElement,timeout:TimeInterval = 8,
                                 file:StaticString = #filePath,line:UInt = #line) {
        wait(element,"isHittable == true",timeout:timeout,file:file,line:line)
        // A tap landing while scroll momentum or a layout shift is
        // still moving the element is consumed stopping the scroll
        // (or lands on whatever slid under the point) and the
        // navigation never happens. Wait for a stable frame first.
        var previous = element.frame
        var stable = false
        for _ in 0..<10 {
            settle(0.3)
            let current = element.frame
            if current == previous && element.isHittable { stable = true; break }
            previous = current
        }
        // Tapping a still-moving element silently lands wherever it
        // slid to; fail loudly instead of chasing a phantom tap.
        XCTAssertTrue(stable,"element frame never stabilized before tap",file:file,line:line)
        element.tap()
    }

    // Visible band between the navigation bar's bottom edge and
    // the floating bar's top edge, measured from the actual
    // chrome: the floating tab bar (nav-home) and the band action
    // bar sit at different heights, and a fixed margin either
    // wastes scroll room or lets a tap land on a bar.
    private func chromeTop(_ app:XCUIApplication) -> CGFloat {
        let bar = app.navigationBars.firstMatch
        return bar.exists ? max(60,bar.frame.maxY) : 60
    }

    private func chromeBottom(_ app:XCUIApplication) -> CGFloat {
        var bottom = app.frame.height - 130
        for id in ["nav-home","band-action-bar"] {
            let bar = app.descendants(matching:.any)[id].firstMatch
            if bar.exists && bar.frame.minY > app.frame.height / 2 {
                bottom = min(bottom,bar.frame.minY - 8)
            }
        }
        return bottom
    }

    // Substantial visibility inside the chrome band, not mere
    // existence or a 1pt sliver under the floating bar: at least
    // half the element (or 44pt of a taller one) between the
    // navigation bar and the floating bar.
    private func substantiallyVisible(_ app:XCUIApplication,_ element:XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        let band = CGRect(x:app.frame.minX,y:chromeTop(app),
                          width:app.frame.width,
                          height:max(0,chromeBottom(app) - chromeTop(app)))
        let overlap = frame.intersection(band)
        return !frame.isEmpty &&
            overlap.height >= min(frame.height / 2,44) &&
            overlap.width >= frame.width / 2
    }

    // Spread sample of content frames. Scrolling moves the deep
    // samples (or builds/unbuilds lazy ones); two consecutive
    // drags that move none of them prove the scroll reached its
    // end in that direction, so searches reverse early instead
    // of exhausting their swipe budget against a resting list.
    private func contentFingerprint(_ app:XCUIApplication) -> [CGRect] {
        var frames:[CGRect] = []
        for query in [app.buttons,app.staticTexts] {
            let all = query.allElementsBoundByIndex
            guard !all.isEmpty else { continue }
            for index in [0,all.count / 4,all.count / 2,3 * all.count / 4,all.count - 1] {
                let element = all[index]
                if element.exists { frames.append(element.frame) }
            }
        }
        return frames
    }

    // One sampled frame may legitimately change at rest (the
    // neighbor-scan timer text resizing every second); scrolling
    // moves many sampled frames at once.
    private func fingerprintMoved(_ before:[CGRect],_ after:[CGRect]) -> Bool {
        if before.count != after.count { return true }
        let differing = zip(before,after).filter { $0 != $1 }.count
        return differing > (before.count > 2 ? 1 : 0)
    }

    private func dragContent(_ app:XCUIApplication,down:Bool) {
        let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:down ? 0.40 : 0.60))
        start.press(forDuration:0.05,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:down ? 0.60 : 0.40)))
        settle(0.25)
    }

    private func waitStable(_ app:XCUIApplication,_ element:XCUIElement,
                            file:StaticString = #filePath,line:UInt = #line) {
        // Frame stability alone is not visibility: an element can
        // rest stably off-screen or under the floating bar while a
        // screenshot claims to show it. Scroll it into the chrome
        // band first, then require the same frame after a settle.
        showExists(app,element,file:file,line:line)
        let frame = element.frame
        settle(0.3)
        XCTAssertTrue(substantiallyVisible(app,element) && element.frame == frame,
                      "anchor never became visible and stable before screenshot",
                      file:file,line:line)
    }

    private func retainScreenshot(_ name:String,anchor:XCUIElement,in app:XCUIApplication,
                                  file:StaticString = #filePath,line:UInt = #line) {
        // The anchor is the element the snapshot claims to show:
        // it must be substantially visible in the chrome band, the
        // app in the foreground and no alert/sheet presented,
        // both before and after the attachment is retained.
        XCTAssertEqual(app.state,.runningForeground,file:file,line:line)
        waitStable(app,anchor,file:file,line:line)
        // Unified stability gate for every snapshot: capture only
        // after two consecutive screenshots are identical, so a
        // fixed settle delay is never the sole evidence that
        // scrolling, layout shifts and async state have landed.
        var shot = app.screenshot()
        var anchorFrame = anchor.frame
        var stable = false
        for _ in 0..<12 {
            settle(0.3)
            let current = app.screenshot()
            if current.pngRepresentation == shot.pngRepresentation {
                shot = current; anchorFrame = anchor.frame; stable = true; break
            }
            shot = current
        }
        // Never retain an unstable frame as snapshot evidence, and
        // attach the very screenshot that passed the comparison,
        // not a third capture taken after it.
        XCTAssertTrue(stable,"screenshot never stabilized: " + name,file:file,line:line)
        func verifyAnchor() {
            XCTAssertEqual(app.state,.runningForeground,file:file,line:line)
            XCTAssertTrue(substantiallyVisible(app,anchor) && anchor.frame == anchorFrame,
                          "screenshot anchor not visible/stable: " + name,
                          file:file,line:line)
            assertNoAlert(app,file:file,line:line)
        }
        verifyAnchor()
        let image = XCTAttachment(screenshot:shot)
        image.name = name
        image.lifetime = .keepAlways
        add(image)
        verifyAnchor()
    }

    private func show(_ app:XCUIApplication,_ element:XCUIElement,swipes:Int = 24,
                      file:StaticString = #filePath,line:UInt = #line) {
        // Lazy grids below the fold are not instantiated until scrolled
        // near, so existence cannot be awaited before scrolling. Drag
        // in small steps and re-check after each: a long drag's
        // momentum can carry a lazy tile (band-speed) or a section
        // button above a deep scroll position (gaming-section-*)
        // through its build window and out again between two checks,
        // so it is never observed in the safe band (build #56).
        func inSafeBand() -> Bool {
            element.exists && element.isHittable &&
                element.frame.minY >= chromeTop(app) &&
                element.frame.maxY <= chromeBottom(app)
        }
        // A position seen once can be transient scroll momentum;
        // wait for the frame to repeat at rest inside the band
        // instead of dragging again and overshooting.
        func confirmedInSafeBand() -> Bool {
            guard inSafeBand() else { return false }
            var previous = element.frame
            for _ in 0..<10 {
                settle(0.3)
                let current = element.frame
                if current == previous { return inSafeBand() }
                previous = current
            }
            // Ten samples never repeated: comparing against the
            // last one immediately would be near-instantaneous,
            // not proof the element rested in the band.
            return false
        }
        // Resting below the bottom margin is accepted only with
        // end-of-content proof: two consecutive drags that move
        // neither the element nor the content fingerprint. Any
        // other resting position must satisfy maxY <= safeBottom.
        var acceptedAtEnd = false
        // An element that does not exist yet is searched downward
        // first, then back upward: overshooting a lazy tile leaves
        // it unbuilt above the scroll position, and dragging only
        // upward from there never finds it again. A direction
        // whose drags stop moving content reverses early.
        for searchingUp in [false,true] {
            var unchangedDrags = 0
            var lastFingerprint = contentFingerprint(app)
            var lastFrame:CGRect? = element.exists ? element.frame : nil
            for _ in 0..<swipes {
                if confirmedInSafeBand() { break }
                let down = element.exists ? element.frame.minY < chromeTop(app) : searchingUp
                dragContent(app,down:down)
                let fingerprint = contentFingerprint(app)
                let frame:CGRect? = element.exists ? element.frame : nil
                if fingerprintMoved(lastFingerprint,fingerprint) || frame != lastFrame {
                    unchangedDrags = 0
                } else {
                    unchangedDrags += 1
                }
                lastFingerprint = fingerprint
                lastFrame = frame
                if unchangedDrags >= 2 {
                    if element.exists && element.isHittable &&
                        element.frame.minY >= chromeTop(app) &&
                        element.frame.maxY > chromeBottom(app) {
                        acceptedAtEnd = true
                    }
                    break
                }
            }
            if confirmedInSafeBand() || acceptedAtEnd { break }
        }
        wait(element,"exists == true AND isHittable == true",timeout:5,file:file,line:line)
        // Exit guarantee: in the safe band, or resting hittable
        // below the top chrome with proven end-of-content. Anything
        // else means the caller would tap under a bar; fail here,
        // at the caller's line, instead of chasing a phantom tap.
        XCTAssertTrue(inSafeBand() ||
            (acceptedAtEnd && element.frame.minY >= chromeTop(app)),
            "element never reached the safe band: \(element)",file:file,line:line)
    }

    private func showExists(_ app:XCUIApplication,_ element:XCUIElement,
                            file:StaticString = #filePath,line:UInt = #line) {
        // Non-interactive content (charts, labels) may never be
        // hittable. Existence in the hierarchy is not visibility:
        // eager stacks build every row up front, so an element far
        // below the fold already exists, and lazy rows are not
        // built until scrolled near (build #55: aim-plot-4G-RSRP
        // and signal-4G-RSRP, both in LazyVGrid). Drag in small
        // steps until a substantial part of the frame rests inside
        // the chrome band, searching downward first, then back
        // upward for an element above; a direction whose drags
        // stop moving content reverses early.
        func stableVisible() -> Bool {
            guard substantiallyVisible(app,element) else { return false }
            var previous = element.frame
            for _ in 0..<10 {
                settle(0.3)
                let current = element.frame
                if current == previous { return substantiallyVisible(app,element) }
                previous = current
            }
            // Ten samples never repeated: comparing against the
            // last one immediately would be near-instantaneous,
            // not proof the element rested visible.
            return false
        }
        for searchingUp in [false,true] {
            var unchangedDrags = 0
            var lastFingerprint = contentFingerprint(app)
            var lastFrame:CGRect? = element.exists ? element.frame : nil
            for _ in 0..<40 {
                if stableVisible() { break }
                let down = element.exists ? element.frame.minY < chromeTop(app) : searchingUp
                dragContent(app,down:down)
                let fingerprint = contentFingerprint(app)
                let frame:CGRect? = element.exists ? element.frame : nil
                if fingerprintMoved(lastFingerprint,fingerprint) || frame != lastFrame {
                    unchangedDrags = 0
                } else {
                    unchangedDrags += 1
                }
                lastFingerprint = fingerprint
                lastFrame = frame
                if unchangedDrags >= 2 { break }
            }
            if stableVisible() { break }
        }
        XCTAssertTrue(element.waitForExistence(timeout:5),file:file,line:line)
        XCTAssertTrue(stableVisible(),
                      "element exists but never rested visible in the chrome band: \(element)",
                      file:file,line:line)
    }

    // Absence of a lazy-list row is evidence only over built
    // content: traverse the list to its top end and then to its
    // bottom end (each proven by two drags that move nothing),
    // checking the row is absent at every resting position.
    private func assertAbsentThroughoutList(_ app:XCUIApplication,_ element:XCUIElement,
                                            file:StaticString = #filePath,line:UInt = #line) {
        for down in [true,false] {
            var unchangedDrags = 0
            var reachedEnd = false
            var lastFingerprint = contentFingerprint(app)
            for _ in 0..<40 {
                XCTAssertFalse(element.exists,
                               "element present during list traversal: \(element)",
                               file:file,line:line)
                dragContent(app,down:down)
                let fingerprint = contentFingerprint(app)
                if fingerprintMoved(lastFingerprint,fingerprint) {
                    unchangedDrags = 0
                } else {
                    unchangedDrags += 1
                }
                lastFingerprint = fingerprint
                if unchangedDrags >= 2 { reachedEnd = true; break }
            }
            // Exhausting the drag budget without two drags that
            // move nothing never proved this end of the list was
            // reached, so absence over the traversed part alone
            // is not evidence about the whole list.
            XCTAssertTrue(reachedEnd,
                          "list traversal never reached its \(down ? "top" : "bottom") end",
                          file:file,line:line)
            XCTAssertFalse(element.exists,
                           "element present at list end: \(element)",
                           file:file,line:line)
        }
    }

    private func assertNoAlert(_ app:XCUIApplication,
                               file:StaticString = #filePath,line:UInt = #line) {
        // An instantaneous exists check misses a presentation made
        // asynchronously right after the action. Inverted waits on
        // alerts and sheets (SwiftUI confirmationDialog presents
        // as a sheet) fail the moment either appears within the
        // window, instead of a fixed settle then a single check.
        let expectations = [app.alerts,app.sheets].map { query in
            let exp = expectation(for:NSPredicate(format:"exists == true"),
                                  evaluatedWith:query.firstMatch)
            exp.isInverted = true
            return exp
        }
        XCTAssertEqual(XCTWaiter.wait(for:expectations,timeout:1.2),.timedOut,
                       "alert or sheet presented",file:file,line:line)
    }

    private func openBands(_ app:XCUIApplication) {
        // Bands live on the home board; the full manager (presets,
        // favorites, joint apply) is pushed from there. Without
        // fixtures the first Wi-Fi path update inserts a status
        // line and shifts the board while it is being scrolled, so
        // a single tap can miss the link; retry only while the
        // destination has not appeared.
        let destination = app.buttons["band-generation-4G"]
        // Built in another tab's stack is not open: only a hittable
        // destination proves the manager is on screen.
        if destination.exists && destination.isHittable { return }
        // The link lives on the home tab only; a previous test step
        // may have left another tab selected.
        let home = app.buttons["nav-home"]
        wait(home,"exists == true AND isHittable == true",timeout:8)
        if !home.isSelected {
            tapWhenHittable(home)
            wait(home,"isSelected == true")
        }
        // No status gate here: without a usable Wi-Fi path the
        // waiting-for-network label is terminal in the simulator,
        // not a transient state, so waiting for it to end times
        // out. A real path transition shifting the board is
        // covered by the retry loop and the stable-frame tap.
        var tapped = false
        for _ in 0..<3 {
            if destination.exists && destination.isHittable { return }
            let full = app.buttons["home-bands-full"]
            // Only a tap we actually made can have pushed the
            // manager. Before any tap, a missing link is a lazy
            // view below the fold: scroll to it, never wait for a
            // destination nobody navigated to.
            if tapped && !full.exists {
                if waitBool(destination,NSPredicate(format:"exists == true AND isHittable == true"),timeout:8) { return }
                continue
            }
            show(app,full)
            tapWhenHittable(full)
            tapped = true
            if waitBool(destination,NSPredicate(format:"exists == true AND isHittable == true"),timeout:6) { return }
        }
        wait(destination,"exists == true AND isHittable == true",timeout:8)
    }

    private func chooseDisplayMode(_ app:XCUIApplication,professional:Bool) {
        // Existence is not presentation for a SwiftUI Menu: its
        // items can be in the hierarchy while the menu is closed,
        // existing but never hittable, so waiting on the item
        // alone times out when the opening tap was consumed by a
        // layout shift instead of presenting the menu (build #57:
        // home-display-professional in the ENDC dual-card test,
        // while the same helper passed in sibling tests). Only a
        // hittable item proves the menu presented; retry the
        // opening tap until that proof appears, dismissing a
        // presented-but-unhittable menu before retrying so the
        // next tap opens rather than closes it.
        let menu = app.buttons["home-display"]
        let candidates = [
            app.buttons[professional ? "home-display-professional" : "home-display-simple"],
            app.buttons[professional ? "عرض محترف" : "عرض مبسّط"]
        ]
        func hittableItem() -> XCUIElement? {
            for _ in 0..<16 {
                if let item = candidates.first(where:{ $0.exists && $0.isHittable }) {
                    return item
                }
                settle(0.25)
            }
            return candidates.first(where:{ $0.exists && $0.isHittable })
        }
        func dismissPresentedMenu() {
            let presented = app.menus.firstMatch
            guard presented.exists else { return }
            // Tap below the presented menu; the dismissal tap is
            // consumed by the menu overlay, not the board beneath.
            let y = min(app.frame.height - 20,presented.frame.maxY + 40)
            app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:y / app.frame.height)).tap()
            for _ in 0..<12 where app.menus.firstMatch.exists { settle(0.25) }
        }
        for _ in 0..<3 {
            dismissPresentedMenu()
            XCTAssertTrue(menu.waitForExistence(timeout:7))
            // Earlier scrolling can leave the board anywhere; the
            // display menu sits at the top.
            for _ in 0..<24 where !menu.isHittable {
                app.swipeDown(); settle(0.25)
            }
            tapWhenHittable(menu)
            if let item = hittableItem() {
                tapWhenHittable(item)
                // Prove the switch landed instead of assuming the
                // tap did: the presented menu must dismiss (its
                // animation can outlast the tap) and the menu
                // button must be hittable again on the rebuilt
                // board.
                for _ in 0..<12 where app.menus.firstMatch.exists { settle(0.25) }
                wait(menu,"exists == true AND isHittable == true")
                XCTAssertFalse(app.menus.firstMatch.exists)
                // Menu dismissal alone does not prove the mode
                // switched (the tap could have dismissed without
                // selecting): the menu button's accessibility
                // value carries the current mode in Arabic.
                waitValue(menu,professional ? "محترف" : "مبسّط")
                return
            }
        }
        XCTFail("display menu never presented a hittable item")
    }

    private func tapSegment(_ app:XCUIApplication,identifier:String,label:String) {
        // Prefer the accessibility identifier; segmented controls
        // do not always propagate it to the segment button, so fall
        // back to the label scoped inside a segmented control.
        // Scroll it into the safe band first like every other tap:
        // the picker sits below the header and summary cards, so
        // it can rest under the floating bar, where waiting for
        // hittable alone never succeeds.
        let byID = app.buttons[identifier]
        let segment = byID.waitForExistence(timeout:2)
            ? byID : app.segmentedControls.buttons[label].firstMatch
        show(app,segment)
        tapWhenHittable(segment)
        wait(segment,"isSelected == true")
    }

    private func useProfessional(_ app:XCUIApplication) {
        chooseDisplayMode(app,professional:true)
    }

    func testDashboardWidePresentationAndAccessibilityAudit() throws {
        let app = launch(["-offline-radio","-dashboard-fixture","-wide-fixture"])
        showExists(app,app.staticTexts["home-status"])
        chooseDisplayMode(app,professional:false)
        showExists(app,app.staticTexts["home-fixture-note"])
        // The probe line and the unavailable line are mutually
        // exclusive branches; showing the probe first proves the
        // card built that branch, so the absence below is not
        // just a lazy view that was never scrolled into being.
        showExists(app,app.staticTexts["home-probe"])
        wait(app.staticTexts["home-delay-unavailable"],"exists == false")
        wait(app.buttons["nav-cells"],"exists == true AND isHittable == true")
        wait(app.buttons["nav-services"],"exists == true AND isHittable == true")
        wait(app.buttons["nav-settings"],"exists == true AND isHittable == true")
        wait(app.buttons["nav-home"],"isSelected == true")
        XCTAssertGreaterThanOrEqual(app.scrollViews.firstMatch.frame.width,426)
        retainScreenshot("home-430pt-arabic-offline",anchor:app.staticTexts["home-status"],in:app)
        if #available(iOS 17.0, *) {
            try app.performAccessibilityAudit(for:[.sufficientElementDescription])
        }
        useProfessional(app)
        showExists(app,app.staticTexts["signal-4G"])
        chooseDisplayMode(app,professional:false)
        // Traverse the whole board so the absence is evidence
        // from built content, not a lazy view never scrolled
        // into being.
        assertAbsentThroughoutList(app,app.staticTexts["signal-4G"])
    }

    func testLiveAntennaPresentationWithOfflineSamples() {
        let app = launch(["-offline-radio","-dashboard-fixture","-wide-fixture"])
        let aim = app.buttons["home-aim"]
        show(app,aim)
        tapWhenHittable(aim)
        showExists(app,app.staticTexts["aim-header-4G"])
        let plot = app.descendants(matching:.any)["aim-plot-4G-RSRP"].firstMatch
        showExists(app,plot)
        retainScreenshot("rtl-antenna-430pt-carriers",anchor:plot,in:app)
    }

    func testBandGenerationSelectionWithoutRouter() {
        let app = launch()
        openBands(app)
        let lte = app.buttons["band-generation-4G"]
        let nr = app.buttons["band-generation-5G"]
        wait(lte,"exists == true AND isHittable == true",timeout:10)
        XCTAssertTrue(lte.isSelected)
        wait(nr,"exists == true AND isHittable == true")
        tapWhenHittable(nr)
        wait(nr,"isSelected == true")
        XCTAssertFalse(lte.isSelected)
        tapWhenHittable(lte)
        wait(lte,"isSelected == true")
    }

    func testWideBandsShowTheAppliedMaskSeparatelyFromDraft() {
        let app = launch(["-offline-radio","-wide-fixture","-band-fixture"])
        openBands(app)
        // Common bands are ascending: B1, B3, B7, B8 across the row.
        let cards = ["B1","B3","B7","B8"].map { app.buttons["band-" + $0] }
        wait(cards[0],"exists == true AND isHittable == true",timeout:8)
        for card in cards {
            XCTAssertTrue(card.isHittable)
            XCTAssertGreaterThanOrEqual(card.frame.height,44)
        }
        for index in 0..<(cards.count-1) {
            assertRTLRow(right:cards[index].frame,left:cards[index+1].frame)
        }
        XCTAssertTrue(cards[0].label.contains("مطبّق"))
        XCTAssertTrue(cards[0].label.contains("ثانوي"))
        // The draft is not seeded: applied bands are marked مطبّق
        // but nothing looks chosen until the user edits the mask.
        XCTAssertTrue(cards.allSatisfy { !$0.isSelected })
        retainScreenshot("rtl-bands-430pt-applied",anchor:cards[0],in:app)
        tapWhenHittable(app.buttons["edit-configured-mask"])
        wait(cards[0],"isSelected == true")
        XCTAssertTrue(cards[1].isSelected)
        tapWhenHittable(cards[0])
        wait(cards[0],"isSelected == false")
        XCTAssertTrue(cards[1].isSelected)
        XCTAssertTrue(cards[0].label.contains("مطبّق"))
        let comparison = app.staticTexts["draft-comparison"]
        XCTAssertTrue(comparison.label.contains("مختلفة"))
        XCTAssertEqual(app.staticTexts["draft-bands"].label,"B3")
        tapWhenHittable(cards[0])
        wait(cards[0],"isSelected == true")
        XCTAssertTrue(comparison.label.contains("يطابق"))
        tapWhenHittable(cards[1])
        wait(cards[1],"isSelected == false")
        XCTAssertTrue(cards[0].isSelected && !cards[1].isSelected)
        XCTAssertEqual(app.staticTexts["draft-bands"].label,"B1")
        XCTAssertTrue(cards[1].label.contains("أساسي") && cards[0].label.contains("ثانوي"))
        XCTAssertTrue(cards[0].label.contains("مطبّق") && cards[1].label.contains("مطبّق"))
    }

    func testArabicRTLAndAccessibilitySizeBandGrid() {
        let app = launch(["-offline-radio","-ui-toolkit-large-type"])
        openBands(app)

        let lte = app.buttons["band-generation-4G"]
        let nr = app.buttons["band-generation-5G"]
        wait(lte,"exists == true AND isHittable == true",timeout:10)
        XCTAssertTrue(nr.isHittable)
        XCTAssertTrue(lte.isSelected)
        XCTAssertGreaterThan(lte.frame.midX,nr.frame.midX)
        XCTAssertTrue(app.buttons["nav-home"].isSelected)

        let first = app.buttons["band-B1"]
        let second = app.buttons["band-B3"]
        let third = app.buttons["band-B7"]
        let fourth = app.buttons["band-B8"]
        let actionBar = app.descendants(matching:.any)["band-action-bar"].firstMatch
        XCTAssertTrue(actionBar.exists && app.frame.intersects(actionBar.frame))
        let scroll = app.scrollViews.firstMatch
        func fullyVisible(_ card:XCUIElement) -> Bool {
            // Below the navigation bar, not merely below the scroll
            // view's top edge which extends under it.
            let top = max(scroll.frame.minY,app.navigationBars.firstMatch.frame.maxY)
            return card.exists && card.isHittable && card.frame.minY >= top - 1 &&
                card.frame.maxY <= actionBar.frame.minY + 1
        }
        let auto = app.buttons["band-auto"]
        let presets = app.buttons["band-presets"]
        func scrollShortDistance(_ elements:[XCUIElement]) {
            let start = scroll.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.59))
            start.press(forDuration:0.05,thenDragTo:scroll.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.44)))
            // Let momentum die before measuring: frames read mid-
            // scroll describe a position the cards never rest at.
            // A fixed delay is not proof, and one card resting
            // does not prove the others did; wait for every
            // measured element's frame to repeat unchanged.
            var previous = elements.map { $0.frame }
            var stable = false
            for _ in 0..<10 {
                settle(0.3)
                let current = elements.map { $0.frame }
                if current == previous { stable = true; break }
                previous = current
            }
            XCTAssertTrue(stable,"frames never stabilized after short scroll")
        }
        for _ in 0..<9 {
            if fullyVisible(auto) && fullyVisible(presets) { break }
            scrollShortDistance([auto,presets])
        }
        XCTAssertTrue(fullyVisible(auto) && fullyVisible(presets))
        XCTAssertGreaterThan(presets.frame.minY,auto.frame.maxY)
        XCTAssertLessThan(auto.frame.height,90)
        XCTAssertLessThan(presets.frame.height,90)

        let cards = [first,second,third,fourth]
        for _ in 0..<9 {
            if cards.allSatisfy(fullyVisible) { break }
            scrollShortDistance(cards)
        }
        XCTAssertTrue(cards.allSatisfy(fullyVisible))
        let topRight = first.frame
        let topLeft = second.frame
        let bottomRight = third.frame
        let bottomLeft = fourth.frame
        assertRTLRow(right:topRight,left:topLeft)
        assertRTLRow(right:bottomRight,left:bottomLeft)
        XCTAssertGreaterThanOrEqual(min(bottomRight.minY,bottomLeft.minY),max(topRight.maxY,topLeft.maxY))
        XCTAssertEqual(topRight.midX,bottomRight.midX,accuracy:2)
        XCTAssertEqual(topLeft.midX,bottomLeft.midX,accuracy:2)
        XCTAssertGreaterThanOrEqual(topRight.height,44)
        XCTAssertTrue(first.label.contains("B1"))
        XCTAssertTrue(first.label.contains("نشاط"))
        XCTAssertFalse(first.label.contains("، نشط"))
        XCTAssertTrue(second.label.contains("نشط"))
        tapWhenHittable(first)
        wait(first,"isSelected == true")
        wait(app.buttons["apply-draft"],"exists == true AND isEnabled == false")
        assertNoAlert(app)
    }

    func testCompactBandSnapshotsAtFixedScrollPositions() {
        for (argument,target,name) in [
            ("-bands-capture-shortcuts","band-auto","rtl-band-shortcuts-320pt-accessibility2"),
            // Fixture: B3 is the tallest card in its row (active
            // badge), so it pins flush to the top; B1 is vertically
            // centered beside it and sits ~5.6pt lower, which is
            // layout, not a scroll-position failure.
            ("-bands-capture-grid","band-B3","rtl-band-grid-320pt-accessibility2")
        ] {
            let app = launch(["-offline-radio","-ui-toolkit-large-type",argument])
            openBands(app)
            let start = app.buttons[target]
            wait(start,"exists == true AND isHittable == true",timeout:8)
            // Wait for the fixture scrollTo animation to settle instead of
            // assuming a fixed delay is enough on a slow runner.
            for _ in 0..<40 {
                let top = max(app.scrollViews.firstMatch.frame.minY,app.navigationBars.firstMatch.frame.maxY)
                if start.isHittable && start.frame.minY >= top - 2 && start.frame.minY <= top + 26 { break }
                settle(0.2)
            }
            let scroll = app.scrollViews.firstMatch
            let actionBar = app.descendants(matching:.any)["band-action-bar"].firstMatch
            XCTAssertTrue(start.isHittable)
            let visibleTop = max(scroll.frame.minY,app.navigationBars.firstMatch.frame.maxY)
            func assertFixedPosition(_ frame:CGRect) {
                XCTAssertGreaterThanOrEqual(frame.minY,visibleTop - 2)
                XCTAssertLessThanOrEqual(frame.minY,visibleTop + 26)
                XCTAssertLessThanOrEqual(frame.maxY,actionBar.frame.minY)
            }
            assertFixedPosition(start.frame)
            // The fixture scrollTo animation can still be settling
            // inside the bounds window: require the identical
            // frame twice before capturing, and re-confirm the
            // same frame and bounds after the screenshot.
            let fixedFrame = start.frame
            settle(0.3)
            XCTAssertEqual(start.frame,fixedFrame)
            assertFixedPosition(start.frame)
            retainScreenshot(name,anchor:start,in:app)
            XCTAssertEqual(start.frame,fixedFrame)
            assertFixedPosition(start.frame)
            app.terminate()
        }
    }

    private func assertRTLRow(right:CGRect,left:CGRect,file:StaticString = #filePath,line:UInt = #line) {
        // Active carriers show an extra badge. Compare the occupied spans instead of their top edges.
        XCTAssertGreaterThanOrEqual(right.minX,left.maxX,file:file,line:line)
        XCTAssertLessThan(max(right.minY,left.minY),min(right.maxY,left.maxY),file:file,line:line)
    }

    func testAimingAndDraftAreOfflineSafe() {
        let app = launch()
        let aim = app.buttons["home-aim"]
        show(app,aim)
        tapWhenHittable(aim)
        showExists(app,app.staticTexts["aim-empty"])
        // System back button carries no identifier; scope to the
        // navigation bar and prove the pop by the home link below.
        tapWhenHittable(app.navigationBars.buttons.firstMatch)
        // nav-home floats above pushed screens too; the aiming
        // screen actually leaving is the pop proof.
        wait(app.staticTexts["aim-empty"],"exists == false")
        openBands(app)
        let select = app.buttons["select-all"]
        show(app,select)
        tapWhenHittable(select)
        // Prove the tap selected bands; a disabled apply alone also
        // holds for an empty draft nobody touched.
        wait(app.buttons["band-B1"],"isSelected == true")
        wait(app.buttons["apply-draft"],"exists == true AND isEnabled == false")
        assertNoAlert(app)
    }

    func testPartialReadingsOnSimulator() {
        let app = launch(["-offline-radio"])
        show(app,app.buttons["home-aim"])
        tapWhenHittable(app.buttons["home-aim"])
        showExists(app,app.staticTexts["aim-header-4G"])
        show(app,app.staticTexts["aim-missing-RSSI"])
        waitStable(app,app.staticTexts["aim-missing-RSSI"])
        XCTAssertLessThanOrEqual(app.navigationBars.firstMatch.frame.width,321)
        retainScreenshot("rtl-antenna-320pt-partial-reading",
                         anchor:app.staticTexts["aim-missing-RSSI"],in:app)
        assertNoAlert(app)
    }

    func testConflictingNRQualityAndLTEOnlyHistory() {
        for scenario in ["-conflict","-lte-plus"] {
            let app = launch(["-offline-radio",scenario])
            show(app,app.buttons["home-aim"])
            tapWhenHittable(app.buttons["home-aim"])
            showExists(app,app.staticTexts["aim-header-4G"])
            if scenario == "-conflict" {
                showExists(app,app.staticTexts["aim-header-5G"])
                showExists(app,app.staticTexts["aim-nr-missing-RSRQ"])
            } else {
                // Traverse the whole aiming list so the absence
                // is evidence, not an unbuilt lazy view.
                showExists(app,app.staticTexts["aim-missing-RSRQ"])
                assertAbsentThroughoutList(app,app.staticTexts["aim-header-5G"])
            }
            app.terminate()
            let signalApp = launch(["-offline-radio",scenario])
            useProfessional(signalApp)
            showExists(signalApp,signalApp.staticTexts["signal-4G"])
            if scenario == "-conflict" {
                showExists(signalApp,signalApp.staticTexts["signal-5G"])
                showExists(signalApp,signalApp.staticTexts["signal-5G-RSRQ-missing"])
            } else {
                showExists(signalApp,signalApp.staticTexts["dual-lte-band"])
                assertAbsentThroughoutList(signalApp,signalApp.staticTexts["signal-5G"])
            }
            signalApp.terminate()
        }
    }

    func testDualCardShowsOnlyLTEInLTEPlus() {
        assertDualCard(scenario:"-lte-plus",lte:"B3",nr:"—")
    }

    func testDualCardShowsOnlyNRInStandalone() {
        assertDualCard(scenario:"-sa-with-stale-lte",lte:"—",nr:"n78")
    }

    func testDualCardKeepsBothBandsInENDC() {
        assertDualCard(scenario:"-conflict",lte:"B3",nr:"n78")
    }

    private func assertDualCard(scenario:String,lte:String,nr:String) {
        let app = launch(["-offline-radio","-wide-fixture",scenario])
        useProfessional(app)
        let lteBand = app.staticTexts["dual-lte-band"]
        let nrBand = app.staticTexts["dual-nr-band"]
        showExists(app,lteBand)
        showExists(app,nrBand)
        XCTAssertEqual(lteBand.label,lte)
        XCTAssertEqual(nrBand.label,nr)
    }

    func testRouterManagementReturnsToDevicesFromSettings() {
        let app = launch()
        let settings = app.buttons["nav-settings"]
        wait(settings,"exists == true AND isHittable == true",timeout:8)
        tapWhenHittable(settings)
        let management = app.buttons["router-management"]
        show(app,management)
        tapWhenHittable(management)

        let devices = app.buttons["advanced-connect"]
        tapWhenHittable(devices)
        XCTAssertTrue(app.buttons["nav-settings"].isSelected)
        show(app,app.buttons["router-add-settings"])
        wait(devices,"exists == false")
    }

    func testConnectedRouterManagementStillOpensControls() {
        let app = launch(["-offline-radio","-wide-fixture"])
        let settings = app.buttons["nav-settings"]
        wait(settings,"exists == true AND isHittable == true",timeout:8)
        tapWhenHittable(settings)
        let management = app.buttons["router-management"]
        show(app,management)
        tapWhenHittable(management)
        showExists(app,app.descendants(matching:.any)["advanced-traffic-title"].firstMatch)
        wait(app.buttons["advanced-connect"],"exists == false")
        let localPage = app.buttons["open-local-router-page"].exists
            ? app.buttons["open-local-router-page"] : app.links["open-local-router-page"]
        show(app,localPage)
        show(app,app.buttons["read-administration"])
        wait(app.buttons["read-administration"],"exists == true AND isHittable == true AND isEnabled == true")
        // The panel reads administration fields asynchronously and
        // inserts its state message, shifting the layout; capturing
        // before it lands races the runner's scheduling.
        let state = app.staticTexts["administration-state"]
        XCTAssertTrue(state.waitForExistence(timeout:10))
        waitStable(app,state)
        retainScreenshot("rtl-admin-430pt-settings",anchor:state,in:app)
    }

    func testNRPrefillWarnsAfterCellSwitch() {
        let app = launch(["-offline-radio","-wide-fixture","-nr-lock-fixture"])
        let settings = app.buttons["nav-settings"]
        wait(settings,"exists == true AND isHittable == true",timeout:8)
        tapWhenHittable(settings)
        let management = app.buttons["router-management"]
        show(app,management)
        tapWhenHittable(management)
        let fill = app.buttons["nr-lock-prefill"]
        show(app,fill)
        tapWhenHittable(fill)
        let channel = app.textFields["nr-lock-channel"]
        showExists(app,app.staticTexts["nr-lock-current"])
        XCTAssertEqual(channel.value as? String,"640000")
        wait(channel,"exists == true AND isEnabled == false")
        let change = app.buttons["nr-lock-switch-fixture"]
        show(app,change)
        tapWhenHittable(change)
        showExists(app,app.descendants(matching:.any)["nr-lock-changed"].firstMatch)
        wait(app.buttons["nr-lock-apply"],"exists == true AND isEnabled == false")
        XCTAssertEqual(channel.value as? String,"640000")
        let manual = app.buttons["nr-lock-manual"]
        show(app,manual)
        tapWhenHittable(manual)
        wait(channel,"exists == true AND isEnabled == true")
        XCTAssertNotEqual(channel.value as? String,"640000")
    }

    func testAdvancedDiagnosticsReturnsToSettingsWhenDisconnected() {
        let app = launch()
        let services = app.buttons["nav-services"]
        wait(services,"exists == true AND isHittable == true",timeout:8)
        tapWhenHittable(services)
        let advanced = app.buttons["service-diagnostics"]
        show(app,advanced)
        tapWhenHittable(advanced)
        show(app,app.buttons["advanced-connect"])
        tapWhenHittable(app.buttons["advanced-connect"])
        wait(app.buttons["nav-settings"],"isSelected == true")
        show(app,app.buttons["router-management"])
    }

    func testCellsSeparatesNeighborReadingFromServingAndServingHistory() {
        let app = launch(["-offline-radio","-wide-fixture","-neighbor-fixture"])
        let cells = app.buttons["nav-cells"]
        wait(cells,"exists == true AND isHittable == true",timeout:8)
        tapWhenHittable(cells)
        // Cells open on the neighboring list, scan control visible.
        wait(app.buttons["read-neighbors"],"exists == true AND isHittable == true AND isEnabled == true")
        waitStable(app,app.buttons["read-neighbors"])
        let neighborRow = app.descendants(matching:.any)["cell-row-500-160"].firstMatch
        showExists(app,neighborRow)
        retainScreenshot("rtl-cells-430pt-neighbors",anchor:neighborRow,in:app)
        // Traverse the whole lazy list so the serving row's
        // absence is proven over built content, not an unbuilt
        // cell below the fold.
        assertAbsentThroughoutList(app,app.descendants(matching:.any)["cell-row-1300-30"].firstMatch)
        tapSegment(app,identifier:"cells-list-history",label:"السجل")
        assertAbsentThroughoutList(app,neighborRow)
        tapSegment(app,identifier:"cells-history-neighbors",label:"الجوار المبلّغ عنه")
        showExists(app,app.descendants(matching:.any)["cell-row-500-160"].firstMatch)
    }

    func testNeighborScanShowsSeparateReadingsAfterTapping() {
        let app = launch(["-offline-radio","-wide-fixture","-neighbor-scan-fixture"])
        let cells = app.buttons["nav-cells"]
        wait(cells,"exists == true AND isHittable == true",timeout:8)
        tapWhenHittable(cells)
        let first = app.descendants(matching:.any)["cell-row-500-160"].firstMatch
        let second = app.descendants(matching:.any)["cell-row-38650-320"].firstMatch
        // Absence before the cells screen builds proves nothing:
        // the empty-state label is shown only when the row list
        // is empty, so it proves both rows absent pre-scan.
        wait(app.buttons["read-neighbors"],"exists == true AND isHittable == true AND isEnabled == true")
        showExists(app,app.staticTexts["لا توجد بيانات مطابقة"])
        XCTAssertFalse(first.exists)
        XCTAssertFalse(second.exists)
        show(app,app.buttons["read-neighbors"])
        // The scan evidence expires 78s after the tap, so the
        // absence traversal below must finish by tap+70s while
        // the rows it is checked against are still live. The
        // clock starts just before the tap, making the deadline
        // conservative rather than later than the real tap+70s.
        let scanTappedAt = Date()
        tapWhenHittable(app.buttons["read-neighbors"])
        showExists(app,first)
        // Lazy rows below the fold are not built until scrolled
        // near; existence cannot be awaited in place.
        showExists(app,second)
        assertAbsentThroughoutList(app,app.descendants(matching:.any)["cell-row-1300-30"].firstMatch)
        XCTAssertLessThan(Date().timeIntervalSince(scanTappedAt),70,
                          "absence traversal finished after scan tap + 70s; evidence expires at +78s")
        showExists(app,app.staticTexts["neighbor-scan-results"])
    }

    func testLTEWithoutBandShowsMeasuredSignal() {
        let app = launch(["-offline-radio","-missing-lte-band"])
        useProfessional(app)
        showExists(app,app.staticTexts["signal-4G"])
        showExists(app,app.staticTexts["signal-4G-band-unknown"])
        showExists(app,app.staticTexts["signal-4G-RSRP"])
        showExists(app,app.staticTexts["signal-4G-SINR"])
    }

    func testOpenAndDismissRouterEditor() {
        let app = launch()
        openBands(app)
        let add = app.buttons["router-connect-or-add"]
        show(app,add)
        // On a clean simulator the only action here is Add Router; never send a request.
        XCTAssertTrue(add.label.contains("إضافة راوتر"))
        tapWhenHittable(add)
        let cancel = app.buttons["editor-cancel"]
        wait(cancel,"exists == true AND isHittable == true",timeout:10)
        tapWhenHittable(cancel)
        wait(cancel,"exists == false")
        wait(add,"isHittable == true")
    }
    func testHomeBoardShowsBothBandGridsAndApplyIsGatedOffline() {
        let app = launch(["-offline-radio","-wide-fixture","-band-fixture"])
        wait(app.buttons["nav-home"],"exists == true AND isHittable == true",timeout:8)
        show(app,app.buttons["band-home-B3"])
        // Stage a valid draft first, so the disabled apply below
        // proves the session gate, not an empty selection.
        tapWhenHittable(app.buttons["band-home-B3"])
        wait(app.buttons["band-home-B3"],"isSelected == true")
        show(app,app.buttons["band-home-n78"])
        show(app,app.buttons["home-apply-draft"])
        // No confirmed session offline: apply must not open the sheet.
        wait(app.buttons["home-apply-draft"],"exists == true AND isEnabled == false")
        show(app,app.buttons["home-bands-full"])
        wait(app.buttons["confirm-apply-bands"],"exists == false")
        assertNoAlert(app)
    }

    func testServicesAndSettingsScreensExist() {
        let app = launch(["-offline-radio","-wide-fixture"])
        let services = app.buttons["nav-services"]
        wait(services,"exists == true AND isHittable == true",timeout:8)
        tapWhenHittable(services)
        showExists(app,app.descendants(matching:.any)["services-title"].firstMatch)
        show(app,app.buttons["services-restart-router"])
        retainScreenshot("rtl-services-430pt",anchor:app.buttons["services-restart-router"],in:app)
        wait(app.buttons["services-restart-router"],"exists == true AND isEnabled == false")
        tapWhenHittable(app.buttons["nav-settings"])
        showExists(app,app.descendants(matching:.any)["settings-title"].firstMatch)
        let sessionTitle = app.descendants(matching:.any)["session-title"].firstMatch
        showExists(app,sessionTitle)
        retainScreenshot("rtl-settings-430pt",anchor:sessionTitle,in:app)
    }

    func testAdvancedTabDoesNotWriteWithoutRouter() {
        let app = launch()
        let services = app.buttons["nav-services"]
        wait(services,"exists == true AND isHittable == true",timeout:10)
        tapWhenHittable(services)
        // Restart is visible but must stay disabled without a router.
        show(app,app.buttons["services-restart-router"])
        wait(app.buttons["services-restart-router"],"exists == true AND isEnabled == false")
        show(app,app.buttons["diagnostics-connect"])
        tapWhenHittable(app.buttons["diagnostics-connect"])
        show(app,app.buttons["router-add-settings"])
    }

    func testBandSpeedTileOpensSpeedSection() {
        let app = launch(["-offline-radio","-wide-fixture"])
        // band-speed is a tile in the band manager (RadioViews),
        // not on the home board; searching for it at home can
        // never succeed.
        openBands(app)
        show(app,app.buttons["band-speed"])
        tapWhenHittable(app.buttons["band-speed"])
        let speed = app.buttons["gaming-section-speed"]
        show(app,speed)
        wait(speed,"isSelected == true")
        show(app,app.buttons["speedtest-start"])
        wait(app.buttons["speedtest-start"],"exists == true AND isEnabled == false")
        showExists(app,app.descendants(matching:.any)["gaming-lock-reason-speed"].firstMatch)
    }

    func testServicesSpeedAndGamingEntriesOpenTheirSections() {
        let app = launch(["-offline-radio","-wide-fixture"])
        let services = app.buttons["nav-services"]
        wait(services,"exists == true AND isHittable == true",timeout:8)
        tapWhenHittable(services)
        show(app,app.buttons["service-speed"])
        tapWhenHittable(app.buttons["service-speed"])
        let speed = app.buttons["gaming-section-speed"]
        show(app,speed)
        wait(speed,"isSelected == true")
        tapWhenHittable(app.navigationBars.buttons.firstMatch)
        wait(app.buttons["gaming-section-speed"],"exists == false")
        show(app,app.buttons["service-gaming-ping"])
        tapWhenHittable(app.buttons["service-gaming-ping"])
        // GamingCenterView's initialSection defaults to .ping
        // and service-gaming-ping passes .ping explicitly, so no
        // observable state distinguishes routed-to-ping from the
        // default; the selected section plus ping-only controls
        // below are the strongest proof the code allows.
        let ping = app.buttons["gaming-section-ping"]
        show(app,ping)
        wait(ping,"isSelected == true")
        show(app,app.buttons["gaming-start"])
        wait(app.buttons["gaming-start"],"exists == true AND isEnabled == false")
        showExists(app,app.descendants(matching:.any)["gaming-lock-reason-ping"].firstMatch)
    }

    func testGamingSectionsKeepStateAndCardsAreTappable() {
        let app = launch(["-offline-radio","-wide-fixture"])
        let services = app.buttons["nav-services"]
        wait(services,"exists == true AND isHittable == true",timeout:8)
        tapWhenHittable(services)
        show(app,app.buttons["service-gaming-ping"])
        tapWhenHittable(app.buttons["service-gaming-ping"])
        let picker = app.buttons["gaming-game-picker"]
        show(app,picker)
        // First listed game by default, never a hardcoded Fortnite.
        XCTAssertTrue(picker.label.contains("Valorant"),picker.label)
        show(app,app.buttons["gaming-section-servers"])
        tapWhenHittable(app.buttons["gaming-section-servers"])
        wait(app.buttons["gaming-section-servers"],"isSelected == true")
        show(app,app.buttons["servers-city-riyadh"])
        tapWhenHittable(app.buttons["servers-city-riyadh"])
        showExists(app,app.descendants(matching:.any)["servers-city-detail"].firstMatch)
        show(app,app.buttons["servers-entry-fortnite-bah"])
        tapWhenHittable(app.buttons["servers-entry-fortnite-bah"])
        wait(app.buttons["gaming-section-ping"],"isSelected == true")
        XCTAssertTrue(app.buttons["gaming-game-picker"].label.contains("Fortnite"))
        // Switching away and back keeps the chosen game. The section
        // buttons sit above the deep scroll position reached for the
        // server entry, so scroll each back into the safe band first;
        // tapping an off-screen section button only times out.
        show(app,app.buttons["gaming-section-speed"])
        tapWhenHittable(app.buttons["gaming-section-speed"])
        wait(app.buttons["gaming-section-speed"],"isSelected == true")
        show(app,app.buttons["gaming-section-ping"])
        tapWhenHittable(app.buttons["gaming-section-ping"])
        wait(app.buttons["gaming-section-ping"],"isSelected == true")
        XCTAssertTrue(app.buttons["gaming-game-picker"].label.contains("Fortnite"))
        // One-method targets show a fact, not a one-option switch.
        showExists(app,app.descendants(matching:.any)["gaming-method-single"].firstMatch)
    }

}
