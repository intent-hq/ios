import XCTest

extension XCUIElementQuery {
    @MainActor
    func waitForSingleHittableElement(timeout: TimeInterval, file: StaticString = #filePath, line: UInt = #line) throws -> XCUIElement {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { candidate, _ in
            guard let query = candidate as? XCUIElementQuery else { return false }
            return query.allElementsBoundByIndex.filter(\.isHittable).count == 1
        }, object: self)
        XCTAssertEqual(
            XCTWaiter.wait(for: [ready], timeout: timeout),
            .completed,
            "Exactly one retained control must become hittable",
            file: file,
            line: line
        )
        return try singleHittableElement(file: file, line: line)
    }

    @MainActor
    func singleHittableElement(file: StaticString = #filePath, line: UInt = #line) throws -> XCUIElement {
        let visible = allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertEqual(visible.count, 1, "Exactly one retained control must accept input", file: file, line: line)
        return try XCTUnwrap(visible.first, file: file, line: line)
    }
}

extension XCUIElement {
    @MainActor
    func tap(revealing target: XCUIElement) -> Bool {
        tap()
        if target.wait(for: \.isHittable, toEqual: true, timeout: HomeActionMenuTestSupport.revealProbe) { return true }
        let allowNotifications = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allowNotifications.exists { allowNotifications.tap() }
        if isHittable { tap() }
        return target.wait(for: \.isHittable, toEqual: true, timeout: HomeActionMenuTestSupport.timeout)
    }
}

private enum HomeActionMenuTestSupport {
    static let timeout: TimeInterval = 30
    static let maximumSwipes = 12
    static let indexProbe: TimeInterval = 2
    static let revealProbe: TimeInterval = 5
    static let dragHoldDuration: TimeInterval = 0.1
    static let bytesPerPixel = 4
    static let bitsPerChannel = 8
    static let channelMaximum = 255.0
}

extension XCUIApplication {
    @MainActor
    func hideWorkspaceSidebar(file: StaticString = #filePath, line: UInt = #line) {
        let actions = buttons["Workspace actions"].firstMatch
        XCTAssertTrue(actions.wait(for: \.isHittable, toEqual: true, timeout: HomeActionMenuTestSupport.timeout), file: file, line: line)
        let collapse = buttons["ipad.sidebar.collapse"]
        XCTAssertTrue(actions.tap(revealing: collapse), file: file, line: line)
        XCTAssertTrue(collapse.tap(revealing: buttons["ipad.sidebar.expand"]), file: file, line: line)
    }

    @MainActor
    func renderedHomeActionIsDark(_ action: String) throws -> Bool {
        let tile = buttons["intent.menu.\(action)"]
        return try renderedIsDark(at: CGPoint(x: tile.frame.midX, y: tile.frame.midY))
    }

    @MainActor
    func renderedIsDark(at point: CGPoint) throws -> Bool {
        let image = try XCTUnwrap(screenshot().image.cgImage)
        let scale = CGFloat(image.width) / frame.width
        let region = CGRect(
            x: (point.x - frame.minX) * scale,
            y: (point.y - frame.minY) * scale,
            width: 1,
            height: 1
        )
        let pixel = try XCTUnwrap(image.cropping(to: region))
        var bytes = [UInt8](repeating: 0, count: HomeActionMenuTestSupport.bytesPerPixel)
        let context = try XCTUnwrap(CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: HomeActionMenuTestSupport.bitsPerChannel,
            bytesPerRow: HomeActionMenuTestSupport.bytesPerPixel,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(bytes[0]) / HomeActionMenuTestSupport.channelMaximum < 0.5
    }

    @MainActor
    func assistantIndexTitle() -> XCUIElement {
        staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@", "workspaces.title", "Assistant")).firstMatch
    }

    @MainActor
    func firstAssistantThreadRow() -> XCUIElement {
        buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "assistant.list.thread.")).firstMatch
    }

    @MainActor
    func openFirstAssistantThreadIfIndexed(file: StaticString = #filePath, line: UInt = #line) {
        guard assistantIndexTitle().appears(timeout: HomeActionMenuTestSupport.indexProbe) else { return }
        let thread = firstAssistantThreadRow()
        XCTAssertTrue(thread.appears(timeout: HomeActionMenuTestSupport.timeout), file: file, line: line)
        thread.tap()
        if !thread.wait(for: \.isHittable, toEqual: false, timeout: HomeActionMenuTestSupport.indexProbe) {
            thread.tap()
        }
    }

    @MainActor
    func openWorkspaceCreation(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(buttons["intent.menu.open"].appears(timeout: HomeActionMenuTestSupport.timeout), file: file, line: line)
        let create = buttons["workspaces.create"]
        if create.exists {
            create.tap()
        } else {
            openHomeAction("workspace", file: file, line: line)
        }
    }

    @MainActor
    func openHomeAction(_ action: String, file: StaticString = #filePath, line: UInt = #line) {
        let launcher = buttons["intent.menu.open"]
        XCTAssertTrue(launcher.appears(timeout: HomeActionMenuTestSupport.timeout), file: file, line: line)
        launcher.tap()
        revealHomeAction(action, file: file, line: line).tap()
    }

    @MainActor
    func revealHomeAction(_ action: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let tile = buttons["intent.menu.\(action)"]
        let carousel = scrollViews["intent.menu.tiles"]
        XCTAssertTrue(tile.appears(timeout: HomeActionMenuTestSupport.timeout), file: file, line: line)
        var viewport = carousel.frame.intersection(frame)
        for _ in 0..<HomeActionMenuTestSupport.maximumSwipes {
            viewport = carousel.frame.intersection(frame)
            let target = tile.frame
            let horizontal = target.minX < viewport.minX || target.maxX > viewport.maxX
            if !horizontal, viewport.contains(CGPoint(x: target.midX, y: target.midY)) { break }
            let limit = (horizontal ? viewport.width : viewport.height) / 2
            let delta = horizontal ? viewport.midX - target.midX : viewport.midY - target.midY
            let distance = min(max(delta, -limit), limit)
            let drag = CGVector(dx: horizontal ? distance : 0, dy: horizontal ? 0 : distance)
            let start = coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: viewport.midX - frame.minX - drag.dx / 2,
                dy: viewport.midY - frame.minY - drag.dy / 2
            ))
            start.press(
                forDuration: HomeActionMenuTestSupport.dragHoldDuration,
                thenDragTo: start.withOffset(drag),
                withVelocity: .slow,
                thenHoldForDuration: HomeActionMenuTestSupport.dragHoldDuration
            )
        }
        viewport = carousel.frame.intersection(frame)
        XCTAssertTrue(
            viewport.contains(CGPoint(x: tile.frame.midX, y: tile.frame.midY)),
            "Swipes must bring \(action) into view: tile \(tile.frame), viewport \(viewport)",
            file: file,
            line: line
        )
        XCTAssertTrue(tile.isHittable, file: file, line: line)
        return tile
    }
}
