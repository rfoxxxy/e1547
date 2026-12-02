#if DEBUG
import XCTest

/// Exercises the actual document exporter/importer against the local Files
/// provider. App data and credentials belong only to the isolated UI fixture.
@MainActor final class BackupUITests: XCTestCase {
    func testFileExporterKeepsFilenameAfterLeavingBookmarks() async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { attach(app, "bookmarks-export-filename-final"); app.terminate() }
        XCUIDevice.shared.orientation = .portrait
        try await wait("portrait backup viewport", app) { app.frame.height > app.frame.width }

        try await openBookmarks(app)
        attach(app, "bookmarks-before-export-navigation")
        try await back("Bookmarks", app)
        try await openBackup(app)
        try await tap(app.buttons["Export Backup"].firstMatch, "native backup exporter", app)
        try await localFilesLocation(app)
        let name = app.textFields.matching(NSPredicate(format: "value CONTAINS %@", "e1547-backup")).firstMatch
        try await wait("native export filename after leaving Bookmarks", app) {
            name.exists && name.isEnabled && name.isHittable
        }
        attach(app, "native-export-filename-after-bookmarks")
    }

    func testFilesBackupPreviewCancelAndRestorePreserveTheChosenSnapshot() async throws {
        continueAfterFailure = false
        let id = UUID(), suffix = id.uuidString.lowercased()
        let filename = "e1547-backup-xcui-" + suffix
        let included = "Backup included " + String(suffix.prefix(8))
        let newer = "After export " + String(suffix.prefix(8))
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", id.uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { attach(app, "backup-final"); app.terminate() }
        XCUIDevice.shared.orientation = .portrait
        try await wait("portrait backup viewport", app) { app.frame.height > app.frame.width }
        let manifest = XCTAttachment(string: "Fixture: xcui-\(suffix)\nFiles: On My iPhone/\(filename).json\nNo task records are seeded by this fixture.")
        manifest.name = "backup-fixture-and-export"; manifest.lifetime = .keepAlways; add(manifest)

        try await openBookmarks(app)
        try await addBookmark(title: included, expression: "id:1000", app)
        try await back("Bookmarks", app)
        try await openBackup(app)
        try await exportToFiles(filename, app)
        try await closeBackup(app)

        // This post-export record makes Cancel and Restore observably different.
        try await openBookmarks(app)
        try await addBookmark(title: newer, expression: "id:1021", app)
        try await back("Bookmarks", app)
        try await openBackup(app)
        try await importFromFiles(filename, app)
        let beforeCancel = try await previewCounts(app)
        XCTAssertEqual(beforeCancel["Accounts"], Count(existing: 1, restored: 1))
        XCTAssertEqual(beforeCancel["Follows & Bookmarks"], Count(existing: 2, restored: 1))
        XCTAssertEqual(beforeCancel["Tasks"], Count(existing: 0, restored: 0))
        let history = try XCTUnwrap(beforeCancel["History Entries"])
        XCTAssertGreaterThan(history.restored, 0)
        XCTAssertEqual(history.existing, history.restored)
        let warningText = "Sign in to restored accounts again. Unfinished tasks stay paused until you retry them, and notifications require your permission again."
        let warning = app.staticTexts.matching(NSPredicate(format: "label == %@", warningText)).firstMatch
        try await reveal(warning, "restore credentials and paused-task explanation", app)
        attach(app, "backup-preview-before-cancel")
        let cancel = app.buttons["Cancel"].firstMatch
        try await reveal(cancel, "cancel preview", app)
        try await tap(cancel, "cancel preview", app)
        try await wait("preview dismissed without restore", app) { !app.buttons["Restore and Replace"].exists }
        try await closeBackup(app)
        try await openBookmarks(app)
        try await wait("both bookmarks survive Cancel", app) { bookmark(included, app).isHittable && bookmark(newer, app).isHittable }
        attach(app, "backup-cancel-kept-both-bookmarks")
        try await back("Bookmarks", app)
        try await openBackup(app) // Also requires the original account to remain Connected.

        try await importFromFiles(filename, app)
        let beforeRestore = try await previewCounts(app)
        XCTAssertEqual(beforeRestore, beforeCancel, "Cancelling must not replace any of the previewed record groups")
        try await tap(app.buttons["Restore and Replace"].firstMatch, "explicitly replace with exported snapshot", app)
        // Successful replacement remaps the account and closes account-owned
        // navigation. Do not require a transient Backup restored label.
        try await wait("restore returns to shell", app) {
            !app.navigationBars["Data & Backup"].exists && app.tabBars.buttons["Library"].isHittable
        }
        try await tap(app.buttons["Accounts"].firstMatch, "restored Accounts", app)
        let authentication = app.staticTexts["Your login details were rejected. Edit the account to check its username and API key."].firstMatch
        try await wait("restored account requires credentials", app) { authentication.isHittable }
        XCTAssertFalse(app.staticTexts["Connected"].exists, "The exported file must not restore the fixture API key")
        attach(app, "restored-account-needs-sign-in")
        try await tap(app.buttons["Done"].firstMatch, "close restored Accounts", app)
        try await openBookmarks(app)
        try await wait("snapshot bookmark restored", app) { bookmark(included, app).isHittable }
        XCTAssertFalse(bookmark(newer, app).exists, "Restore must remove the record created after export")
        attach(app, "backup-restored-exact-bookmark-snapshot")
    }

    private func openBookmarks(_ app: XCUIApplication) async throws {
        try await tap(app.tabBars.buttons["Library"], "Library", app)
        try await tap(app.buttons["Bookmarks"].firstMatch, "Bookmarks", app)
        try await wait("Bookmarks page", app) { app.navigationBars["Bookmarks"].isHittable }
    }
    private func addBookmark(title: String, expression: String, _ app: XCUIApplication) async throws {
        try await tap(app.buttons["Add expression"].firstMatch, "add bookmark", app)
        let field = app.textFields["Tags or search expression"].firstMatch
        try await tap(field, "bookmark expression", app); field.typeText(expression)
        let name = app.textFields["Title"].firstMatch
        try await tap(name, "bookmark title", app); name.typeText(title)
        try await tap(app.buttons["Save"].firstMatch, "save local bookmark", app)
        try await wait("saved bookmark", app) { bookmark(title, app).isHittable }
    }
    private func bookmark(_ title: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }
    private func openBackup(_ app: XCUIApplication) async throws {
        try await tap(app.buttons["Accounts"].firstMatch, "Accounts", app)
        try await wait("fixture credentials remain connected", app) { app.staticTexts["Connected"].isHittable }
        let settings = app.buttons["Settings"].firstMatch
        try await reveal(settings, "Settings", app); try await tap(settings, "Settings", app)
        let backup = app.buttons["Data & Backup"].firstMatch
        try await reveal(backup, "Data & Backup", app); try await tap(backup, "Data & Backup", app)
        try await wait("backup page", app) { app.buttons["Export Backup"].isHittable }
    }
    private func closeBackup(_ app: XCUIApplication) async throws {
        try await back("Data & Backup", app)
        try await back("Settings", app)
        try await tap(app.buttons["Done"].firstMatch, "close Accounts", app)
    }
    private func back(_ title: String, _ app: XCUIApplication) async throws {
        try await tap(app.navigationBars[title].buttons.element(boundBy: 0), "Back from " + title, app)
    }

    private func exportToFiles(_ filename: String, _ app: XCUIApplication) async throws {
        try await tap(app.buttons["Export Backup"].firstMatch, "native backup exporter", app)
        try await localFilesLocation(app)
        let name = app.textFields.matching(NSPredicate(format: "value CONTAINS %@", "e1547-backup")).firstMatch
        try await tap(name, "export filename", app)
        let previous = try XCTUnwrap(name.value as? String)
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + filename)
        // The Files name field publishes its typed value asynchronously.
        try await wait("typed unique export filename", app) { (name.value as? String)?.contains(filename) == true }
        let save = filesNavigationBar(app).buttons.matching(NSPredicate(format: "label IN %@", ["Move", "Save", "Export"])).firstMatch
        try await tap(save, "save unique JSON through Files", app)
        try await wait("export completes", app) { app.buttons["Choose Backup to Restore"].isHittable }
        attach(app, "backup-export-completed")
    }
    private func importFromFiles(_ filename: String, _ app: XCUIApplication) async throws {
        let choose = app.buttons["Choose Backup to Restore"].firstMatch
        try await reveal(choose, "import control", app); try await tap(choose, "native backup importer", app)
        // Document names can expose the hidden-extension stem or the JSON name
        // as the cell label. Both still select the same unique exported file.
        let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", filename)).firstMatch
        try await wait("system Files importer", app) { filesNavigationBar(app).exists }
        // The importer initially shows Recents, including the file just saved
        // to On My iPhone. Select it there when present; otherwise browse the
        // same local provider through the system picker.
        if !file.isHittable { try await localFilesLocation(app) }
        try await wait("exported JSON in system Files", app) { file.exists && file.isHittable }
        try await tap(file, "choose exported JSON", app)
        try await wait("parsed replacement preview", app) { app.buttons["Restore and Replace"].isHittable }
    }
    private func localFilesLocation(_ app: XCUIApplication) async throws {
        // Stay on the device. Do not accept iCloud/sign-in prompts or substitute
        // an injected URL when a local document provider is unavailable.
        let bar = filesNavigationBar(app)
        try await wait("system Files picker", app) { bar.exists }
        for _ in 0..<4 {
            // Files exposes its folder title as a child StaticText, not as
            // the navigation bar identifier. Scope Browse to this bar so the
            // covered application's Browse tab cannot win firstMatch.
            if bar.staticTexts["On My iPhone"].exists { return }
            let localCell = app.cells.containing(.staticText, identifier: "On My iPhone").firstMatch
            let localButton = app.buttons["On My iPhone"].firstMatch
            let browseTab = app.tabBars["DOC.browsingModeTabBar"].buttons["Browse"]
            if localCell.isHittable { localCell.tap() }
            else if localButton.isHittable { localButton.tap() }
            else if bar.buttons["Browse"].isHittable { bar.buttons["Browse"].tap() }
            else { try await tap(browseTab, "Files Browse locations", app) }
        }
        try await wait("On My iPhone local folder", app) { bar.staticTexts["On My iPhone"].exists }
    }
    private func filesNavigationBar(_ app: XCUIApplication) -> XCUIElement {
        app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
    }

    private struct Count: Equatable { let existing: Int; let restored: Int }
    private func previewCounts(_ app: XCUIApplication) async throws -> [String: Count] {
        var result: [String: Count] = [:]
        let pattern = try NSRegularExpression(pattern: #"(\d+) existing → (\d+) restored"#)
        for title in ["Accounts", "Follows & Bookmarks", "History Entries", "Tasks"] {
            let combined = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            let separate = app.cells.containing(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
            let cell = combined.exists ? combined : separate
            try await reveal(cell, "preview count: " + title, app)
            let text = ([cell.label, cell.value as? String ?? ""] + cell.staticTexts.allElementsBoundByIndex.map(\.label)).joined(separator: " ")
            let match = try XCTUnwrap(pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), "Missing replacement count for \(title): \(text)")
            let existing = try XCTUnwrap(Range(match.range(at: 1), in: text))
            let restored = try XCTUnwrap(Range(match.range(at: 2), in: text))
            result[title] = Count(existing: try XCTUnwrap(Int(text[existing])), restored: try XCTUnwrap(Int(text[restored])))
        }
        return result
    }
    private func reveal(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        for _ in 0..<16 {
            let top = app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).map(\.frame.maxY).max() ?? 100
            let footer = app.buttons["Restore and Replace"].firstMatch
            let bottom = footer.exists && footer.isHittable ? footer.frame.minY - 12 : app.frame.maxY - 80
            if element.exists && element.isHittable && element.frame.minY >= top && element.frame.maxY <= bottom { return }
            let above = element.exists && !element.frame.isEmpty && element.frame.minY < top
            let startY = above ? top + 30 : bottom - 20
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: startY)).press(forDuration: 0.1,
                thenDragTo: origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: startY + (above ? 180 : -180))),
                withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        try await wait(name, app) { element.exists && element.isHittable }
    }
    private func tap(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        try await wait(name, app) { element.exists && element.isEnabled && element.isHittable }
        element.tap()
    }
    private func wait(_ name: String, _ app: XCUIApplication, condition: () -> Bool) async throws {
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        attach(app, "failure-" + name)
        XCTFail("Timed out waiting for " + name); throw Failure.timeout
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
        let tree = XCTAttachment(string: app.debugDescription); tree.name = name + "-tree"; tree.lifetime = .keepAlways; add(tree)
    }
    private enum Failure: Error { case timeout }
}
#endif
