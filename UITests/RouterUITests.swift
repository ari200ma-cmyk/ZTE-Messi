import XCTest

final class RouterUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        // Every geometry and screenshot claim in this suite is a
        // portrait claim; a device left rotated by an earlier
        // test or run would silently change the chrome band and
        // the pinned scroll positions instead of failing loudly.
        XCUIDevice.shared.orientation = .portrait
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

    // Label/value predicates instead of instantaneous reads: the
    // accessibility tree can lag the state change that a preceding
    // wait already proved, so a single read races that lag.
    private func waitLabel(_ element:XCUIElement,_ predicate:String,_ text:String,
                           timeout:TimeInterval = 5,
                           file:StaticString = #filePath,line:UInt = #line) {
        XCTAssertTrue(waitBool(element,NSPredicate(format:predicate,text),timeout:timeout),
                      "timed out waiting for label \(predicate) \(text) on \(element)",
                      file:file,line:line)
    }

    private func waitValueNotEqual(_ element:XCUIElement,_ value:String,
                                   timeout:TimeInterval = 5,
                                   file:StaticString = #filePath,line:UInt = #line) {
        XCTAssertTrue(waitBool(element,NSPredicate(format:"value != %@",value),timeout:timeout),
                      "value stayed \(value) on \(element)",file:file,line:line)
    }

    // Absence over a window, not at an instant: an inverted wait
    // fails the moment the element appears, so an asynchronous
    // presentation right after the action cannot slip past a
    // single exists == false read.
    private func assertAbsentThroughout(_ element:XCUIElement,timeout:TimeInterval = 1.2,
                                        file:StaticString = #filePath,line:UInt = #line) {
        let exp = expectation(for:NSPredicate(format:"exists == true"),evaluatedWith:element)
        exp.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for:[exp],timeout:timeout),.timedOut,
                       "element appeared during absence window: \(element)",
                       file:file,line:line)
    }

    // Two consecutive identical frame sets (bounded) before any
    // multi-element geometry comparison, so the comparison reads
    // resting positions rather than a mid-layout sample.
    @discardableResult
    private func waitStableFrames(_ elements:[XCUIElement],
                                  file:StaticString = #filePath,line:UInt = #line) -> [CGRect] {
        var previous = elements.map { $0.frame }
        for _ in 0..<12 {
            settle(0.25)
            let current = elements.map { $0.frame }
            if current == previous { return current }
            previous = current
        }
        XCTFail("frames never stabilized for geometry comparison",file:file,line:line)
        return previous
    }

    private func tapWhenHittable(_ element:XCUIElement,timeout:TimeInterval = 8,
                                 file:StaticString = #filePath,line:UInt = #line) {
        // Hittable is not tappable while disabled: a disabled
        // control still reports hittable, and the tap is swallowed
        // without the state change the caller then waits for.
        wait(element,"isHittable == true AND isEnabled == true",timeout:timeout,file:file,line:line)
        // A tap landing while scroll momentum or a layout shift is
        // still moving the element is consumed stopping the scroll
        // (or lands on whatever slid under the point) and the
        // navigation never happens. Wait for a stable frame first.
        var previous = element.frame
        var stable = false
        for _ in 0..<10 {
            settle(0.3)
            let current = element.frame
            if current == previous && element.isHittable && element.isEnabled { stable = true; break }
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

    // Actual chrome edge without the tap-safety margin: a frame
    // ending flush at a bar's top edge is wholly visible even
    // though it rests inside chromeBottom's 8pt margin.
    private func chromeBottomEdge(_ app:XCUIApplication) -> CGFloat {
        var bottom = app.frame.maxY
        for id in ["nav-home","band-action-bar"] {
            let bar = app.descendants(matching:.any)[id].firstMatch
            if bar.exists && bar.frame.minY > app.frame.height / 2 {
                bottom = min(bottom,bar.frame.minY)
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

    // Screenshot anchor visibility: when the anchor's frame fits
    // inside the chrome band at all, a screenshot claiming to show
    // it must show it whole, not half under a bar; only an anchor
    // taller/wider than the band falls back to substantial
    // visibility, since whole-frame containment is then impossible.
    private func anchorVisible(_ app:XCUIApplication,_ element:XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        let top = chromeTop(app)
        let bottom = chromeBottomEdge(app)
        guard frame.height <= bottom - top && frame.width <= app.frame.width else {
            return substantiallyVisible(app,element)
        }
        return frame.minY >= top - 2 && frame.maxY <= bottom + 2 &&
            frame.minX >= app.frame.minX - 2 && frame.maxX <= app.frame.maxX + 2
    }

    // Spread sample of content frames. Scrolling moves the deep
    // samples (or builds/unbuilds lazy ones); two consecutive
    // drags that move none of them prove the scroll reached its
    // end in that direction, so searches reverse early instead
    // of exhausting their swipe budget against a resting list.
    // Identity key, not frame alone: a lazy row unbuilt and a
    // different row built at the same frame is movement, and the
    // same row at a new frame is movement; frame-only samples
    // cannot tell the first from rest.
    private struct FingerprintKey:Equatable {
        let identifier:String
        let label:String
        let frame:CGRect
    }

    private func contentFingerprint(_ app:XCUIApplication) -> [FingerprintKey] {
        // One targeted query over named content identifiers
        // instead of resolving every button and static text in
        // the hierarchy on each sample: the fingerprint is taken
        // after every drag, so its cost multiplies across every
        // traversal. The list spreads several anchors over each
        // screen the drags run on (home, bands, aiming, settings,
        // services, cells, gaming) plus the dynamic row families
        // confirmed in the app source (cell-row-*, servers-entry-*,
        // signal-*, aim-*), so a deep scroll position still has
        // sampled content built around it. Chrome is excluded by
        // construction: no nav-* and no band action bar children,
        // which never scroll with the content and would only
        // dilute the movement signal. Semantics are unchanged:
        // scrolling moves the sampled frames, a lazy row building
        // or unbuilding changes the sampled identities, and a
        // relabelled row changes its key.
        let identifiers = [
            "home-status","home-display","home-aim","home-bands-full",
            "home-apply-draft","home-probe","home-fixture-note",
            "home-cells","home-services","home-devices-settings",
            "home-quality-primary","home-active-radios",
            "dual-lte-band","dual-nr-band",
            "band-generation-4G","band-generation-5G","band-B1","band-B8",
            "band-auto","band-presets","select-all","edit-configured-mask",
            "band-speed","band-extra-bands","band-all-carriers",
            "band-tools-menu","router-connect-or-add",
            "aim-header-4G","aim-header-5G","aim-empty","aim-start-stop",
            "aim-best-rsrp","aim-guidance-note","aim-hero-rsrp",
            "aim-window-picker","aim-secondaries-toggle",
            "settings-title","session-title","settings-privacy",
            "router-management","router-add-settings","wan-connect",
            "advanced-traffic-title","advanced-connect",
            "administration-state","administration-wifi",
            "administration-network-apn","administration-security",
            "administration-maintenance","read-administration",
            "capability-check","dns-primary","bridge-enable",
            "lte-lock-prefill","nr-lock-prefill","nr-lock-current",
            "nr-lock-manual","nr-lock-switch-fixture","nr-lock-apply",
            "open-local-router-page",
            "services-title","services-restart-router","service-speed",
            "service-gaming-ping","service-diagnostics","diagnostics-connect",
            "service-aiming","service-bands","service-cells",
            "service-controls","service-dns","service-mode",
            "read-neighbors","cells-empty","cells-history-note",
            "cells-sort-picker","cells-metric-picker","cells-match-count",
            "neighbor-scan-results",
            "gaming-section-ping","gaming-section-speed",
            "gaming-section-servers","gaming-game-picker","gaming-start",
            "gaming-target-picker","gaming-method-picker",
            "gaming-history-disclosure","servers-method-picker",
            "speedtest-start","servers-city-riyadh","servers-city-detail",
            "gaming-method-single"
        ]
        let query = app.descendants(matching:.any).matching(NSPredicate(
            format:"identifier IN %@ OR identifier BEGINSWITH %@ OR identifier BEGINSWITH %@ OR identifier BEGINSWITH %@ OR identifier BEGINSWITH %@ OR identifier BEGINSWITH %@",
            identifiers,"cell-row-","servers-entry-","band-home-",
            "signal-","aim-plot-"))
        // Sorted by identity so the movement comparison pairs the
        // same element across samples even if hierarchy order
        // shifts while lazy rows build and unbuild around it.
        return query.allElementsBoundByIndex
            .filter { $0.exists }
            .map { FingerprintKey(identifier:$0.identifier,
                                  label:$0.label,frame:$0.frame) }
            .sorted { ($0.identifier,$0.label,$0.frame.minY,$0.frame.minX) <
                ($1.identifier,$1.label,$1.frame.minY,$1.frame.minX) }
    }

    // One sampled key may legitimately change at rest (the
    // neighbor-scan timer text relabelling/resizing every second);
    // scrolling moves many sampled keys at once. The tolerance is
    // unchanged now that labels are part of the key, so live text
    // alone still does not read as movement.
    private func fingerprintMoved(_ before:[FingerprintKey],_ after:[FingerprintKey]) -> Bool {
        if before.count != after.count { return true }
        let differing = zip(before,after).filter { $0 != $1 }.count
        return differing > (before.count > 2 ? 1 : 0)
    }

    private func dragContent(_ app:XCUIApplication,down:Bool) {
        // Controlled drag, not a flick: a bounded velocity and a
        // hold before release kill the scroll momentum, so the
        // content rests where the drag put it instead of coasting
        // a lazy row through its build window and out again
        // between two checks. The step stays a fifth of the
        // height so the existing drag budgets still reach the
        // deep ends of the lists; the hold replaces part of the
        // old settle, so a drag is not materially slower.
        let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:down ? 0.40 : 0.60))
        start.press(forDuration:0.05,
                    thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:down ? 0.60 : 0.40)),
                    withVelocity:XCUIGestureVelocity(rawValue:400),
                    thenHoldForDuration:0.15)
        settle(0.15)
    }

    // Bounded wait for the sampled content to rest: two samples
    // that do not count as moved under the same tolerance the
    // movement rule uses, so one live label ticking does not hold
    // the wait open. The rested flag travels with the sample: an
    // unrested sample returned as if it were resting would let a
    // caller trust an absence check taken mid-momentum, so the
    // caller must assert rest or keep waiting, never proceed on
    // a moving sample silently.
    @discardableResult
    private func waitStableFingerprint(_ app:XCUIApplication)
        -> (sample:[FingerprintKey],rested:Bool) {
        var previous = contentFingerprint(app)
        for _ in 0..<8 {
            settle(0.25)
            let current = contentFingerprint(app)
            if !fingerprintMoved(previous,current) { return (current,true) }
            previous = current
        }
        return (previous,false)
    }

    // Scroll-search without asserting: a lazy element below the
    // fold does not exist until scrolled near, so existence at
    // rest cannot decide between query spellings. Drag downward
    // first, then back upward, reversing early when drags stop
    // moving content; report whether the element was ever built.
    private func scrollSearch(_ app:XCUIApplication,_ element:XCUIElement,
                              upFirst:Bool = false) -> Bool {
        if element.exists { return true }
        for searchingUp in (upFirst ? [true,false] : [false,true]) {
            var unchangedDrags = 0
            var lastFingerprint = contentFingerprint(app)
            for _ in 0..<24 {
                if element.exists { return true }
                dragContent(app,down:searchingUp)
                if element.exists { return true }
                let fingerprint = contentFingerprint(app)
                if fingerprintMoved(lastFingerprint,fingerprint) {
                    unchangedDrags = 0
                } else {
                    unchangedDrags += 1
                }
                lastFingerprint = fingerprint
                if unchangedDrags >= 2 { break }
            }
        }
        return element.exists
    }

    private func waitStable(_ app:XCUIApplication,_ element:XCUIElement,
                            screenshotAnchor:Bool = false,
                            file:StaticString = #filePath,line:UInt = #line) {
        // Frame stability alone is not visibility: an element can
        // rest stably off-screen or under the floating bar while a
        // screenshot claims to show it. Scroll it into the chrome
        // band first, then require the same frame after a settle.
        // A screenshot anchor that fits the band must rest whole
        // inside it, so its scroll target is the stricter check.
        showExists(app,element,screenshotAnchor:screenshotAnchor,file:file,line:line)
        let visible = screenshotAnchor ? anchorVisible(app,element)
            : substantiallyVisible(app,element)
        let frame = element.frame
        settle(0.3)
        XCTAssertTrue(visible && element.frame == frame &&
                      (screenshotAnchor ? anchorVisible(app,element)
                                        : substantiallyVisible(app,element)),
                      "anchor never became visible and stable before screenshot",
                      file:file,line:line)
    }

    private func retainScreenshot(_ name:String,anchor:XCUIElement,in app:XCUIApplication,
                                  file:StaticString = #filePath,line:UInt = #line) {
        // The anchor is the element the snapshot claims to show.
        // Every decisive check runs before the capture it vouches
        // for: foreground, anchor visible (whole when it fits the
        // chrome band) at a stable frame, and no alert, sheet,
        // menu, popover or keyboard presented.
        XCTAssertEqual(app.state,.runningForeground,file:file,line:line)
        waitStable(app,anchor,screenshotAnchor:true,file:file,line:line)
        assertNoAlert(app,file:file,line:line)
        // Unified stability gate for every snapshot: capture only
        // after two consecutive screenshots are identical, so a
        // fixed settle delay is never the sole evidence that
        // scrolling, layout shifts and async state have landed.
        // The anchor frame must be identical before and after
        // each capture and across the identical pair, so the
        // retained shot is the resting layout it claims to show.
        // Instantaneous presentation check, distinct from the
        // assertNoAlert windows before and after the loop: a
        // sheet, menu or keyboard presented during the capture
        // loop and dismissed before the final window would
        // otherwise be baked into the retained pixels while both
        // window checks pass.
        func noPresentation() -> Bool {
            [app.alerts,app.sheets,app.menus,app.popovers,app.keyboards]
                .allSatisfy { !$0.firstMatch.exists }
        }
        func capture() -> (shot:XCUIScreenshot,frame:CGRect,resting:Bool) {
            let before = anchor.frame
            let shot = app.screenshot()
            let after = anchor.frame
            // Resting requires no presentation at this capture's
            // instant, so both screenshots of the accepted
            // identical pair are individually vouched clear, not
            // just the moments around the loop.
            return (shot,after,before == after && anchorVisible(app,anchor) &&
                    app.state == .runningForeground && noPresentation())
        }
        var previous = capture()
        var shot = previous.shot
        var anchorFrame = previous.frame
        var stable = false
        for _ in 0..<12 {
            settle(0.3)
            let current = capture()
            if current.resting && previous.resting &&
                current.frame == previous.frame &&
                current.shot.pngRepresentation == previous.shot.pngRepresentation {
                shot = current.shot; anchorFrame = current.frame; stable = true; break
            }
            previous = current
        }
        // Never retain an unstable frame as snapshot evidence, and
        // attach the very screenshot that passed the comparison,
        // not a third capture taken after it.
        XCTAssertTrue(stable,"screenshot never stabilized: " + name,file:file,line:line)
        // Final decisive verification before retaining: same
        // anchor frame as the captured pair, still visible, app
        // foreground, nothing presented over it.
        XCTAssertEqual(app.state,.runningForeground,file:file,line:line)
        XCTAssertTrue(anchorVisible(app,anchor) && anchor.frame == anchorFrame,
                      "screenshot anchor not visible/stable: " + name,
                      file:file,line:line)
        assertNoAlert(app,file:file,line:line)
        XCTAssertEqual(anchor.frame,anchorFrame,
                       "anchor moved after final verification: " + name,
                       file:file,line:line)
        let image = XCTAttachment(screenshot:shot)
        image.name = name
        image.lifetime = .keepAlways
        add(image)
        // Diagnostic only after retaining: the retained shot was
        // already vouched for above, and a layout change landing
        // after add() says nothing about the captured pixels, so
        // it must not fail an otherwise sound screenshot.
        XCTContext.runActivity(named:"post-retain anchor state: " + name) { _ in
            let visible = anchorVisible(app,anchor)
            let frame = anchor.frame
            if !visible || frame != anchorFrame || app.state != .runningForeground {
                print("post-retain diagnostic \(name): visible=\(visible) " +
                      "frame=\(frame) captured=\(anchorFrame) state=\(app.state.rawValue)")
            }
        }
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
        // neither the element nor the content fingerprint, and
        // only while the element's center still rests inside the
        // safe band. A center under the floating bar means the
        // caller's tap lands on the bar, not the element, however
        // proven the end of the list is. Any other resting
        // position must satisfy maxY <= safeBottom.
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
                        element.frame.midY <= chromeBottom(app) &&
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
        // below the top chrome with proven end-of-content and its
        // center still inside the safe band. Anything else means
        // the caller would tap under a bar; fail here, at the
        // caller's line, instead of chasing a phantom tap.
        XCTAssertTrue(inSafeBand() ||
            (acceptedAtEnd && element.frame.minY >= chromeTop(app) &&
             element.frame.midY <= chromeBottom(app)),
            "element never reached the safe band: \(element)",file:file,line:line)
    }

    private func showExists(_ app:XCUIApplication,_ element:XCUIElement,
                            screenshotAnchor:Bool = false,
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
        // A screenshot anchor that fits the chrome band must rest
        // whole inside it; other content keeps the substantial
        // standard, since a row at the list's end may never clear
        // the floating bar entirely.
        func visible() -> Bool {
            screenshotAnchor ? anchorVisible(app,element)
                : substantiallyVisible(app,element)
        }
        func stableVisible() -> Bool {
            guard visible() else { return false }
            var previous = element.frame
            for _ in 0..<10 {
                settle(0.3)
                let current = element.frame
                if current == previous { return visible() }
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
                                            identifierPrefix:String? = nil,
                                            file:StaticString = #filePath,line:UInt = #line) {
        // A prefix check catches siblings the exact identifier
        // misses (aim-header-5G-* variants of an NR header that
        // must not exist at all in an LTE-only reading).
        func assertAbsent(_ phase:String) {
            XCTAssertFalse(element.exists,
                           "element present \(phase): \(element)",
                           file:file,line:line)
            if let identifierPrefix {
                let matches = app.descendants(matching:.any)
                    .matching(NSPredicate(format:"identifier BEGINSWITH %@",identifierPrefix))
                XCTAssertEqual(matches.count,0,
                               "elements with identifier prefix \(identifierPrefix) present \(phase)",
                               file:file,line:line)
            }
        }
        // A sample that never rested is not evidence: keep
        // waiting (bounded retries of the bounded wait) and fail
        // loudly if the content still has not rested, instead of
        // checking absence against a moving list.
        func restedFingerprint(_ phase:String) -> [FingerprintKey] {
            var result = waitStableFingerprint(app)
            for _ in 0..<2 where !result.rested {
                result = waitStableFingerprint(app)
            }
            XCTAssertTrue(result.rested,
                          "content never rested \(phase); absence check would be mid-momentum",
                          file:file,line:line)
            return result.sample
        }
        for down in [true,false] {
            var unchangedDrags = 0
            var reachedEnd = false
            for _ in 0..<40 {
                // Absence is checked only at a resting position:
                // mid-momentum a lazy row can be unbuilt between
                // build windows, so wait (bounded) for the sampled
                // frames to rest before trusting the check, and
                // check again after the drag at its resting
                // position rather than only before the next one.
                let resting = restedFingerprint("during list traversal")
                assertAbsent("during list traversal")
                dragContent(app,down:down)
                let fingerprint = restedFingerprint("after list drag")
                assertAbsent("after list drag")
                if fingerprintMoved(resting,fingerprint) {
                    unchangedDrags = 0
                } else {
                    unchangedDrags += 1
                }
                if unchangedDrags >= 2 { reachedEnd = true; break }
            }
            // Exhausting the drag budget without two drags that
            // move nothing never proved this end of the list was
            // reached, so absence over the traversed part alone
            // is not evidence about the whole list.
            XCTAssertTrue(reachedEnd,
                          "list traversal never reached its \(down ? "top" : "bottom") end",
                          file:file,line:line)
            _ = restedFingerprint("at list end")
            assertAbsent("at list end")
        }
    }

    private func assertNoAlert(_ app:XCUIApplication,
                               file:StaticString = #filePath,line:UInt = #line) {
        // An instantaneous exists check misses a presentation made
        // asynchronously right after the action. Inverted waits
        // fail the moment anything presents within the window,
        // instead of a fixed settle then a single check. Menus,
        // popovers and the keyboard count as presentations too:
        // every call site (band grid, aiming/draft, partial
        // reading, home apply gate, screenshot retention) runs
        // where none of them is legitimately up, and a menu or
        // keyboard over the content would falsify the check or
        // the screenshot just as an alert would.
        let expectations = [app.alerts,app.sheets,app.menus,app.popovers,app.keyboards].map { query in
            let exp = expectation(for:NSPredicate(format:"exists == true"),
                                  evaluatedWith:query.firstMatch)
            exp.isInverted = true
            return exp
        }
        XCTAssertEqual(XCTWaiter.wait(for:expectations,timeout:1.2),.timedOut,
                       "alert, sheet, menu, popover or keyboard presented",
                       file:file,line:line)
    }

    private func openBands(_ app:XCUIApplication,
                           requireDestinationHittable:Bool = true) {
        // Bands live on the home board; the full manager (presets,
        // favorites, joint apply) is pushed from there. Without
        // fixtures the first Wi-Fi path update inserts a status
        // line and shifts the board while it is being scrolled, so
        // a single tap can miss the link; retry only while the
        // destination has not appeared.
        // Capture fixtures pin the manager's scroll position on
        // appear, which can leave band-generation-4G built above
        // the viewport and unhittable at the very position the
        // screenshot must keep. Requiring it hittable there races
        // the pin: show() scrolls the pinned position away to
        // reach it. The capture path therefore proves the push by
        // existence alone and never scrolls the destination into
        // the band; it is only for a fresh launch, where a built
        // destination cannot be another tab's stack. Every other
        // caller keeps the hittable proof by default.
        let destination = app.buttons["band-generation-4G"]
        func destinationInBand() -> Bool {
            destination.exists && destination.isHittable &&
                destination.frame.minY >= chromeTop(app) &&
                destination.frame.maxY <= chromeBottom(app)
        }
        func scrollDestinationIfRequired() {
            if requireDestinationHittable && !destinationInBand() {
                show(app,destination)
            }
        }
        // Built in another tab's stack is not open: only a hittable
        // destination proves the manager is on screen. Hittable
        // but resting outside the chrome band still needs the
        // scroll that brings it whole into the band.
        if destination.exists &&
            (destination.isHittable || !requireDestinationHittable) {
            scrollDestinationIfRequired()
            return
        }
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
            if destinationInBand() { return }
            if !requireDestinationHittable && destination.exists { return }
            let full = app.buttons["home-bands-full"]
            // Only a tap we actually made can have pushed the
            // manager. Before any tap, a missing link is a lazy
            // view below the fold: scroll to it, never wait for a
            // destination nobody navigated to. After a tap, a
            // built destination resting outside the band is
            // scrolled into it directly (unless this is the
            // capture path, which must not disturb the pin); the
            // previous screen's
            // link is only re-shown when it is tappable again,
            // which proves the push never happened — a covered,
            // unhittable link would scroll the pushed screen
            // searching for a control that is not on it.
            if tapped {
                if destination.exists {
                    scrollDestinationIfRequired()
                    return
                }
                if !(full.exists && full.isHittable) {
                    if waitBool(destination,NSPredicate(format:"exists == true"),timeout:8) {
                        scrollDestinationIfRequired()
                        return
                    }
                    continue
                }
            }
            show(app,full)
            tapWhenHittable(full)
            tapped = true
            let proved = requireDestinationHittable
                ? waitBool(destination,NSPredicate(format:"exists == true AND isHittable == true"),timeout:6)
                : waitBool(destination,NSPredicate(format:"exists == true"),timeout:6)
            if proved {
                scrollDestinationIfRequired()
                return
            }
            if destination.exists {
                scrollDestinationIfRequired()
                return
            }
        }
        wait(destination,requireDestinationHittable
             ? "exists == true AND isHittable == true" : "exists == true",
             timeout:8)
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
        func assertMenuGone() {
            XCTAssertTrue(waitBool(app.menus.firstMatch,
                                   NSPredicate(format:"exists == false"),timeout:3),
                          "display menu never disappeared")
            XCTAssertFalse(app.menus.firstMatch.exists)
        }
        func dismissPresentedMenu() {
            let presented = app.menus.firstMatch
            guard presented.exists else { return }
            // Tap genuinely outside the presented menu's frame:
            // clamping a below-menu point to the screen edge can
            // land it back inside a tall menu, selecting or
            // scrolling it instead of dismissing. Prefer below,
            // then above, then beside; the dismissal tap is
            // consumed by the menu overlay, not the board beneath.
            let frame = presented.frame
            let point:CGPoint
            if frame.maxY + 40 <= app.frame.height - 20 {
                point = CGPoint(x:app.frame.midX,y:frame.maxY + 40)
            } else if frame.minY - 40 >= 20 {
                point = CGPoint(x:app.frame.midX,y:frame.minY - 40)
            } else if frame.minX >= 40 {
                point = CGPoint(x:20,y:app.frame.midY)
            } else {
                point = CGPoint(x:app.frame.width - 20,y:app.frame.midY)
            }
            XCTAssertFalse(frame.contains(point),
                           "menu dismissal point \(point) inside menu frame \(frame)")
            app.coordinate(withNormalizedOffset:
                CGVector(dx:point.x / app.frame.width,dy:point.y / app.frame.height)).tap()
            assertMenuGone()
        }
        for _ in 0..<3 {
            dismissPresentedMenu()
            XCTAssertTrue(menu.waitForExistence(timeout:7))
            // Earlier scrolling can leave the board anywhere; the
            // display menu sits at the top. When it is not
            // hittable, show() drags in small steps to a proven
            // resting position in the safe band instead of
            // repeated full-screen swipeDown momentum that can
            // carry the button past the band unchecked. A hittable
            // menu at the board's top needs no scroll: on a
            // compact window it can rest above chromeTop's floor
            // with nowhere further to scroll.
            if !menu.isHittable { show(app,menu) }
            tapWhenHittable(menu)
            if let item = hittableItem() {
                tapWhenHittable(item)
                // Prove the switch landed instead of assuming the
                // tap did: the presented menu must dismiss (its
                // animation can outlast the tap) and the menu
                // button must be hittable again on the rebuilt
                // board.
                assertMenuGone()
                wait(menu,"exists == true AND isHittable == true")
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
        // Prefer the accessibility identifier, queried without
        // assuming the element type SwiftUI propagates it to;
        // segmented controls do not always propagate it to the
        // segment button at all. A lazy picker below the fold is
        // not built until scrolled near, so wait and scroll-search
        // before deciding the identifier spelling is absent —
        // deciding at rest would fall back on a picker that was
        // merely unbuilt.
        let byID = app.descendants(matching:.any)[identifier].firstMatch
        let segment:XCUIElement
        if byID.waitForExistence(timeout:2) || scrollSearch(app,byID) {
            segment = byID
        } else {
            // Label fallback scoped to the intended picker, never
            // the whole hierarchy: another control can carry the
            // same Arabic label. The known pickers are named
            // explicitly; otherwise the segmented control that
            // actually contains the label is the intended one.
            let pickerID = identifier == "cells-list-history" ? "cells-list-picker"
                : identifier == "cells-history-neighbors" ? "cell-history-source" : nil
            var picker:XCUIElement? = nil
            if let pickerID {
                let named = app.descendants(matching:.any)[pickerID].firstMatch
                if named.waitForExistence(timeout:2) || scrollSearch(app,named) {
                    picker = named
                }
            }
            if picker == nil {
                picker = app.segmentedControls.allElementsBoundByIndex.first {
                    $0.descendants(matching:.any)
                        .matching(NSPredicate(format:"label == %@",label)).firstMatch.exists
                }
            }
            // Prefer the segment button inside the picker (it
            // carries the selected trait); any labelled descendant
            // is the type-agnostic fallback within the same picker.
            let scopedButton = picker?.buttons[label].firstMatch
            let scoped = (scopedButton?.exists == true) ? scopedButton
                : picker?.descendants(matching:.any)
                    .matching(NSPredicate(format:"label == %@",label)).firstMatch
            // No picker, no label search: falling back to a global
            // label match could tap a same-labelled control
            // elsewhere, so let show() fail on the identifier.
            segment = scoped ?? byID
        }
        // Scroll it into the safe band first like every other tap:
        // the picker sits below the header and summary cards, so
        // it can rest under the floating bar, where waiting for
        // hittable alone never succeeds.
        show(app,segment)
        // Counter-state first: a segment already selected proves
        // nothing about this tap, so fail rather than claim the
        // tap selected it.
        wait(segment,"isSelected == false",timeout:2)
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
        XCTAssertGreaterThanOrEqual(waitStableFrames([app.scrollViews.firstMatch])[0].width,426)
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
        wait(lte,"isSelected == true")
        wait(nr,"exists == true AND isHittable == true")
        wait(nr,"isSelected == false")
        tapWhenHittable(nr)
        wait(nr,"isSelected == true")
        wait(lte,"isSelected == false")
        tapWhenHittable(lte)
        wait(lte,"isSelected == true")
    }

    func testWideBandsShowTheAppliedMaskSeparatelyFromDraft() {
        let app = launch(["-offline-radio","-wide-fixture","-band-fixture"])
        openBands(app)
        // Common bands are ascending: B1, B3, B7, B8 across the row.
        let cards = ["B1","B3","B7","B8"].map { app.buttons["band-" + $0] }
        wait(cards[0],"exists == true AND isHittable == true",timeout:8)
        // Geometry from two consecutive identical frame sets, and
        // label/selection state by predicate waits, not samples
        // taken while the grid may still be settling.
        let cardFrames = waitStableFrames(cards)
        for (card,frame) in zip(cards,cardFrames) {
            wait(card,"exists == true AND isHittable == true")
            XCTAssertGreaterThanOrEqual(frame.height,44)
        }
        for index in 0..<(cards.count-1) {
            assertRTLRow(right:cardFrames[index],left:cardFrames[index+1])
        }
        waitLabel(cards[0],"label CONTAINS %@","مطبّق")
        waitLabel(cards[0],"label CONTAINS %@","ثانوي")
        // The draft is not seeded: applied bands are marked مطبّق
        // but nothing looks chosen until the user edits the mask.
        for card in cards { wait(card,"isSelected == false") }
        retainScreenshot("rtl-bands-430pt-applied",anchor:cards[0],in:app)
        // Each tap target is scrolled into the safe band first:
        // the screenshot scroll and the draft summary appearing
        // can leave a card or the edit button under a bar.
        show(app,app.buttons["edit-configured-mask"])
        tapWhenHittable(app.buttons["edit-configured-mask"])
        wait(cards[0],"isSelected == true")
        wait(cards[1],"isSelected == true")
        show(app,cards[0])
        tapWhenHittable(cards[0])
        wait(cards[0],"isSelected == false")
        wait(cards[1],"isSelected == true")
        waitLabel(cards[0],"label CONTAINS %@","مطبّق")
        let comparison = app.staticTexts["draft-comparison"]
        waitLabel(comparison,"label CONTAINS %@","مختلفة")
        waitLabel(app.staticTexts["draft-bands"],"label == %@","B3")
        show(app,cards[0])
        tapWhenHittable(cards[0])
        wait(cards[0],"isSelected == true")
        waitLabel(comparison,"label CONTAINS %@","يطابق")
        show(app,cards[1])
        tapWhenHittable(cards[1])
        wait(cards[1],"isSelected == false")
        wait(cards[0],"isSelected == true")
        waitLabel(app.staticTexts["draft-bands"],"label == %@","B1")
        waitLabel(cards[1],"label CONTAINS %@","أساسي")
        waitLabel(cards[0],"label CONTAINS %@","ثانوي")
        waitLabel(cards[0],"label CONTAINS %@","مطبّق")
        waitLabel(cards[1],"label CONTAINS %@","مطبّق")
    }

    func testArabicRTLAndAccessibilitySizeBandGrid() {
        let app = launch(["-offline-radio","-ui-toolkit-large-type"])
        openBands(app)

        let lte = app.buttons["band-generation-4G"]
        let nr = app.buttons["band-generation-5G"]
        wait(lte,"exists == true AND isHittable == true",timeout:10)
        wait(nr,"exists == true AND isHittable == true")
        wait(lte,"isSelected == true")
        wait(app.buttons["nav-home"],"isSelected == true")
        let generationFrames = waitStableFrames([lte,nr])
        XCTAssertGreaterThan(generationFrames[0].midX,generationFrames[1].midX)

        let first = app.buttons["band-B1"]
        let second = app.buttons["band-B3"]
        let third = app.buttons["band-B7"]
        let fourth = app.buttons["band-B8"]
        let actionBar = app.descendants(matching:.any)["band-action-bar"].firstMatch
        wait(actionBar,"exists == true")
        let actionBarFrame = waitStableFrames([actionBar])[0]
        XCTAssertTrue(app.frame.intersects(actionBarFrame))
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
        let shortcutFrames = waitStableFrames([auto,presets])
        XCTAssertGreaterThan(shortcutFrames[1].minY,shortcutFrames[0].maxY)
        XCTAssertLessThan(shortcutFrames[0].height,90)
        XCTAssertLessThan(shortcutFrames[1].height,90)

        let cards = [first,second,third,fourth]
        for _ in 0..<9 {
            if cards.allSatisfy(fullyVisible) { break }
            scrollShortDistance(cards)
        }
        XCTAssertTrue(cards.allSatisfy(fullyVisible))
        let gridFrames = waitStableFrames(cards)
        let topRight = gridFrames[0]
        let topLeft = gridFrames[1]
        let bottomRight = gridFrames[2]
        let bottomLeft = gridFrames[3]
        assertRTLRow(right:topRight,left:topLeft)
        assertRTLRow(right:bottomRight,left:bottomLeft)
        XCTAssertGreaterThanOrEqual(min(bottomRight.minY,bottomLeft.minY),max(topRight.maxY,topLeft.maxY))
        XCTAssertEqual(topRight.midX,bottomRight.midX,accuracy:2)
        XCTAssertEqual(topLeft.midX,bottomLeft.midX,accuracy:2)
        XCTAssertGreaterThanOrEqual(topRight.height,44)
        waitLabel(first,"label CONTAINS %@","B1")
        waitLabel(first,"label CONTAINS %@","نشاط")
        waitLabel(first,"NOT (label CONTAINS %@)","، نشط")
        waitLabel(second,"label CONTAINS %@","نشط")
        tapWhenHittable(first)
        wait(first,"isSelected == true")
        wait(app.buttons["apply-draft"],"exists == true AND isEnabled == false")
        assertNoAlert(app)
    }

    func testCompactBandSnapshotsAtFixedScrollPositions() {
        // The two captures are independent scenarios in one test:
        // a failure in the first must not stop the second from
        // running and reporting its own result. Restored on exit
        // so no later test inherits the relaxed setting.
        let previousContinueAfterFailure = continueAfterFailure
        continueAfterFailure = true
        defer { continueAfterFailure = previousContinueAfterFailure }
        for (argument,target,name) in [
            ("-bands-capture-shortcuts","band-auto","rtl-band-shortcuts-320pt-accessibility2"),
            // Fixture: B3 is the tallest card in its row (active
            // badge), so it pins flush to the top; B1 is vertically
            // centered beside it and sits ~5.6pt lower, which is
            // layout, not a scroll-position failure.
            ("-bands-capture-grid","band-B3","rtl-band-grid-320pt-accessibility2")
        ] {
            let app = launch(["-offline-radio","-ui-toolkit-large-type",argument])
            // Capture navigation: existence of the destination
            // proves the push; requiring it hittable would scroll
            // the fixture's pinned position away (see openBands).
            openBands(app,requireDestinationHittable:false)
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
            wait(start,"exists == true AND isHittable == true")
            // Multi-element geometry from two consecutive
            // identical frame sets: the fixture scrollTo animation
            // can still be settling inside the bounds window.
            let frames = waitStableFrames([start,scroll,actionBar,
                                           app.navigationBars.firstMatch])
            let visibleTop = max(frames[1].minY,frames[3].maxY)
            func assertFixedPosition(_ frame:CGRect) {
                XCTAssertGreaterThanOrEqual(frame.minY,visibleTop - 2)
                XCTAssertLessThanOrEqual(frame.minY,visibleTop + 26)
                XCTAssertLessThanOrEqual(frame.maxY,frames[2].minY)
            }
            let fixedFrame = frames[0]
            assertFixedPosition(fixedFrame)
            retainScreenshot(name,anchor:start,in:app)
            // Diagnostic only after retaining: the decisive
            // fixed-position proof ran before capture, and a
            // layout change after add() must not fail the sound
            // screenshot it follows.
            if start.frame != fixedFrame {
                print("post-retain diagnostic \(name): frame \(start.frame) " +
                      "captured at \(fixedFrame)")
            }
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
        // holds for an empty draft nobody touched. B1 alone does
        // not prove select-all, though: the shortcut is selected
        // only when the draft equals common + extras exactly, and
        // the draft title ("B1 + B2 + … + B48") must reach B48,
        // an extras-only band no common-only selection contains.
        wait(app.buttons["band-B1"],"isSelected == true")
        wait(select,"isSelected == true")
        waitLabel(app.staticTexts["draft-bands"],"label CONTAINS %@","B48")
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
        XCTAssertLessThanOrEqual(waitStableFrames([app.navigationBars.firstMatch])[0].width,321)
        retainScreenshot("rtl-antenna-320pt-partial-reading",
                         anchor:app.staticTexts["aim-missing-RSSI"],in:app)
        assertNoAlert(app)
    }

    func testConflictingNRQualityAndLTEOnlyHistory() {
        // The two scenarios are independent: a failure in the
        // conflict scenario must not stop the LTE-only scenario
        // from running and reporting its own result. Restored on
        // exit so no later test inherits the relaxed setting.
        let previousContinueAfterFailure = continueAfterFailure
        continueAfterFailure = true
        defer { continueAfterFailure = previousContinueAfterFailure }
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
                // Zero elements whose identifier even begins with
                // aim-header-5G, not just the exact header: an
                // NR variant header would falsify LTE-only too.
                assertAbsentThroughoutList(app,app.staticTexts["aim-header-5G"],
                                           identifierPrefix:"aim-header-5G")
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
        waitLabel(lteBand,"label == %@",lte)
        waitLabel(nrBand,"label == %@",nr)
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
        show(app,devices)
        // Counter-state: nav-settings is already selected before
        // the tap, so its selection afterwards proves nothing.
        // The destination itself is the proof — the devices list
        // (router-add-settings) is covered and unhittable while
        // the management screen is pushed, and must become the
        // hittable screen the tap returns to, with the pushed
        // screen's connect button gone.
        wait(app.buttons["nav-settings"],"isSelected == true")
        wait(app.buttons["router-add-settings"],"isHittable == false")
        tapWhenHittable(devices)
        wait(devices,"exists == false")
        show(app,app.buttons["router-add-settings"])
        wait(app.buttons["router-add-settings"],
             "exists == true AND isHittable == true AND isEnabled == true")
        wait(app.buttons["nav-settings"],"isSelected == true")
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
        // Type-agnostic query, decided only after waiting and
        // scroll-searching: the link sits deep in the panel, so
        // an instantaneous exists check on one assumed type
        // (button vs link) decides on an unbuilt lazy row.
        let localPage = app.descendants(matching:.any)["open-local-router-page"].firstMatch
        if !localPage.waitForExistence(timeout:2) {
            XCTAssertTrue(scrollSearch(app,localPage),
                          "open-local-router-page never built during scroll search")
        }
        show(app,localPage)
        show(app,app.buttons["read-administration"])
        wait(app.buttons["read-administration"],"exists == true AND isHittable == true AND isEnabled == true")
        // The panel reads administration fields asynchronously and
        // inserts its state message, shifting the layout; capturing
        // before it lands races the runner's scheduling. Existence
        // of the message is not its final state: offline, the
        // fixture has no RouterAPI, so the read ends with the
        // connect-first message.
        let state = app.staticTexts["administration-state"]
        XCTAssertTrue(state.waitForExistence(timeout:10))
        waitLabel(state,"label == %@","اتصل بالراوتر أولًا لقراءة إعدادات الإدارة.",timeout:10)
        assertAbsentThroughout(app.staticTexts.matching(
            NSPredicate(format:"label == %@","جارٍ قراءة إعدادات الراوتر…")).firstMatch)
        assertAbsentThroughout(app.descendants(matching:.any)["administration-notice"].firstMatch)
        waitStable(app,state)
        retainScreenshot("rtl-admin-430pt-settings",anchor:state,in:app)
        // The test's name promises controls: capability-check is
        // the first control of the controls card below the panel,
        // so reaching it proves that card actually opened.
        showExists(app,app.buttons["capability-check"])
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
        waitValue(channel,"640000")
        wait(channel,"exists == true AND isEnabled == false")
        // Counter-state for the changed gate: nr-lock-apply is
        // also disabled by canApply/command validity, so its
        // disabled state after the switch isolates nothing.
        // nr-lock-scs is disabled by `changed` alone, and the
        // prefilled draft matches the fixture cell, so it must
        // start enabled and disable only when the cell changes.
        let scs = app.textFields["nr-lock-scs"]
        wait(scs,"exists == true AND isEnabled == true")
        let change = app.buttons["nr-lock-switch-fixture"]
        show(app,change)
        tapWhenHittable(change)
        showExists(app,app.descendants(matching:.any)["nr-lock-changed"].firstMatch)
        wait(scs,"exists == true AND isEnabled == false")
        wait(app.buttons["nr-lock-apply"],"exists == true AND isEnabled == false")
        waitValue(channel,"640000")
        let manual = app.buttons["nr-lock-manual"]
        show(app,manual)
        tapWhenHittable(manual)
        wait(channel,"exists == true AND isEnabled == true")
        waitValueNotEqual(channel,"640000")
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
        wait(app.buttons["nav-settings"],"isSelected == false")
        tapWhenHittable(app.buttons["advanced-connect"])
        wait(app.buttons["advanced-connect"],"exists == false")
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
        // Anchor the absence to the serving-history section
        // itself: cells-history-note exists only in section 2,
        // so the traversal below is proven to run over that
        // list, not over whatever screen the segment left up.
        showExists(app,app.staticTexts["cells-history-note"])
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
        // the empty state is shown only when the row list is
        // empty, so it proves both rows absent pre-scan. Query
        // it by identifier: its accessibility label is
        // "قائمة الخلايا: لا توجد بيانات مطابقة", not the text.
        wait(app.buttons["read-neighbors"],"exists == true AND isHittable == true AND isEnabled == true")
        showExists(app,app.staticTexts["cells-empty"])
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
        // Prove the scan's own result label and count before the
        // absence traversal, not only after it: the traversal is
        // evidence about live scan rows only while the results
        // line still reports exactly the two neighbor rows (the
        // serving row is excluded from the count).
        let results = app.staticTexts["neighbor-scan-results"]
        // The results line sits above the rows just shown and may
        // be unbuilt there; search upward first instead of
        // spending the evidence budget dragging to the bottom.
        if !results.exists {
            XCTAssertTrue(scrollSearch(app,results,upFirst:true),
                          "neighbor-scan-results never built during upward search")
        }
        showExists(app,results)
        // The visible text is "نتائج الفحص · 2" but the
        // accessibility label spells the count out.
        waitLabel(results,"label == %@","نتائج فحص الجوار: خليتان",timeout:10)
        assertAbsentThroughoutList(app,app.descendants(matching:.any)["cell-row-1300-30"].firstMatch)
        XCTAssertLessThan(Date().timeIntervalSince(scanTappedAt),70,
                          "absence traversal finished after scan tap + 70s; evidence expires at +78s")
        // Re-prove the same label/count after the traversal and
        // re-check the deadline after that last proof, so the
        // whole chain — not just the traversal — sits inside the
        // budget while the evidence is still live.
        if !results.exists {
            XCTAssertTrue(scrollSearch(app,results,upFirst:true),
                          "neighbor-scan-results never rebuilt during upward search")
        }
        showExists(app,results)
        waitLabel(results,"label == %@","نتائج فحص الجوار: خليتان",timeout:10)
        XCTAssertLessThan(Date().timeIntervalSince(scanTappedAt),70,
                          "last scan-results proof finished after scan tap + 70s; evidence expires at +78s")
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
        waitLabel(add,"label CONTAINS %@","إضافة راوتر")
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
        // Absence throughout the wait window, not at one instant:
        // a confirmation sheet presented asynchronously after the
        // disabled apply would slip past an exists == false read.
        assertAbsentThroughout(app.buttons["confirm-apply-bands"])
        assertNoAlert(app)
    }

    func testServicesAndSettingsScreensExist() {
        let app = launch(["-offline-radio","-wide-fixture"])
        let services = app.buttons["nav-services"]
        wait(services,"exists == true AND isHittable == true",timeout:8)
        tapWhenHittable(services)
        showExists(app,app.descendants(matching:.any)["services-title"].firstMatch)
        show(app,app.buttons["services-restart-router"])
        // Disabled state proven before the screenshot, so the
        // retained shot cannot show a restart control that only
        // became disabled after it was captured.
        wait(app.buttons["services-restart-router"],"exists == true AND isEnabled == false")
        retainScreenshot("rtl-services-430pt",anchor:app.buttons["services-restart-router"],in:app)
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
        waitLabel(picker,"label CONTAINS %@","Valorant")
        show(app,app.buttons["gaming-section-servers"])
        wait(app.buttons["gaming-section-servers"],"isSelected == false")
        tapWhenHittable(app.buttons["gaming-section-servers"])
        wait(app.buttons["gaming-section-servers"],"isSelected == true")
        show(app,app.buttons["servers-city-riyadh"])
        // Counter-state before the tap: no city detail built and
        // Riyadh unselected, so the detail and selection after
        // the tap are this tap's effect, not pre-existing state.
        let cityDetail = app.descendants(matching:.any)["servers-city-detail"].firstMatch
        XCTAssertFalse(cityDetail.exists)
        wait(app.buttons["servers-city-riyadh"],"isSelected == false")
        tapWhenHittable(app.buttons["servers-city-riyadh"])
        wait(app.buttons["servers-city-riyadh"],"isSelected == true")
        showExists(app,cityDetail)
        // Fortnite-Bahrain is the first Fortnite target, so the
        // ping section falls back to it even when no entry was
        // chosen; picking it would prove nothing. Mumbai is not
        // the fallback, and its host in the target badge proves
        // this entry's selection actually landed.
        show(app,app.buttons["servers-entry-fortnite-mum"])
        tapWhenHittable(app.buttons["servers-entry-fortnite-mum"])
        wait(app.buttons["gaming-section-ping"],"isSelected == true")
        waitLabel(app.buttons["gaming-game-picker"],"label CONTAINS %@","Fortnite")
        showExists(app,app.staticTexts["ping-mum.ds.on.epicgames.com"])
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
        waitLabel(app.buttons["gaming-game-picker"],"label CONTAINS %@","Fortnite")
        // One-method targets show a fact, not a one-option switch.
        showExists(app,app.descendants(matching:.any)["gaming-method-single"].firstMatch)
    }

}
