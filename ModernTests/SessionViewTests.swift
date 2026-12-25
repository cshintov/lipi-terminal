import XCTest
import CoreText
@testable import iTerm2SharedARC

final class SessionViewTests: XCTestCase {
    private let dismemberScrollViewKey = "DismemberScrollView"
    private var savedDismemberScrollView: Any?

    override func setUp() {
        super.setUp()
        savedDismemberScrollView = iTermUserDefaults.userDefaults().object(forKey: dismemberScrollViewKey)
    }

    override func tearDown() {
        let defaults = iTermUserDefaults.userDefaults()
        if let savedDismemberScrollView {
            defaults.set(savedDismemberScrollView, forKey: dismemberScrollViewKey)
        } else {
            defaults.removeObject(forKey: dismemberScrollViewKey)
        }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        super.tearDown()
    }

    func testScrollerRemainsContainedWithoutLegacyPreference() throws {
        iTermUserDefaults.userDefaults().removeObject(forKey: dismemberScrollViewKey)
        try assertScrollerRemainsContained()
    }

    func testScrollerRemainsContainedWithLegacyPreferenceEnabled() throws {
        iTermUserDefaults.userDefaults().set(true, forKey: dismemberScrollViewKey)
        try assertScrollerRemainsContained()
    }

    private func assertScrollerRemainsContained(file: StaticString = #filePath,
                                                line: UInt = #line) throws {
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let sessionView = SessionView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        let scrollView = try XCTUnwrap(sessionView.scrollview, file: file, line: line)
        let scroller = try XCTUnwrap(scrollView.verticalScroller, file: file, line: line)
        XCTAssertTrue(scroller.isDescendant(of: scrollView), file: file, line: line)

        for style: NSScroller.Style in [.legacy, .overlay, .legacy] {
            scrollView.scrollerStyle = style
            scrollView.tile()
            XCTAssertTrue(scrollView.verticalScroller === scroller, file: file, line: line)
            XCTAssertTrue(scroller.isDescendant(of: scrollView), file: file, line: line)
            XCTAssertEqual(scroller.scrollerStyle, style, file: file, line: line)
        }
    }
}

private final class FooterWriteCapturingSession: PTYSession {
    var writes = [String]()
    var forwardWritesToPTY = false
    var wheelWritableTTY: Bool?
    override func textViewCanWriteToTTY() -> Bool { wheelWritableTTY ?? super.textViewCanWriteToTTY() }
    var executedBytes = 0
    var didExecuteBytes: ((Int) -> Void)?
    var redrawRects = [NSRect]()
    override func textViewNeedsDisplay(in rect: NSRect) {
        redrawRects.append(rect)
        super.textViewNeedsDisplay(in: rect)
    }
    override func writeTask(_ string: String) {
        if forwardWritesToPTY { super.writeTask(string) }
        else { writes.append(string) }
    }
    override func writeTaskNoBroadcast(_ string: String, encoding: UInt,
                                       forceEncoding: Bool, reporting: Bool) {
        writes.append(string)
        if forwardWritesToPTY {
            super.writeTaskNoBroadcast(string, encoding: encoding, forceEncoding: forceEncoding, reporting: reporting)
        }
    }
    override func screenExecutorDidUpdate(_ update: VT100ScreenTokenExecutorUpdate) {
        super.screenExecutorDidUpdate(update)
        executedBytes += update.numberOfBytesExecutedTotal
        didExecuteBytes?(executedBytes)
    }
}

@MainActor
final class MalayalamFooterIntegrationTests: XCTestCase {
    private var savedMode: Any?
    private var savedHindiMode: Any?
    private var savedCellStrip: Any?
    private static let wrapKeys = ["MalayalamVisualWrap", "MalayalamParagraphFlow", "NaturalRowsStandardColumns"]
    private var savedWrapModes = [String: Any]()
    private var parents = [iTermHeadlessWindowController]()
    private var sessions = [FooterWriteCapturingSession]()
    private var windows = [NSWindow]()
    private var mouseTerminal: PseudoTerminal?

    override func setUp() {
        super.setUp()
        // Keep unrelated provider discovery out of this real terminal/view fixture.
        let fetcher = OllamaModelCache.shared.fetcher
        OllamaModelCache.shared.fetcher = { _, _, _, completion in completion([]) }
        addTeardownBlock { OllamaModelCache.shared.fetcher = fetcher }
        let defaults = iTermUserDefaults.userDefaults()
        savedMode = defaults.object(forKey: "MalayalamNaturalRows")
        savedHindiMode = defaults.object(forKey: "HindiNaturalRows")
        savedCellStrip = defaults.object(forKey: "MalayalamCellStrip")
        defaults.set(true, forKey: "MalayalamCellStrip")
        defaults.set(true, forKey: "MalayalamNaturalRows")
        defaults.set(false, forKey: "HindiNaturalRows")
        // Wrapping and standard column counting are on by default in the app. Each test here states its own
        // mode and starts unwrapped, with spacing vowel signs sharing their letter's cell.
        for key in Self.wrapKeys {
            savedWrapModes[key] = defaults.object(forKey: key)
            defaults.set(false, forKey: key)
        }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
    }

    override func tearDown() {
        mouseTerminal?.window?.close()
        mouseTerminal = nil
        windows.forEach { $0.close(); $0.contentView = nil }
        windows.removeAll()
        parents.removeAll()
        sessions.removeAll()
        let defaults = iTermUserDefaults.userDefaults()
        if let savedMode { defaults.set(savedMode, forKey: "MalayalamNaturalRows") }
        else { defaults.removeObject(forKey: "MalayalamNaturalRows") }
        if let savedHindiMode { defaults.set(savedHindiMode, forKey: "HindiNaturalRows") }
        else { defaults.removeObject(forKey: "HindiNaturalRows") }
        if let savedCellStrip { defaults.set(savedCellStrip, forKey: "MalayalamCellStrip") }
        else { defaults.removeObject(forKey: "MalayalamCellStrip") }
        for key in Self.wrapKeys {
            if let saved = savedWrapModes[key] { defaults.set(saved, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
        savedWrapModes.removeAll()
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        super.tearDown()
    }

    private func fixture(initialText: String = "Qക്ഷR", scrollbackLines: Int = 1) throws -> (FooterWriteCapturingSession, SessionView, PTYTextView, iTermMalayalamCellStrip) {
        var profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
        profile[KEY_NORMAL_FONT] = "Monaco 20"
        profile[KEY_NON_ASCII_FONT] = "NotoSansMalayalam-Regular 20"
        profile[KEY_USE_NONASCII_FONT] = true
        profile[KEY_USE_BOLD_FONT] = true
        profile[KEY_USE_ITALIC_FONT] = true
        profile[KEY_UNLIMITED_SCROLLBACK] = false
        profile[KEY_SCROLLBACK_LINES] = scrollbackLines
        let session = try XCTUnwrap(FooterWriteCapturingSession(synthetic: true))
        sessions.append(session)
        session.profile = profile
        let parent = iTermHeadlessWindowController(frame: NSRect(x: 0, y: 0, width: 640, height: 300))
        parents.append(parent)
        session.setScreenSize(NSSize(width: 640, height: 300), parent: parent)
        session.setPreferencesFromAddressBookEntry(profile)
        session.setSize(VT100GridSizeMake(40, 6))
        let view = try XCTUnwrap(session.genericView as? SessionView)
        let text = try XCTUnwrap(session.textview)
        let footer = try XCTUnwrap(view.subviews.compactMap { $0 as? iTermMalayalamCellStrip }.first)
        let document = try XCTUnwrap(view.scrollview.documentView)
        XCTAssertEqual(NSStringFromClass(type(of: document)), "TextViewWrapper")
        XCTAssertTrue(text.superview === document, "keep the real production wrapper")
        if !initialText.isEmpty { feed(initialText, to: session) }
        return (session, view, text, footer)
    }

    private func feed(_ string: String, to session: PTYSession) {
        let bytes = Array(string.utf8)
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            let parser = VT100Parser()
            parser.encoding = String.Encoding.utf8.rawValue
            bytes.withUnsafeBufferPointer { parser.putStreamData($0.baseAddress, length: Int32($0.count)) }
            var tokens = CVector()
            CVectorCreate(&tokens, 32)
            _ = parser.addParsedTokens(to: &tokens)
            for index in 0..<CVectorCount(&tokens) {
                state.terminal?.execute(CVectorGetObject(&tokens, index) as! VT100Token)
            }
            CVectorDestroy(&tokens)
        })
    }

    private func drawNotification(_ text: PTYTextView) {
        _ = text.drawingHelper
        NotificationCenter.default.post(name: NSNotification.Name("iTermMalayalamRowDidDraw"), object: text)
    }

    private func feedBytes(_ bytes: [UInt8], to session: FooterWriteCapturingSession,
                           expectingExecutedBytes target: Int?) async {
        let executed = target.map { _ in expectation(description: "raw read executed") }
        var fulfilled = false
        if let target, let executed {
            session.didExecuteBytes = { total in
                if total >= target && !fulfilled {
                    fulfilled = true
                    executed.fulfill()
                }
            }
        }
        // A joined-thread snapshot can pause queued tokens before execution; fence execution first.
        bytes.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress, !buffer.isEmpty else { return }
            let chars = UnsafeMutablePointer<CChar>(mutating:
                UnsafeRawPointer(base).assumingMemoryBound(to: CChar.self))
            session.screen.threadedReadTask(chars, length: Int32(buffer.count))
        }
        if let executed { await fulfillment(of: [executed], timeout: 5) }
        session.didExecuteBytes = nil
        session.screen.performBlock(joinedThreads: { _, _, _ in })
    }

    private func renderedBitmap(_ text: PTYTextView, row: Int32,
                                includeSelection: Bool = false, name: String) throws -> NSBitmapImageRep {
        let image = try XCTUnwrap(text.renderImage(withLines: NSRange(location: Int(row), length: 1),
            includeMargins: false, backgroundColor: .black, showCursor: false, includeSelection: includeSelection))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        return bitmap
    }

    private func foregroundColor(_ layout: iTermMalayalamRowLayout, at index: Int) throws -> NSColor {
        let foreground = try XCTUnwrap(layout.attributedString.attribute(
            NSAttributedString.Key(kCTForegroundColorAttributeName as String), at: index, effectiveRange: nil)) as! CGColor
        return try XCTUnwrap(NSColor(cgColor: foreground)?.usingColorSpace(.sRGB))
    }

    func testMalayalamUTF8ByteChunksPreserveSourceCells() async throws {
        let source = "കേരനിരകളാടും ഹരിത"
        let expectedCells = ["കേ", "ര", "നി", "ര", "ക", "ളാ", "ടും", " ", "ഹ", "രി", "ത"]
        let bytes = Array(source.utf8)
        let schedules = [[bytes]] + (0...bytes.count).map {
            [Array(bytes.prefix($0)), Array(bytes.dropFirst($0))]
        } + [bytes.map { [$0] }]
        var expectedBoundaries = [0]
        for cell in expectedCells { expectedBoundaries.append(expectedBoundaries.last! + cell.utf16.count) }
        var wholeLayout: iTermMalayalamRowLayout?
        for (scheduleIndex, chunks) in schedules.enumerated() {
            let (session, _, text, _) = try fixture(initialText: "")
            session.screen.performBlock(joinedThreads: { _, state, _ in
                state.terminalEnabled = true
                state.terminal?.encoding = String.Encoding.utf8.rawValue
            })
            var consumed = 0
            var previousCompleteBytes = 0
            var chargedBytes = 0
            for chunk in chunks {
                consumed += chunk.count
                // The oracle uses original scalar byte lengths, never lossy decoding of a cut.
                var completePrefix = ""
                var completeBytes = 0
                for scalar in source.unicodeScalars {
                    let scalarBytes = String(scalar).utf8.count
                    if completeBytes + scalarBytes > consumed { break }
                    completePrefix.unicodeScalars.append(scalar)
                    completeBytes += scalarBytes
                }
                // No-token reads charge only the consumption ledger, not the executor update.
                let advances = completeBytes > previousCompleteBytes
                if advances { chargedBytes += chunk.count }
                await feedBytes(chunk, to: session, expectingExecutedBytes: advances ? chargedBytes : nil)
                previousCompleteBytes = completeBytes
                let row = try XCTUnwrap(session.screen.screenCharArray(forLine: session.screen.numberOfScrollbackLines()))
                let columns = Int(session.screen.cursorX() - 1)
                let actual = (0..<columns).map { ScreenCharToStr(row.line.advanced(by: $0)) ?? "" }.joined()
                XCTAssertEqual(Array(actual.utf8), Array(completePrefix.utf8),
                               "schedule \(scheduleIndex), after \(consumed) bytes: incomplete scalars must stay pending")
            }
            let row = try XCTUnwrap(session.screen.screenCharArray(forLine: session.screen.numberOfScrollbackLines()))
            let cells = (0..<expectedCells.count).map { ScreenCharToStr(row.line.advanced(by: $0)) ?? "" }
            XCTAssertEqual(cells.map { Array($0.utf8) }, expectedCells.map { Array($0.utf8) }, "schedule \(scheduleIndex)")
            XCTAssertEqual(session.screen.cursorX(), Int32(expectedCells.count + 1))
            XCTAssertEqual(session.screen.cursorY(), 1)
            let helper = try XCTUnwrap(text.drawingHelper)
            let layout = try XCTUnwrap(helper.malayalamLayout(atLine: session.screen.numberOfScrollbackLines()))
            XCTAssertEqual(Array(layout.attributedString.string.utf8), bytes)
            let fullBoundaries = expectedBoundaries + Array(repeating: source.utf16.count,
                count: Int(session.screen.width()) + 1 - expectedBoundaries.count)
            XCTAssertEqual(layout.cellUTF16Boundaries.map(\.intValue), fullBoundaries)
            if let wholeLayout {
                XCTAssertEqual(layout.naturalWidth, wholeLayout.naturalWidth, accuracy: 0.001)
                XCTAssertEqual(layout.cellUTF16Boundaries, wholeLayout.cellUTF16Boundaries)
            } else {
                wholeLayout = layout
            }
            XCTAssertTrue(session.writes.isEmpty)
        }
    }

    func testStaleRowWidthReturnsNoNaturalLayout() throws {
        let (_, _, text, _) = try fixture()
        let helper = try XCTUnwrap(text.drawingHelper)
        let original = helper.gridSize
        for delta: Int32 in [12, -1] {
            helper.gridSize = VT100GridSizeMake(original.width + delta, original.height)
            XCTAssertNil(helper.malayalamLayout(atLine: 0), "stale geometry must not read or truncate a current row")
        }
    }

    func testOffscreenVisibleRowsKeepFirstAndLastRequestedRows() throws {
        let (_, _, text, _) = try fixture()
        let helper = try XCTUnwrap(text.drawingHelper)
        let height = helper.cellSize.height
        XCTAssertGreaterThan(height, 0)
        for first in [0, 49] {
            for margin: CGFloat in [0, 2] {
                let rows = NSRange(location: first, length: 22)
                let frame = NSRect(x: 0, y: 0, width: 640, height: CGFloat(rows.length) * height + 2 * margin)
                let clip = NSRect(x: 0, y: CGFloat(first) * height - margin,
                                  width: frame.width, height: frame.height)
                helper.configureForOffscreenRendering(withFrame: frame, visibleRect: clip, renderedRows: rows)
                XCTAssertEqual(helper.rangeOfVisibleRows(), rows, "offscreen row coverage, first \(first), margin \(margin)")
            }
        }
    }

    func testMalayalamAddressedOverwriteMatchesTmux() throws {
        let (session, _, _, _) = try fixture()
        feed("\u{1b}[2J\u{1b}[Hമലയാളം|END|\r\nABCD|END|\r\nക്ഷന്റെ", to: session)
        func row(_ index: Int32) throws -> ScreenCharArray {
            try XCTUnwrap(session.screen.screenCharArray(forLine: session.screen.numberOfScrollbackLines() + index))
        }
        XCTAssertEqual(try row(0).stringValue.trimmingCharacters(in: .whitespaces), "മലയാളം|END|")
        XCTAssertEqual(try row(1).stringValue.trimmingCharacters(in: .whitespaces), "ABCD|END|")
        // Expected cells come from the retained real tmux measurement, not Core Text.
        let word = try row(0)
        let conjuncts = try row(2)
        XCTAssertEqual((0..<4).map { ScreenCharToStr(word.line.advanced(by: $0)) ?? "" },
                       ["മ", "ല", "യാ", "ളം"])
        XCTAssertEqual((0..<4).map { ScreenCharToStr(conjuncts.line.advanced(by: $0)) ?? "" },
                       ["ക്", "ഷ", "ന്", "റെ"])
        // Exact captured tmux wire delta, including its acknowledgement row.
        feed("\u{1b}[1;5HX\u{1b}[2;5HX\u{1b}[4;1HPHASE=1 CUP-X\u{1b}[K", to: session)
        XCTAssertEqual(try row(0).stringValue.trimmingCharacters(in: .whitespaces), "മലയാളംXEND|")
        XCTAssertEqual(try row(1).stringValue.trimmingCharacters(in: .whitespaces), "ABCDXEND|")
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testCommonPromptAndNBSPKeepNaturalMalayalamRow() throws {
        let (session, _, text, _) = try fixture()
        // Match the composer: a common prompt, NBSP, and an unprinted blank cell between words.
        feed("\u{1b}[2J\u{1b}[H❯\u{00a0}കേരനിരകളാടും\u{1b}[1Cഹരിത ", to: session)
        let row = session.screen.numberOfScrollbackLines()
        let stored = try XCTUnwrap(session.screen.screenCharArray(forLine: row))
        let expected = ["❯", "\u{00a0}", "കേ", "ര", "നി", "ര", "ക", "ളാ", "ടും", " ", "ഹ", "രി", "ത", " "]
        let sourceCells = (0..<expected.count).map { index -> String in
            let cell = stored.line.advanced(by: index)
            return cell.pointee.code == 0 && cell.pointee.complexChar == 0 ? " " : ScreenCharToStr(cell) ?? ""
        }
        XCTAssertEqual(sourceCells, expected)
        XCTAssertEqual(stored.line[9].code, 0, "the composer gap remains an actual empty source cell")
        let helper = try XCTUnwrap(text.drawingHelper)
        let layout = try XCTUnwrap(helper.malayalamLayout(atLine: row), "common prompt and NBSP must not force grid fallback")
        XCTAssertEqual(layout.attributedString.string, expected.joined())
        var boundaries = [0]
        for cell in expected { boundaries.append(boundaries.last! + cell.utf16.count) }
        XCTAssertEqual(layout.cellUTF16Boundaries.prefix(boundaries.count).map(\.intValue), boundaries)
        // The client paints its cursor with SGR 7, first on a typing blank, then inside the word.
        for (column, character) in [(13, " "), (10, "ഹ")] {
            feed("\u{1b}[1;\(column + 1)H\u{1b}[7m\(character)\u{1b}[0m", to: session)
            let reversed = try XCTUnwrap(session.screen.screenCharArray(forLine: row))
            XCTAssertEqual(reversed.line[column].backgroundColorMode, UInt32(ColorModeAlternate.rawValue))
            XCTAssertEqual(reversed.line[column].backgroundColor, UInt32(ALTSEM_REVERSED_DEFAULT))
            let cursorLayout = try XCTUnwrap(helper.malayalamLayout(atLine: row), "client reverse-default cursor must retain natural shaping")
            XCTAssertEqual(cursorLayout.attributedString.string, expected.joined())
            XCTAssertEqual(cursorLayout.cellUTF16Boundaries.prefix(boundaries.count).map(\.intValue), boundaries)
        }
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testUniformIndexedPromptBackgroundKeepsNaturalRowsAndPaint() throws {
        let (session, _, text, _) = try fixture(initialText: "")
        let song = "കേരനിരകളാടും ഹരിത"
        let expected = Array("❯ Reply exactly: ").map(String.init) +
            ["കേ", "ര", "നി", "ര", "ക", "ളാ", "ടും", " ", "ഹ", "രി", "ത"] +
            Array(repeating: " ", count: 12)
        func replay(background: String) {
            // Reduce the saved 110-cell prompt to 40 cells, keeping its text and style boundaries.
            // Overwrite the row in place: CSI2J would preserve the old row in scrollback.
            feed("\u{1b}[0m\u{1b}[H\u{1b}[\(background)m\u{1b}[38;5;246m❯ " +
                 "\u{1b}[38;5;231mReply exactly: " + song + "\u{1b}[39m" +
                 String(repeating: " ", count: 12) + "\u{1b}[0m", to: session)
        }
        replay(background: "49")
        let row = session.screen.numberOfScrollbackLines()
        let helper = try XCTUnwrap(text.drawingHelper)
        let map = try XCTUnwrap(helper.colorMap as? iTermColorMap)
        let gray = NSColor(srgbRed: 58.0 / 255, green: 58.0 / 255, blue: 58.0 / 255, alpha: 1)
        map.setColor(gray, forKey: Int32(kColorMap8bitBase + 237))
        map.setColor(.white, forKey: Int32(kColorMap8bitBase + 231))
        map.setColor(NSColor(srgbRed: 148.0 / 255, green: 148.0 / 255, blue: 148.0 / 255, alpha: 1),
                     forKey: Int32(kColorMap8bitBase + 246))
        map.setColor(.black, forKey: Int32(kColorMapBackground))
        map.minimumContrast = 0
        map.dimmingAmount = 0
        map.mutingAmount = 0
        helper.minimumContrast = 0
        helper.didFinishSetup()
        let ordinary = try XCTUnwrap(helper.malayalamLayout(atLine: row))
        for background in ["48;5;237", "49"] {
            replay(background: background)
            let stored = try XCTUnwrap(session.screen.screenCharArray(forLine: row))
            let cells = (0..<40).map { ScreenCharToStr(stored.line.advanced(by: $0)) ?? "" }
            XCTAssertEqual(cells.map { Array($0.utf8) }, expected.map { Array($0.utf8) })
            if background == "48;5;237" {
                for column in 0..<40 {
                    guard stored.line[column].backgroundColorMode == UInt32(ColorModeNormal.rawValue),
                          stored.line[column].backgroundColor == 237 else {
                        return XCTFail("captured indexed background missing at source column \(column)")
                    }
                }
                XCTAssertEqual(stored.line[0].foregroundColor, 246)
                XCTAssertEqual(stored.line[2].foregroundColor, 231)
                XCTAssertEqual(stored.line[28].foregroundColorMode, UInt32(ColorModeAlternate.rawValue))
            }
            let layout = try XCTUnwrap(helper.malayalamLayout(atLine: row), "uniform indexed background must not force grid spacing")
            XCTAssertEqual(Array(layout.attributedString.string.utf8), Array(expected.joined().utf8))
            XCTAssertEqual(layout.cellUTF16Boundaries, ordinary.cellUTF16Boundaries)
            XCTAssertEqual(layout.naturalWidth, ordinary.naturalWidth, accuracy: 0.001)
            let bitmap = try renderedBitmap(text, row: row, name: "Malayalam-background-\(background)")
            let pixel = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide - 2,
                y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            let level = background == "49" ? 0 : 58.0 / 255
            XCTAssertEqual(pixel.redComponent, level, accuracy: 0.01)
            XCTAssertEqual(pixel.greenComponent, level, accuracy: 0.01)
            XCTAssertEqual(pixel.blueComponent, level, accuracy: 0.01)
        }
        replay(background: "48;5;237")
        feed("\u{1b}[H\u{1b}[49m❯\u{1b}[0m", to: session)
        XCTAssertNotNil(helper.malayalamLayout(atLine: row), "background changes at native edges retain shaping")
        feed("\u{1b}[H\u{1b}[2K\u{1b}[48;5;237mക്\u{1b}[49mഷ\u{1b}[0m", to: session)
        XCTAssertNil(helper.malayalamLayout(atLine: row), "a real background boundary inside a conjunct remains unsupported")
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testTmuxTruecolorHeaderKeepsNaturalMalayalamAndPaint() throws {
        defer {
            let drained = expectation(description: "header fixture refresh callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
        }
        let defaults = iTermUserDefaults.userDefaults()
        let saved = defaults.object(forKey: "MalayalamVisualWrap")
        defaults.set(true, forKey: "MalayalamVisualWrap")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        defer {
            if let saved { defaults.set(saved, forKey: "MalayalamVisualWrap") }
            else { defaults.removeObject(forKey: "MalayalamVisualWrap") }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let (session, view, text, _) = try fixture(initialText: "")
        session.setSize(VT100GridSizeMake(110, 6))
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.mutateColorMap { colors in
                colors.setColor(.white, forKey: Int32(kColorMapForeground))
                colors.setColor(.black, forKey: Int32(kColorMapBackground))
                colors.setColor(NSColor(srgbRed: 58.0 / 255, green: 58.0 / 255, blue: 58.0 / 255, alpha: 1),
                                forKey: Int32(kColorMap8bitBase + 237))
                colors.minimumContrast = 0
            }
        })
        session.sync()
        let helper = try XCTUnwrap(text.drawingHelper)
        helper.minimumContrast = 0
        helper.didFinishSetup()
        let prefix = "HISTORY 031 കേരനിരകളാടും ഹരിത"
        let header = "06:55 [10/82]"
        let backgrounds = ["49", "48;5;237", "48;2;184;134;11", "48;2;70;100;130"]
        func replay(_ style: Int, uniform: Bool = false) {
            feed("\u{1b}[0m\u{1b}[H" + (uniform ? "\u{1b}[\(backgrounds[style])m" : "") + "\u{1b}[2K" + prefix +
                 "\u{1b}[1;98H\u{1b}[38;2;13;13;13m\u{1b}[\(backgrounds[style])m" + header + "\u{1b}[0m", to: session)
            _ = text.refresh()
        }
        feed("\u{1b}[?1049h", to: session)
        replay(0)
        XCTAssertNotNil(helper.malayalamDisplayMap, "the ordinary tmux alternate-screen baseline must enable the map")
        let row = session.screen.numberOfScrollbackLines()
        let ordinary = try XCTUnwrap(helper.malayalamLayout(atLine: row))
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let ordinarySource = session.screen.screenCharArray(forLine: row)
        let expectedCells = (0..<110).map { ScreenCharToStr(ordinarySource.line.advanced(by: $0)) ?? "" }
        XCTAssertEqual(expectedCells.prefix(23).joined(), prefix)
        XCTAssertEqual(expectedCells.suffix(13).joined(), header)
        // Every short pair covers default, indexed, truecolor and truecolor-component changes.
        for first in backgrounds.indices {
            for second in backgrounds.indices {
                for style in [first, second] {
                    replay(style)
                    let stored = session.screen.screenCharArray(forLine: row)
                    XCTAssertEqual((0..<110).map { ScreenCharToStr(stored.line.advanced(by: $0)) ?? "" }, expectedCells)
                    for column in 23..<97 { XCTAssertEqual(stored.line[column].code, 0) }
                    if style >= 2 {
                        XCTAssertEqual(stored.line[97].backgroundColorMode, UInt32(ColorMode24bit.rawValue))
                        XCTAssertEqual(stored.line[97].backgroundColor, style == 2 ? 184 : 70)
                        XCTAssertEqual(stored.line[97].bgGreen, style == 2 ? 134 : 100)
                        XCTAssertEqual(stored.line[97].bgBlue, style == 2 ? 11 : 130)
                    }
                    let layout = try XCTUnwrap(helper.malayalamLayout(atLine: row), "truecolor header must not squeeze the Malayalam prefix into grid cells")
                    XCTAssertEqual(layout.attributedString.string, ordinary.attributedString.string)
                    XCTAssertEqual(layout.cellUTF16Boundaries, ordinary.cellUTF16Boundaries)
                    XCTAssertEqual(layout.naturalWidth, ordinary.naturalWidth, accuracy: 0.001)
                    for column in 0...23 {
                        XCTAssertEqual(layout.projection(atColumn: column)?.nativeEdge?.x,
                                       ordinary.projection(atColumn: column)?.nativeEdge?.x)
                    }
                    XCTAssertEqual(session.screen.cursorX(), cursor.0)
                    XCTAssertEqual(session.screen.cursorY(), cursor.1)
                    let map = try XCTUnwrap(helper.malayalamDisplayMap)
                    XCTAssertFalse(map.fragments(forSourceRow: Int(row)).isEmpty)
                }
            }
        }
        for uniform in [false, true] {
            replay(2, uniform: uniform)
            let layout = try XCTUnwrap(helper.malayalamLayout(atLine: row))
            let map = try XCTUnwrap(helper.malayalamDisplayMap)
            let pieces = map.fragments(forSourceRow: Int(row))
            // Probe the actual header space (source column102), never a bitmap margin or glyph.
            let piece = try XCTUnwrap(pieces.first { $0.firstColumn <= 102 && $0.endColumn >= 103 })
            let fragmentLayout = try XCTUnwrap(piece.layout)
            let spaceStart = layout.cellUTF16Boundaries[102].intValue - piece.sourceRange.location
            let a = try XCTUnwrap(fragmentLayout.cellUTF16Boundaries.firstIndex(of: NSNumber(value: spaceStart)))
            let b = try XCTUnwrap(fragmentLayout.cellUTF16Boundaries.firstIndex(of: NSNumber(value: spaceStart + 1)))
            let left = try XCTUnwrap(fragmentLayout.projection(atColumn: a)?.nativeEdge)
            let right = try XCTUnwrap(fragmentLayout.projection(atColumn: b)?.nativeEdge)
            let image = try renderedBitmap(text, row: row, name: "tmux-truecolor-header-uniform-\(uniform)")
            let scale = CGFloat(image.pixelsWide) / image.size.width
            let x = (CGFloat(iTermPreferences.sideMargins()) + piece.originX + (left.x + right.x) / 2) * scale
            let y = (CGFloat(piece.displayRow - pieces[0].displayRow) + 0.5) * text.lineHeight * scale
            let pixel = try XCTUnwrap(image.colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.sRGB))
            // Truecolor bytes use the configured native color space, not necessarily sRGB.
            let sourceColor = iTermAdvancedSettingsModel.p3() ?
                NSColor(displayP3Red: 184.0 / 255, green: 134.0 / 255, blue: 11.0 / 255, alpha: 1) :
                NSColor(srgbRed: 184.0 / 255, green: 134.0 / 255, blue: 11.0 / 255, alpha: 1)
            let expectedColor = try XCTUnwrap(sourceColor.usingColorSpace(.sRGB))
            XCTAssertEqual(pixel.redComponent, expectedColor.redComponent, accuracy: 0.01)
            XCTAssertEqual(pixel.greenComponent, expectedColor.greenComponent, accuracy: 0.01)
            XCTAssertEqual(pixel.blueComponent, expectedColor.blueComponent, accuracy: 0.01)
        }
        // Actual tmux copy repaint: four NUL cells, then real padding spaces through column109.
        func paddedReplay(_ padded: Bool, header shown: Bool, caret: Bool) {
            feed("\u{1b}[0m\u{1b}[H\u{1b}[2K" + prefix +
                 (padded ? "\u{1b}[4C" + String(repeating: " ", count: 83) : "") +
                 (shown ? "\u{1b}[1;98H\u{1b}[38;2;13;13;13m\u{1b}[48;2;184;134;11m" + header : "") +
                 "\u{1b}[0m\u{1b}[1;\(caret ? 109 : 24)H", to: session)
            _ = text.refresh()
        }
        // Every short pair includes repaint padding, header, caret, viewport and exact-strip inspection.
        for first in 0..<5 {
            for second in 0..<5 {
                var padded = false, shown = false, caret = false, narrow = false, inspected = false
                text.selection.clear()
                view.setFrameSize(NSSize(width: 640, height: view.frame.height))
                paddedReplay(false, header: false, caret: false)
                for event in [first, second] {
                    switch event {
                    case 0: padded.toggle()
                    case 1: shown.toggle()
                    case 2: caret.toggle()
                    case 3:
                        narrow.toggle()
                        view.setFrameSize(NSSize(width: narrow ? 560 : 640, height: view.frame.height))
                    default: inspected.toggle()
                    }
                    paddedReplay(padded, header: shown, caret: caret)
                    if inspected { text.selectMalayalamColumn(108, absoluteRow: Int64(row) + Int64(session.screen.totalScrollbackOverflow())) }
                    else { text.selection.clear() }
                    _ = text.refresh()
                    let stored = session.screen.screenCharArray(forLine: row)
                    XCTAssertEqual((0..<23).map { ScreenCharToStr(stored.line.advanced(by: $0)) ?? "" }.joined(), prefix)
                    for column in 23..<27 { XCTAssertEqual(stored.line[column].code, 0) }
                    for column in 27..<(shown ? 97 : 110) { XCTAssertEqual(stored.line[column].code, padded ? 32 : 0) }
                    if shown {
                        XCTAssertEqual((97..<110).map { ScreenCharToStr(stored.line.advanced(by: $0)) ?? "" }.joined(), header)
                    }
                    XCTAssertEqual(session.screen.cursorX(), caret ? 109 : 24)
                    let layout = try XCTUnwrap(helper.malayalamLayout(atLine: row))
                    let map = try XCTUnwrap(helper.malayalamDisplayMap)
                    let pieces = map.fragments(forSourceRow: Int(row))
                    if !shown { XCTAssertEqual(pieces.count, 1, "plain blank suffix must not manufacture empty display rows") }
                    let width = view.scrollview.documentVisibleRect.width - 2 * CGFloat(iTermPreferences.sideMargins()) - 2
                    let cold = try XCTUnwrap(iTermMalayalamDisplayMap(rows: [NSNumber(value: row): layout],
                        rowCount: map.sourceRowCount, columns: 110, width: width))
                    XCTAssertEqual(pieces.map(\.sourceRange), cold.fragments(forSourceRow: Int(row)).map(\.sourceRange))
                    let focus = inspected || caret ? 108 : 23
                    let x = try XCTUnwrap(helper.malayalamX(forColumn: Int32(focus), line: row)).doubleValue
                    let piece = try XCTUnwrap(map.fragment(forColumn: focus, sourceRow: Int(row)))
                    let hit = try XCTUnwrap(helper.malayalamColumnFor(x: CGFloat(x), displayRow: Int32(piece.displayRow))).intValue
                    XCTAssertEqual(layout.cellUTF16Boundaries[hit], layout.cellUTF16Boundaries[focus], "inverse hit keeps the same native boundary; empty cells may share it")
                    if padded || shown { XCTAssertEqual(hit, focus) }
                    if !inspected && !caret {
                        let native = try XCTUnwrap(piece.layout?.projection(atColumn: focus - piece.firstColumn)?.nativeEdge)
                        XCTAssertEqual(x, Double(CGFloat(iTermPreferences.sideMargins()) + piece.originX + native.x), accuracy: 0.001,
                                       "clearing inspection restores unpanned text geometry")
                    }
                    XCTAssertGreaterThanOrEqual(x, Double(iTermPreferences.sideMargins()))
                    XCTAssertLessThanOrEqual(x, Double(view.scrollview.documentVisibleRect.width - CGFloat(iTermPreferences.sideMargins())))
                    if inspected {
                        let stripState = try XCTUnwrap(text.malayalamCellStripState())
                        XCTAssertEqual((stripState["focus"] as? NSNumber)?.intValue, 108)
                    }
                }
            }
        }
        text.selection.clear()
        view.setFrameSize(NSSize(width: 640, height: view.frame.height))
        // Uniform color still covers the retained suffix even when it no longer creates blank rows.
        feed("\u{1b}[0m\u{1b}[H\u{1b}[48;2;184;134;11m\u{1b}[2K" + prefix +
             "\u{1b}[4C" + String(repeating: " ", count: 83) + "\u{1b}[0m\u{1b}[1;24H", to: session)
        _ = text.refresh()
        XCTAssertEqual(helper.malayalamDisplayMap?.fragments(forSourceRow: Int(row)).count, 1)
        let paddingImage = try renderedBitmap(text, row: row, name: "tmux-plain-padding-uniform-color")
        let paddingScale = CGFloat(paddingImage.pixelsWide) / paddingImage.size.width
        let paddingX = try XCTUnwrap(helper.malayalamX(forColumn: 30, line: row)).doubleValue + 2
        let paddingPixel = try XCTUnwrap(paddingImage.colorAt(x: Int(paddingX * paddingScale),
            y: paddingImage.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        let paddingColor = iTermAdvancedSettingsModel.p3() ?
            NSColor(displayP3Red: 184.0 / 255, green: 134.0 / 255, blue: 11.0 / 255, alpha: 1) :
            NSColor(srgbRed: 184.0 / 255, green: 134.0 / 255, blue: 11.0 / 255, alpha: 1)
        let expectedPaddingColor = try XCTUnwrap(paddingColor.usingColorSpace(.sRGB))
        XCTAssertEqual(paddingPixel.redComponent, expectedPaddingColor.redComponent, accuracy: 0.01)
        XCTAssertEqual(paddingPixel.greenComponent, expectedPaddingColor.greenComponent, accuracy: 0.01)
        XCTAssertEqual(paddingPixel.blueComponent, expectedPaddingColor.blueComponent, accuracy: 0.01)
        for decoration in ["4", "48;2;184;134;11"] {
            feed("\u{1b}[0m\u{1b}[H\u{1b}[2K" + prefix + "\u{1b}[4C\u{1b}[\(decoration)m" +
                 String(repeating: " ", count: 83) + "\u{1b}[0m\u{1b}[1;24H", to: session)
            _ = text.refresh()
            XCTAssertGreaterThan(try XCTUnwrap(helper.malayalamDisplayMap).fragments(forSourceRow: Int(row)).count, 1,
                                 "visible underline or a distinct colored suffix stays flowing")
        }
        // A genuine background change inside a conjunct is still rejected.
        feed("\u{1b}[0m\u{1b}[H\u{1b}[2K\u{1b}[48;2;184;134;11mക്\u{1b}[49mഷ\u{1b}[0m", to: session)
        XCTAssertNil(helper.malayalamLayout(atLine: row))
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testReflowedIndexedPromptHistoryKeepsVisualWrap() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let saved = defaults.object(forKey: "MalayalamVisualWrap")
        defer {
            if let saved { defaults.set(saved, forKey: "MalayalamVisualWrap") }
            else { defaults.removeObject(forKey: "MalayalamVisualWrap") }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        defer {
            let drained = expectation(description: "history fixture refresh callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
        }
        defaults.set(true, forKey: "MalayalamVisualWrap")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 120)
        session.setSize(VT100GridSizeMake(211, 6))
        // Resize synchronizes the model color map into the view; initialize the model, not a stale helper map.
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.mutateColorMap { colors in
                colors.setColor(.white, forKey: Int32(kColorMapForeground))
                colors.setColor(.black, forKey: Int32(kColorMapSelection))
                colors.setColor(.green, forKey: Int32(kColorMapSelectedText))
                colors.setColor(.yellow, forKey: Int32(kColorMapMatch))
                colors.setColor(.black, forKey: Int32(kColorMapBackground))
                colors.setColor(.white, forKey: Int32(kColorMap8bitBase + 231))
                colors.setColor(.gray, forKey: Int32(kColorMap8bitBase + 246))
                colors.setColor(NSColor(srgbRed: 58.0 / 255, green: 58.0 / 255, blue: 58.0 / 255, alpha: 1),
                                forKey: Int32(kColorMap8bitBase + 237))
                colors.minimumContrast = 0
            }
        })
        session.sync()
        let helper = try XCTUnwrap(text.drawingHelper)
        helper.minimumContrast = 0
        helper.didFinishSetup()
        // Captured wide prompt row: 2 marker cells, 202 indexed-text cells, 7 blank cells.
        let prompt = "Without using tools, output exactly a Markdown H1 heading കേരളപ്പിറവി, then a blank line, then the phrase കേരനിരകളാടും ഹരിത repeated sixteen times separated by single spaces, then a new line WRAP-END. Do not add "
        feed("\u{1b}[48;5;237m\u{1b}[38;5;246m❯ \u{1b}[38;5;231m" + prompt +
             "\u{1b}[39m" + String(repeating: " ", count: 7) + "\u{1b}[0m", to: session)
        // The real client's erase saves the old grid into primary history before its repaint.
        feed("\u{1b}[2J\u{1b}[H\u{1b}[?1049h", to: session)
        session.setSize(VT100GridSizeMake(110, 6))
        let history = session.screen.numberOfScrollbackLines()
        XCTAssertGreaterThanOrEqual(history, 2)
        let row = try XCTUnwrap(session.screen.screenCharArray(forLine: 1))
        let suffix = "ടും ഹരിത repeated sixteen times separated by single spaces, then a new line WRAP-END. Do not add        "
        let prefix = (0..<101).map { ScreenCharToStr(row.line.advanced(by: $0)) ?? "" }.joined()
        XCTAssertEqual(Array(prefix.utf8), Array(suffix.utf8), "pin the captured historical row6 prefix")
        for column in 0..<101 {
            XCTAssertEqual(row.line[column].backgroundColorMode, UInt32(ColorModeNormal.rawValue))
            XCTAssertEqual(row.line[column].backgroundColor, 237)
        }
        for column in 101..<110 {
            XCTAssertEqual(row.line[column].code, 0)
        }
        let padding = (101..<110).map { column in
            "\(column):code=\(row.line[column].code),bgMode=\(row.line[column].backgroundColorMode),bg=\(row.line[column].backgroundColor)"
        }.joined(separator: "\n")
        let diagnostic = XCTAttachment(string: padding)
        diagnostic.name = "historical-prompt-padding"
        diagnostic.lifetime = .keepAlways
        add(diagnostic)
        print("ML_HISTORY_PADDING " + padding.replacingOccurrences(of: "\n", with: ";"))
        feed("\u{1b}[H" + String(repeating: "കേ", count: 100), to: session)
        _ = text.refresh()
        XCTAssertEqual(session.screen.width(), 110)
        let afterRefresh = session.screen.screenCharArray(forLine: 1)
        XCTAssertEqual((0..<101).map { ScreenCharToStr(afterRefresh.line.advanced(by: $0)) ?? "" }.joined(), suffix)
        for column in 101..<110 {
            XCTAssertEqual(afterRefresh.line[column].code, 0)
            XCTAssertEqual(afterRefresh.line[column].backgroundColorMode, UInt32(ColorModeAlternate.rawValue))
            XCTAssertEqual(afterRefresh.line[column].backgroundColor, 0)
        }
        let prepared = helper.malayalamRowLayoutPreparationCount
        _ = text.refresh()
        XCTAssertEqual(helper.malayalamRowLayoutPreparationCount, prepared, "unchanged document refresh must skip attributed-row preparation")
        XCTAssertNotNil(helper.malayalamLayout(atLine: 1), "historical indexed content plus blank padding must retain shaping")
        let map = try XCTUnwrap(helper.malayalamDisplayMap, "a retained prompt must not disable live body wrapping")
        let fragments = map.fragments(forSourceRow: Int(history))
        XCTAssertGreaterThan(fragments.count, 1)
        for fragment in fragments {
            XCTAssertLessThanOrEqual(fragment.originX + (fragment.layout?.naturalWidth ?? 0),
                                     view.scrollview.documentVisibleRect.width, "each visible body piece must fit the viewport")
        }
        let historical = try XCTUnwrap(helper.malayalamLayout(atLine: 1))
        let historicalPieces = map.fragments(forSourceRow: 1)
        XCTAssertGreaterThan(historicalPieces.count, 1)
        let image = try renderedBitmap(text, row: 1, name: "reflowed-prompt-native-backgrounds")
        let pixelScale = CGFloat(image.pixelsWide) / image.size.width
        let contentX = Int(ceil((CGFloat(iTermPreferences.sideMargins()) + 4) * pixelScale))
        let gray = try XCTUnwrap(image.colorAt(x: contentX, y: 2)?.usingColorSpace(.sRGB))
        let black = try XCTUnwrap(image.colorAt(x: image.pixelsWide - 2, y: image.pixelsHigh - 2)?.usingColorSpace(.sRGB))
        for component in [gray.redComponent, gray.greenComponent, gray.blueComponent] {
            XCTAssertEqual(component, 58.0 / 255, accuracy: 0.01)
        }
        for component in [black.redComponent, black.greenComponent, black.blueComponent] {
            XCTAssertEqual(component, 0, accuracy: 0.01, "history padding keeps its default background")
        }
        XCTAssertEqual(historical.attributedString.string, suffix)
        let highlights = try XCTUnwrap(text.findOnPageHelper.value(forKey: "highlightMap") as? NSMutableDictionary)
        func checkCold(_ row: Int32) throws {
            let cold = try XCTUnwrap(text.perform(NSSelectorFromString("newDrawingHelperForOffscreenRendering"))?
                .takeRetainedValue() as? iTermTextDrawingHelper)
            cold.selection = helper.selection
            cold.useSelectedTextColor = helper.useSelectedTextColor
            cold.isFrontTextView = helper.isFrontTextView
            cold.unfocusedSelectionColor = helper.unfocusedSelectionColor
            cold.underlinedRange = helper.underlinedRange
            cold.minimumContrast = helper.minimumContrast
            cold.didFinishSetup()
            let expected = try XCTUnwrap(cold.malayalamLayout(atLine: row))
            let actual = try XCTUnwrap(helper.malayalamLayout(atLine: row))
            XCTAssertEqual(actual.attributedString, expected.attributedString, "warm and cold presentation agree")
            XCTAssertEqual(actual.cellUTF16Boundaries, expected.cellUTF16Boundaries)
        }
        func sourceRows(_ map: iTermMalayalamDisplayMap, shift: Int = 0) -> [NSNumber: iTermMalayalamRowLayout] {
            var rows = [NSNumber: iTermMalayalamRowLayout]()
            for row in 0..<map.sourceRowCount {
                if let layout = map.sourceLayout(forRow: row) { rows[NSNumber(value: row + shift)] = layout }
            }
            return rows
        }
        func checkGeometry(_ warm: iTermMalayalamDisplayMap, _ cold: iTermMalayalamDisplayMap) throws {
            XCTAssertEqual(warm.sourceRowCount, cold.sourceRowCount)
            XCTAssertEqual(warm.displayRowCount, cold.displayRowCount)
            XCTAssertEqual(warm.fragments.count, cold.fragments.count)
            for (a, b) in zip(warm.fragments, cold.fragments) {
                XCTAssertEqual(a.sourceRow, b.sourceRow)
                XCTAssertEqual(a.displayRow, b.displayRow)
                XCTAssertEqual(a.firstColumn, b.firstColumn)
                XCTAssertEqual(a.endColumn, b.endColumn)
                XCTAssertEqual(a.sourceRange, b.sourceRange)
                XCTAssertEqual(a.originX, b.originX, accuracy: 0.00001)
                XCTAssertEqual(a.oversizedCluster, b.oversizedCluster)
                XCTAssertEqual(a.layout?.cellUTF16Boundaries, b.layout?.cellUTF16Boundaries)
                if let left = a.layout, let right = b.layout {
                    XCTAssertEqual(left.attributedString, right.attributedString)
                    XCTAssertEqual(left.naturalWidth, right.naturalWidth, accuracy: 0.00001)
                    XCTAssertEqual(left.nativeEdges.map(\.x), right.nativeEdges.map(\.x))
                }
            }
        }
        // Model source-row movement without editing, clearing or identity-mapping the actual history.
        let width = max(1, view.scrollview.documentVisibleRect.width - 2 * CGFloat(iTermPreferences.sideMargins()) - 2)
        let shifted = try XCTUnwrap(iTermMalayalamDisplayMap(rows: sourceRows(map, shift: 1),
            rowCount: map.sourceRowCount + 1, columns: 110, width: width, previousMap: map))
        let shiftedCold = try XCTUnwrap(iTermMalayalamDisplayMap(rows: sourceRows(map, shift: 1),
            rowCount: map.sourceRowCount + 1, columns: 110, width: width))
        try checkGeometry(shifted, shiftedCold)
        for row in 0..<map.sourceRowCount where map.sourceLayout(forRow: row) != nil {
            for (old, moved) in zip(map.fragments(forSourceRow: row), shifted.fragments(forSourceRow: row + 1)) {
                XCTAssertTrue(old.layout === moved.layout, "moving history reuses immutable fragment geometry")
                XCTAssertFalse(old === moved, "coordinate-bearing fragment wrappers must be fresh")
                XCTAssertEqual(moved.sourceRow, old.sourceRow + 1)
                XCTAssertEqual(moved.displayRow, old.displayRow + 1)
            }
        }
        // Every short pair includes viewport/style and selection/find/hover apply-clear transitions.
        for first in 0..<5 {
            for second in 0..<5 {
                var narrow = false
                var indexed = false
                var selected = false
                var found = false
                var hovered = false
                for event in [first, second] {
                    let before = helper.malayalamRowLayoutPreparationCount
                    let beforeMap = try XCTUnwrap(helper.malayalamDisplayMap)
                    let absolute = Int64(session.screen.totalScrollbackOverflow()) + Int64(session.screen.numberOfScrollbackLines())
                    if event == 0 {
                        narrow.toggle()
                        view.setFrameSize(NSSize(width: narrow ? 360 : 640, height: view.frame.height))
                    } else if event == 1 {
                        indexed.toggle()
                        feed("\u{1b}[1;1H\u{1b}[" + (indexed ? "48;5;237" : "49") + "mകേ\u{1b}[0m", to: session)
                    } else if event == 2 {
                        selected.toggle()
                        if selected {
                            text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                                VT100GridAbsCoordRangeMake(0, absolute, 1, absolute), 0, 0), mode: .kiTermSelectionModeCharacter)
                        } else { text.selection.clear() }
                    } else if event == 3 {
                        found.toggle()
                        if found { highlights[NSNumber(value: absolute)] = Data([1]) }
                        else { highlights.removeAllObjects() }
                    } else {
                        hovered.toggle()
                        helper.underlinedRange = VT100GridAbsWindowedRangeMake(
                            VT100GridAbsCoordRangeMake(hovered ? 0 : -1, absolute, hovered ? 1 : -1, absolute), 0, 0)
                    }
                    _ = text.refresh()
                    XCTAssertEqual(helper.underlinedRange.coordRange.start.x, hovered ? 0 : -1,
                                   "refresh must preserve the deliberately configured hover state")
                    let activeOverlay = text.selection.hasSelection || highlights[NSNumber(value: absolute)] != nil || hovered
                    if event == 0 && !activeOverlay {
                        XCTAssertEqual(helper.malayalamRowLayoutPreparationCount, before, "viewport wrapping alone reuses source preparation")
                    }
                    if activeOverlay {
                        let count = helper.malayalamRowLayoutPreparationCount
                        _ = helper.malayalamLayout(atLine: session.screen.numberOfScrollbackLines())
                        if found || hovered {
                            XCTAssertGreaterThan(helper.malayalamRowLayoutPreparationCount, count,
                                                 "Find and hover bypass prepared source rows")
                        } else {
                            XCTAssertEqual(helper.malayalamRowLayoutPreparationCount, count,
                                           "unchanged pure selection reuses prepared source rows")
                        }
                    }
                    try checkCold(session.screen.numberOfScrollbackLines())
                    XCTAssertEqual(session.screen.width(), 110, "viewport projection must not silently change this source-grid fixture")
                    let retained = session.screen.numberOfScrollbackLines()
                    let current = session.screen.screenCharArray(forLine: retained)
                    XCTAssertEqual(current.stringValueIncludingEmbeddedNulls, String(repeating: "കേ", count: 100))
                    XCTAssertEqual(current.line[0].backgroundColorMode,
                        UInt32(indexed ? ColorModeNormal.rawValue : ColorModeAlternate.rawValue))
                    let currentMap = try XCTUnwrap(helper.malayalamDisplayMap)
                    let wrapWidth = max(1, view.scrollview.documentVisibleRect.width - 2 * CGFloat(iTermPreferences.sideMargins()) - 2)
                    let coldMap = try XCTUnwrap(iTermMalayalamDisplayMap(rows: sourceRows(currentMap),
                        rowCount: currentMap.sourceRowCount, columns: 110, width: wrapWidth))
                    try checkGeometry(currentMap, coldMap)
                    if event != 0 && beforeMap !== currentMap {
                        let old = beforeMap.fragments(forSourceRow: 1)
                        let current = currentMap.fragments(forSourceRow: 1)
                        XCTAssertEqual(old.count, current.count)
                        for (a, b) in zip(old, current) {
                            XCTAssertTrue(a.layout === b.layout, "changed active rows must not rewrap unchanged history")
                        }
                    }
                    let pieces = currentMap.fragments(forSourceRow: Int(retained))
                    XCTAssertGreaterThan(pieces.count, 1)
                    for piece in pieces {
                        let shaped = try XCTUnwrap(piece.layout)
                        XCTAssertLessThanOrEqual(piece.originX + shaped.naturalWidth, view.scrollview.documentVisibleRect.width)
                    }
                    XCTAssertEqual(session.screen.screenCharArray(forLine: 1).stringValueIncludingEmbeddedNulls, suffix)
                }
                // Restore the starting state before the next two-event trace.
                text.selection.clear()
                highlights.removeAllObjects()
                helper.underlinedRange = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(-1, 0, -1, 0), 0, 0)
                feed("\u{1b}[1;1H\u{1b}[49mകേ\u{1b}[0m", to: session)
                view.setFrameSize(NSSize(width: 640, height: view.frame.height))
                _ = text.refresh()
            }
        }
        for contrast in [0.5, 0.0] {
            let count = helper.malayalamRowLayoutPreparationCount
            helper.minimumContrast = contrast
            helper.didFinishSetup()
            _ = helper.malayalamLayout(atLine: session.screen.numberOfScrollbackLines())
            XCTAssertGreaterThan(helper.malayalamRowLayoutPreparationCount, count, "helper contrast is an independent build input")
            try checkCold(session.screen.numberOfScrollbackLines())
        }
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testBoldAndItalicMalayalamKeepNaturalRows() async throws {
        let (session, view, text, _) = try fixture()
        let source = "A മലയാളം Z"
        let styles = ["0", "1", "3", "1;3"]
        feed("\u{1b}[2J\u{1b}[H" + styles.map { "\u{1b}[\($0)m\(source)\u{1b}[0m" }.joined(separator: "\r\n"), to: session)
        let helper = try XCTUnwrap(text.drawingHelper)
        for index in styles.indices {
            let row = session.screen.numberOfScrollbackLines() + Int32(index)
            guard let layout = helper.malayalamLayout(atLine: row) else {
                XCTFail("style \(styles[index]) must retain natural Malayalam shaping")
                continue
            }
            XCTAssertEqual(layout.attributedString.string, source)
            XCTAssertEqual(layout.cellUTF16Boundaries.prefix(9).map(\.intValue), [0, 1, 2, 3, 4, 6, 8, 9, 10])
            for run in CTLineGetGlyphRuns(layout.line) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let font = try XCTUnwrap(attributes[kCTFontAttributeName]) as! CTFont
                let traits = CTFontGetSymbolicTraits(font)
                if index == 2 || index == 3 {
                    XCTAssertTrue(traits.contains(.traitItalic) || abs(CTFontGetMatrix(font).c - 0.2) < 0.001)
                }
            }
        }
        // A terminal supplementary glyph must keep the same native endpoint contract as an internal one.
        for bold in [false, true] {
            for suffix in ["😄", "😄 END"] {
                let literal = "⏺ പിന്നെ, മറ്റൊരു കഥ! " + suffix
                let styled = "⏺ \u{1b}[\(bold ? 1 : 0)mപിന്നെ, മറ്റൊരു കഥ!\u{1b}[0m " + suffix
                feed("\u{1b}[0m\u{1b}[2J\u{1b}[H" + styled, to: session)
                let row = session.screen.numberOfScrollbackLines()
                let endColumn = Int(session.screen.cursorX() - 1)
                guard let layout = helper.malayalamLayout(atLine: row) else {
                    XCTFail("terminal emoji must remain natural: bold=\(bold), suffix UTF16=\(suffix.utf16.count)")
                    continue
                }
                XCTAssertEqual(layout.attributedString.string, literal)
                XCTAssertEqual(layout.cellUTF16Boundaries[endColumn].intValue, literal.utf16.count)
                let end = try XCTUnwrap(layout.projection(atColumn: endColumn))
                XCTAssertEqual(end.kind, .nativeEdge)
                XCTAssertNotNil(end.nativeEdge)
                XCTAssertEqual(session.screen.cursorY(), 1)
            }
        }
        // A dim quote marker must not disable wrapping for the other source rows.
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["MalayalamVisualWrap", "MalayalamParagraphFlow"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defaults.set(true, forKey: keys[0])
        defaults.set(false, forKey: keys[1])
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        session.setSize(VT100GridSizeMake(110, 6))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: view.compactFrame().height),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        let colors = try XCTUnwrap(helper.colorMap as? iTermColorMap)
        colors.setColor(.white, forKey: Int32(kColorMapForeground))
        colors.setColor(.black, forKey: Int32(kColorMapBackground))
        helper.minimumContrast = 0
        var normalQuoteColor: NSColor?
        for faint in [false, true] {
            for speaker in [false, true] {
                let literal = "  ▎ " + (speaker ? "🔊 " : "") + "മലയാളം വായിക്കാം"
                let styled = "  \u{1b}[\(faint ? 2 : 0)m▎\u{1b}[0m " +
                    "\u{1b}[3m" + (speaker ? "🔊 " : "") + "മലയാളം വായിക്കാം\u{1b}[0m"
                feed("\u{1b}[?1049h\u{1b}[0m\u{1b}[2J\u{1b}[H" + styled, to: session)
                let row = session.screen.numberOfScrollbackLines()
                let endColumn = Int(session.screen.cursorX() - 1)
                feed("\u{1b}[2;1H" + String(repeating: "മ", count: 90) + "\u{1b}[6;1H", to: session)
                let source = (0..<session.screen.numberOfLines()).map { session.screen.screenCharArray(forLine: $0).data }
                let cursor = (session.screen.cursorX(), session.screen.cursorY())
                _ = text.refresh()
                guard let layout = helper.malayalamLayout(atLine: row) else {
                    XCTFail("readout faint=\(faint), speaker=\(speaker) must retain natural shaping")
                    continue
                }
                XCTAssertEqual(layout.attributedString.string, literal)
                XCTAssertEqual(layout.cellUTF16Boundaries[endColumn].intValue, literal.utf16.count)
                XCTAssertEqual(try XCTUnwrap(layout.projection(atColumn: endColumn)).kind, .nativeEdge)
                let index = layout.cellUTF16Boundaries[2].intValue
                let quoteColor = try foregroundColor(layout, at: index)
                if faint {
                    XCTAssertNotEqual(quoteColor, normalQuoteColor, "faint must retain its distinct processed color")
                    let normal = try XCTUnwrap(normalQuoteColor)
                    XCTAssertLessThan(quoteColor.redComponent + quoteColor.greenComponent + quoteColor.blueComponent,
                                      normal.redComponent + normal.greenComponent + normal.blueComponent)
                } else { normalQuoteColor = quoteColor }
                let map = try XCTUnwrap(helper.malayalamDisplayMap, "one quote marker must not disable the document map")
                XCTAssertGreaterThan(map.fragments(forSourceRow: Int(row + 1)).count, 1)
                XCTAssertEqual((0..<session.screen.numberOfLines()).map { session.screen.screenCharArray(forLine: $0).data }, source)
                XCTAssertEqual(session.screen.cursorX(), cursor.0)
                XCTAssertEqual(session.screen.cursorY(), cursor.1)
            }
        }
        await withCheckedContinuation { continuation in DispatchQueue.main.async { DispatchQueue.main.async { continuation.resume() } } }
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testNaturalWholeClusterSelectionUsesConfiguredTextColor() throws {
        let (session, _, text, _) = try fixture()
        var profile = try XCTUnwrap(session.profile)
        profile[KEY_USE_SELECTED_TEXT_COLOR] = true
        profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = false
        session.profile = profile
        let row = session.screen.numberOfScrollbackLines()
        let helper = try XCTUnwrap(text.drawingHelper)
        let map = try XCTUnwrap(helper.colorMap as? iTermColorMap)
        map.setColor(.black, forKey: Int32(kColorMapForeground))
        map.setColor(.black, forKey: Int32(kColorMapBackground))
        map.setColor(.black, forKey: Int32(kColorMapSelection))
        map.setColor(.white, forKey: Int32(kColorMapSelectedText))
        helper.useSelectedTextColor = true
        helper.isFrontTextView = true
        let before = try XCTUnwrap(helper.malayalamLayout(atLine: row))
        let absolute = Int64(row) + session.screen.totalScrollbackOverflow()
        text.selection.begin(at: VT100GridAbsCoordMake(1, absolute),
            mode: iTermSelectionMode.kiTermSelectionModeCharacter, resume: false, append: false)
        text.selection.moveEndpoint(to: VT100GridAbsCoordMake(3, absolute))
        text.selection.endLive()
        XCTAssertEqual(text.selection.selectedIndexes(onAbsoluteLine: absolute), IndexSet(integersIn: 1..<3))
        let selected = try XCTUnwrap(helper.malayalamLayout(atLine: row))
        XCTAssertEqual(selected.attributedString.string, before.attributedString.string)
        XCTAssertEqual(selected.cellUTF16Boundaries, before.cellUTF16Boundaries)
        XCTAssertEqual(selected.naturalWidth, before.naturalWidth, accuracy: 0.001)
        let rgb = try foregroundColor(selected, at: 1)
        XCTAssertEqual(rgb.redComponent, 1, accuracy: 0.001)
        XCTAssertEqual(rgb.greenComponent, 1, accuracy: 0.001)
        XCTAssertEqual(rgb.blueComponent, 1, accuracy: 0.001)
        XCTAssertEqual(text.selectedText, "ക്ഷ")
        func whitePixels(includeSelection: Bool, name: String) throws -> Int {
            let bitmap = try renderedBitmap(text, row: row, includeSelection: includeSelection, name: name)
            var white = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    if min(color.redComponent, color.greenComponent, color.blueComponent) > 0.5 { white += 1 }
                }
            }
            print("\(name): \(white) white pixels in \(bitmap.pixelsWide) by \(bitmap.pixelsHigh)")
            return white
        }
        XCTAssertEqual(try whitePixels(includeSelection: false, name: "Malayalam-unselected-black"), 0)
        XCTAssertGreaterThan(try whitePixels(includeSelection: true, name: "Malayalam-selected-white"), 20)
        text.selection.clear()
        text.selection.begin(at: VT100GridAbsCoordMake(1, absolute),
            mode: iTermSelectionMode.kiTermSelectionModeCharacter, resume: false, append: false)
        text.selection.moveEndpoint(to: VT100GridAbsCoordMake(2, absolute))
        text.selection.endLive()
        let partial = try XCTUnwrap(helper.malayalamLayout(atLine: row))
        let partialRGB = try foregroundColor(partial, at: 1)
        XCTAssertEqual(partialRGB.redComponent, 0, accuracy: 0.001, "outline-only selection keeps ordinary foreground")
        XCTAssertEqual(partialRGB.greenComponent, 0, accuracy: 0.001)
        XCTAssertEqual(partialRGB.blueComponent, 0, accuracy: 0.001)
        XCTAssertEqual(partial.cellUTF16Boundaries, before.cellUTF16Boundaries)
        XCTAssertEqual(partial.naturalWidth, before.naturalWidth, accuracy: 0.001)
        XCTAssertEqual(text.selectedText, "ക്", "partial source ownership must not expand for painting")
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testNaturalColorCacheRespectsBlockContrastEligibility() throws {
        let (session, _, text, _) = try fixture()
        feed("\u{1b}[2J\u{1b}[H█A █ മലയാളം", to: session)
        let helper = try XCTUnwrap(text.drawingHelper)
        let map = try XCTUnwrap(helper.colorMap as? iTermColorMap)
        map.setColor(.black, forKey: Int32(kColorMapForeground))
        map.setColor(.black, forKey: Int32(kColorMapBackground))
        map.minimumContrast = 0.5
        map.dimmingAmount = 0
        map.mutingAmount = 0
        helper.minimumContrast = 0.5
        helper.didFinishSetup()
        let layout = try XCTUnwrap(helper.malayalamLayout(atLine: session.screen.numberOfScrollbackLines()))
        XCTAssertEqual(layout.attributedString.string, "█A █ മലയാളം")
        for index in [0, 1, 3] {
            let rgb = try foregroundColor(layout, at: index)
            let brightest = max(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
            if index == 1 {
                XCTAssertGreaterThan(brightest, 0.1, "ordinary text must receive minimum contrast after a block")
            } else {
                XCTAssertLessThan(brightest, 0.001, "blocks must keep their original black foreground")
            }
        }
        XCTAssertTrue(session.writes.isEmpty)
    }

    private func click(_ footer: iTermMalayalamCellStrip, column: Int) throws {
        let rect = footer.rect(forColumn: column)
        let point = footer.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
            modifierFlags: [], timestamp: 0, windowNumber: footer.window?.windowNumber ?? 0,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        footer.mouseDown(with: event)
    }

    func testNativeHitTestMatchesLinearOracleForExactAndNonexactPositions() throws {
        let cases: [(String, String, CGFloat)] = [
            ("Qക്ഷമലയാളംR", "NotoSansMalayalam-Regular", 0),
            ("कर्म कि क्ष", "DevanagariSangamMN", 0),
            ("e\u{301} 😀C A\u{200b}B", "Menlo", 0),
            ("\u{200B}", "Menlo", 0),
            ("│മലയാളം│कर्म│", "NotoSansMalayalam-Regular", 11)
        ]
        for (source, fontName, cellWidth) in cases {
            let font = try XCTUnwrap(NSFont(name: fontName, size: 20))
            var boundaries: [NSNumber] = [0]
            for scalar in source.unicodeScalars {
                let end = boundaries.last!.intValue + (scalar.value > 0xffff ? 2 : 1)
                boundaries.append(NSNumber(value: end))
                if scalar.value > 0xffff { boundaries.append(NSNumber(value: end)) }
            }
            let layout = try XCTUnwrap(iTermMalayalamRowLayout(
                attributedString: NSAttributedString(string: source, attributes: [.font: font]),
                cellUTF16Boundaries: boundaries, cellWidth: cellWidth))
            if cellWidth > 0 { XCTAssertNotNil(layout.anchoredGeometry) }
            // Every scalar boundary is supplied, so projections expose every resolved display boundary.
            var edges: [Int: iTermMalayalamNativeEdge] = [:]
            for column in boundaries.indices {
                let projection = try XCTUnwrap(layout.projection(atColumn: column))
                if projection.kind == .nativeEdge { edges[projection.utf16Index] = projection.nativeEdge }
            }
            let indices = edges.keys.sorted()
            XCTAssertFalse(indices.isEmpty)
            func columns(at index: Int) -> [NSNumber] {
                boundaries.indices.filter { boundaries[$0].intValue == index }.map { NSNumber(value: $0) }
            }
            func linear(_ x: CGFloat, reportingASCII: Bool) -> iTermMalayalamRowHit? {
                guard x.isFinite else { return nil }
                let text = source as NSString
                if reportingASCII {
                    for index in indices where index < text.length {
                        guard (0x20...0x7e).contains(Int(text.character(at: index))),
                              let leading = edges[index], let trailing = edges[index + 1],
                              leading.x < trailing.x, x >= leading.x, x < trailing.x else { continue }
                        let owned = columns(at: index).filter {
                            let next = $0.intValue + 1
                            return next < boundaries.count && boundaries[next].intValue == index + 1
                        }
                        if !owned.isEmpty { return iTermMalayalamRowHit(index: index, columns: owned, edge: leading) }
                    }
                }
                var best: iTermMalayalamRowHit?
                for index in indices {
                    let edge = edges[index]!
                    if let previous = best, abs(previous.nativeEdge.x - x) <= abs(edge.x - x) { continue }
                    best = iTermMalayalamRowHit(index: index, columns: columns(at: index), edge: edge)
                }
                return best
            }
            let xs = indices.map { edges[$0]!.x }
            var positions = xs + zip(xs, xs.dropFirst()).map { ($0 + $1) / 2 }
            positions += [xs.min()! - 100, xs.max()! + 100, 0, -0.0, .nan, .infinity, -.infinity]
            for reporting in [false, true] {
                for x in positions {
                    let expected = linear(x, reportingASCII: reporting)
                    let actual = layout.hitTest(nativeX: x, reportingASCII: reporting)
                    XCTAssertEqual(actual?.utf16Index, expected?.utf16Index, "\(source), x=\(x), reporting=\(reporting)")
                    XCTAssertEqual(actual?.logicalColumns, expected?.logicalColumns)
                    XCTAssertTrue(actual?.nativeEdge === expected?.nativeEdge)
                }
            }
        }
    }

    func testNaturalTextHitUsesClusterEdgesWhileStripSelectsInteriorCell() throws {
        let (session, _, text, footer) = try fixture()
        drawNotification(text)
        // Keep the tested row off the cursor row so horizontal pan is zero, without using Y geometry.
        feed("\r\n", to: session)
        let row = session.screen.numberOfScrollbackLines()
        let absolute = Int64(row) + session.screen.totalScrollbackOverflow()
        let cells = try XCTUnwrap(session.screen.screenCharArray(forLine: row))
        XCTAssertEqual((0..<4).map { ScreenCharToStr(cells.line.advanced(by: $0)) ?? "" },
                       ["Q", "ക്", "ഷ", "R"])
        let helper = try XCTUnwrap(text.drawingHelper)
        let layout = try XCTUnwrap(helper.malayalamLayout(atLine: row))
        XCTAssertEqual(layout.attributedString.string, "Qക്ഷR")
        let independentLine = CTLineCreateWithAttributedString(layout.attributedString)
        let start = CTLineGetOffsetForStringIndex(independentLine, 1, nil)
        let end = CTLineGetOffsetForStringIndex(independentLine, 4, nil)
        XCTAssertGreaterThan(end, start)
        let margin = CGFloat(iTermPreferences.sideMargins())
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        for (fraction, expectedColumn) in [(CGFloat(0.1), 1), (CGFloat(0.9), 3)] {
            let x = margin + start + fraction * (end - start)
            let column = try XCTUnwrap(helper.malayalamColumnFor(x: x, line: row))
            XCTAssertEqual(column.intValue, expectedColumn, "natural text chooses the nearest real cluster edge")
            XCTAssertNotEqual(column.intValue, 2, "the interior source cell has no invented text caret")
        }
        XCTAssertGreaterThan(helper.cellSize.width, 0)
        let interiorGridX = margin + 2 * helper.cellSize.width
        let interiorHit = try XCTUnwrap(helper.malayalamColumnFor(x: interiorGridX, line: row))
        XCTAssertNotEqual(interiorHit.intValue, 2, "a grid-interior coordinate cannot invent a grapheme-interior stop")
        try click(footer, column: 2)
        XCTAssertEqual(text.selection.selectedIndexes(onAbsoluteLine: absolute), IndexSet(integer: 2))
        XCTAssertEqual(text.selectedText, "ഷ", "the strip still selects the exact interior source cell")
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        let font = try XCTUnwrap(layout.attributedString.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        let alias = try XCTUnwrap(iTermMalayalamRowLayout(
            attributedString: NSAttributedString(string: "😀C", attributes: [.font: font]),
            cellUTF16Boundaries: [0, 2, 2, 3]))
        let asciiStart = try XCTUnwrap(alias.projection(atColumn: 2)?.nativeEdge)
        let asciiEnd = try XCTUnwrap(alias.projection(atColumn: 3)?.nativeEdge)
        let owned = try XCTUnwrap(alias.hitTest(nativeX: asciiStart.x + (asciiEnd.x - asciiStart.x) * 0.8,
                                               reportingASCII: true))
        XCTAssertEqual(owned.logicalColumns.map(\.intValue), [2], "C owns its interval, not the preceding wide-cell alias")
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testVisibleFooterClickRestoresKeyboardFocusWithoutClientInput() throws {
        var sizingTabs = [PTYTab]()
        defer {
            withExtendedLifetime(sizingTabs) {
                let drained = expectation(description: "sizing fixture callbacks drained")
                DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
                wait(for: [drained], timeout: 5)
            }
            iTermUserDefaults.userDefaults().set(true, forKey: "MalayalamNaturalRows")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let (session, view, text, footer) = try fixture()
        feed("\u{1b}[?1004l", to: session)
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 640, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        drawNotification(text)
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertFalse(window.firstResponder === text)
        let rect = footer.rect(forColumn: 1)
        let point = footer.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let content = try XCTUnwrap(window.contentView)
        let superview = try XCTUnwrap(content.superview)
        guard window.isVisible, !rect.isEmpty, !footer.isHiddenOrHasHiddenAncestor,
              content.hitTest(superview.convert(point, from: nil)) === footer else {
            XCTFail("visible sized window must hit the real wrapped session's footer")
            return
        }
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        window.sendEvent(event)
        guard text.selection.hasSelection else {
            XCTFail("local window event must reach footer selection before testing focus")
            return
        }
        XCTAssertTrue(window.firstResponder === text, "footer selection must restore terminal keyboard focus")
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertTrue(session.writes.isEmpty)
        let sizingProfile = try XCTUnwrap(session.profile)
        // The development ruler is restart-only and independent of natural text layout.
        let modes: [(Bool, Bool?)] = [(true, nil), (true, false), (true, true), (false, true)]
        for (natural, cellStrip) in modes {
            let defaults = iTermUserDefaults.userDefaults()
            defaults.set(natural, forKey: "MalayalamNaturalRows")
            if let cellStrip { defaults.set(cellStrip, forKey: "MalayalamCellStrip") }
            else { defaults.removeObject(forKey: "MalayalamCellStrip") }
            let enabled = natural && (cellStrip ?? false)
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            let sizingSession: FooterWriteCapturingSession
            let sizingView: SessionView
            let sizingText: PTYTextView
            if enabled {
                (sizingSession, sizingView, sizingText, _) = try fixture(initialText: "")
            } else {
                sizingSession = try XCTUnwrap(FooterWriteCapturingSession(synthetic: true))
                sessions.append(sizingSession)
                sizingSession.profile = sizingProfile
                let parent = iTermHeadlessWindowController(frame: NSRect(x: 0, y: 0, width: 640, height: 300))
                parents.append(parent)
                sizingSession.setScreenSize(NSSize(width: 640, height: 300), parent: parent)
                sizingSession.setPreferencesFromAddressBookEntry(sizingProfile)
                sizingView = try XCTUnwrap(sizingSession.genericView as? SessionView)
                sizingText = try XCTUnwrap(sizingSession.textview)
            }
            let strip = sizingView.subviews.compactMap { $0 as? iTermMalayalamCellStrip }.first
            XCTAssertEqual(strip != nil, enabled, "normal sessions must not create the development ruler")
            XCTAssertEqual(sizingView.footerReservedHeight, enabled ? 28 : 0, "disabled ruler must reserve no space")
            let tab = try XCTUnwrap(PTYTab(session: sizingSession, parentWindow: nil))
            sizingTabs.append(tab)
            // Every short pair: requested grid, actual pixel resize, and pane-title reservation.
            for first in 0..<3 {
                for second in 0..<3 {
                    var rows: Int32 = 40
                    var expanded = false
                    var title = false
                    for event in [first, second] {
                        switch event {
                        case 0: rows = rows == 40 ? 24 : 40
                        case 1: expanded.toggle()
                        default: title.toggle()
                        }
                        _ = sizingView.setShowTitle(title, adjustScrollView: true)
                        sizingSession.setSize(VT100GridSizeMake(110, rows))
                        let inverse = tab.size()
                        XCTAssertEqual(inverse.height, sizingView.compactFrame().height, accuracy: 0.001,
                                       "tab and view must reserve the same real decorations")
                        sizingView.setFrameSize(NSSize(width: inverse.width,
                            height: inverse.height + (expanded ? 2 * sizingText.lineHeight : 0)))
                        sizingView.updateScrollFrame()
                        let actual = sizingView.scrollview.contentSize
                        let advertised = sizingView.maximumPossibleScrollContentSize()
                        XCTAssertEqual(advertised.width, actual.width, accuracy: 0.001)
                        XCTAssertEqual(advertised.height, actual.height, accuracy: 0.001,
                                       "model sizing must use the space actually left above the footer")
                        let physicalRows = Int32(floor((actual.height - 2 * CGFloat(iTermPreferences.topBottomMargins())) / sizingText.lineHeight))
                        XCTAssertEqual(physicalRows, rows + (expanded ? 2 : 0), "requested grid must survive the real frame round trip")
                        _ = tab.fitSession(toCurrentViewSize: sizingSession)
                        XCTAssertEqual(sizingSession.screen.height(), physicalRows, "real PTYTab resize must update the model to actual content capacity")
                        XCTAssertEqual(tab.size().height, sizingView.frame.height, accuracy: 0.001)
                        XCTAssertEqual(strip?.frame.height ?? 0, enabled ? 28 : 0)
                    }
                }
            }
            XCTAssertTrue(sizingSession.writes.isEmpty)
        }
    }

    func testAwaitingDrawCannotSelectSource() throws {
        let (session, _, text, footer) = try fixture()
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        try click(footer, column: 0)
        XCTAssertFalse(text.selection.hasSelection, "awaiting footer must not select row zero")
        XCTAssertEqual(footer.columnCount, 0, "no hit targets before accepted state")
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testNaturalWrapSuppressesHoverAcrossClientModeSequences() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["MalayalamVisualWrap", "MalayalamNaturalRows", "HindiNaturalRows"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let (session, _, _, _) = try fixture(initialText: "")
        var probe = 0
        func report(_ kind: NSEvent.EventType, testOnly: Bool = false) -> Bool {
            probe += 1
            let coord = VT100GridCoordMake(Int32(probe % 30), Int32(probe % 4))
            return session.textViewReportMouseEvent(kind, modifiers: 0,
                button: kind == .mouseMoved ? MOUSE_BUTTON_NONE : MOUSE_BUTTON_LEFT,
                coordinate: coord, point: NSPoint(x: Int(coord.x), y: Int(coord.y)),
                delta: .zero, allowDragBeforeMouseDown: false, testOnly: testOnly)
        }
        // All three-event sequences of client re-enablement and both rendering gates.
        for first in 0..<6 {
            for second in 0..<6 {
                for third in 0..<6 {
                    var wrap = false
                    var script = false
                    var allMotion = false
                    defaults.set(false, forKey: keys[0])
                    defaults.set(false, forKey: keys[1])
                    defaults.set(false, forKey: keys[2])
                    feed("\u{1b}[?1002h\u{1b}[?1006h", to: session)
                    for action in [first, second, third] {
                        switch action {
                        case 0: allMotion = true; feed("\u{1b}[?1003h", to: session)
                        case 1: allMotion = false; feed("\u{1b}[?1002h", to: session)
                        case 2: wrap.toggle(); defaults.set(wrap, forKey: keys[0])
                        case 3: script.toggle(); defaults.set(script, forKey: keys[1]); defaults.set(false, forKey: keys[2])
                        case 4: script = true; defaults.set(false, forKey: keys[1]); defaults.set(true, forKey: keys[2])
                        default: script = false; defaults.set(false, forKey: keys[1]); defaults.set(false, forKey: keys[2])
                        }
                        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                        let expected = allMotion && !(wrap && script)
                        let context = "sequence=\([first, second, third]) action=\(action)"
                        session.writes.removeAll()
                        XCTAssertEqual(report(.mouseMoved, testOnly: true), expected, context)
                        XCTAssertTrue(session.writes.isEmpty, "probe must not write")
                        XCTAssertEqual(report(.mouseMoved), expected, context)
                        XCTAssertEqual(session.writes.count, expected ? 1 : 0, context)
                        session.writes.removeAll()
                        XCTAssertTrue(report(.leftMouseDown), context)
                        XCTAssertTrue(report(.leftMouseDragged), context)
                        XCTAssertTrue(report(.leftMouseUp), context)
                        XCTAssertEqual(session.writes.count, 3, "button reports remain intact: \(context)")
                    }
                }
            }
        }
    }

    func testNativeMouseDispatchReportsWrappedButton() async throws {
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["MalayalamVisualWrap", "MalayalamParagraphFlow", "CopySelection"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defaults.set(true, forKey: keys[0])
        defaults.set(false, forKey: keys[1])
        defaults.set(false, forKey: keys[2])
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        var profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
        profile[KEY_NORMAL_FONT] = "Monaco 18"
        profile[KEY_NON_ASCII_FONT] = "NotoSansMalayalam-Regular 18"
        profile[KEY_USE_NONASCII_FONT] = true
        profile[KEY_XTERM_MOUSE_REPORTING] = true
        profile[KEY_XTERM_MOUSE_REPORTING_ALLOW_CLICKS_AND_DRAGS] = true
        let terminal = try XCTUnwrap(PseudoTerminal(smartLayout: false,
            windowType: iTermThemedWindowType(.WINDOW_TYPE_NORMAL), savedWindowType: .WINDOW_TYPE_NORMAL,
            percentage: iTermPercentage(width: 0, height: 0), screen: -1, profile: profile))
        let controller = try XCTUnwrap(iTermController.sharedInstance())
        mouseTerminal = terminal
        controller.addTerminalWindow(terminal)
        let session = try XCTUnwrap(FooterWriteCapturingSession(synthetic: false))
        sessions.append(session)
        session.profile = profile
        terminal.setupSession(session, with: nil)
        terminal.insert(session, at: 0)
        let window = try XCTUnwrap(terminal.window)
        let text = try XCTUnwrap(session.textview)
        controller.currentTerminal = terminal
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.makeFirstResponder(text))
        NSApp.setActivationPolicy(.regular)
        NSRunningApplication.current.activate(options: [.activateIgnoringOtherApps])
        let focused = NSPredicate { _, _ in
            NSApp.isActive && controller.frontTextView() === text && window.firstResponder === text
        }
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: focused, object: nil)], timeout: 5)
        XCTAssertTrue(NSApp.isActive, "activation policy=\(NSApp.activationPolicy().rawValue)")
        guard NSApp.isActive else { return }
        XCTAssertTrue(controller.frontTextView() === text, "real registered terminal must own focus")
        XCTAssertTrue(window.firstResponder === text)
        session.setSize(VT100GridSizeMake(110, 39))
        session.wheelWritableTTY = true
        feed("\u{1b}[?1049h\u{1b}[?1003h\u{1b}[?1006h", to: session)
        for row in 1...35 {
            feed("\u{1b}[\(row);1H" + String(repeating: "മ", count: 90) + " ", to: session)
        }
        let buttonRow: Int32 = 34
        let column = session.screen.cursorX() - 1
        feed("CLICK\u{1b}[37;3H", to: session)
        _ = text.refresh()
        let scroll = try XCTUnwrap(text.enclosingScrollView)
        (scroll.verticalScroller as? PTYScroller)?.userScroll = true
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
        let piece = try XCTUnwrap(map.fragment(forColumn: Int(column), sourceRow: Int(buttonRow)))
        XCTAssertGreaterThan(piece.displayRow, 0, "target must be on a wrapped fragment")
        let layout = try XCTUnwrap(piece.layout)
        let local = try XCTUnwrap(piece.localColumn(Int(column), sourceRow: Int(buttonRow))).intValue
        let left = CTLineGetOffsetForStringIndex(layout.line, layout.cellUTF16Boundaries[local].intValue, nil)
        let right = CTLineGetOffsetForStringIndex(layout.line, layout.cellUTF16Boundaries[local + 1].intValue, nil)
        var point = text.point(for: VT100GridCoordMake(column, buttonRow))
        point.x = CGFloat(iTermPreferences.sideMargins()) + piece.originX + (left + right) / 2
        point.y += text.lineHeight / 2
        var requested = scroll.contentView.bounds
        requested.origin = NSPoint(x: 0, y: max(0, point.y - requested.height / 2))
        scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(requested).origin)
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertEqual(scroll.contentView.bounds, scroll.contentView.constrainBoundsRect(scroll.contentView.bounds),
                       "native mouse fixture must start within legal document bounds")
        point = text.point(for: VT100GridCoordMake(column, buttonRow))
        point.x = CGFloat(iTermPreferences.sideMargins()) + piece.originX + (left + right) / 2
        point.y += text.lineHeight / 2
        XCTAssertTrue(text.visibleRect.contains(point), "point=\(point), visible=\(text.visibleRect)")
        guard text.visibleRect.contains(point) else { return }
        let source = (0..<session.screen.numberOfLines()).map { session.screen.screenCharArray(forLine: $0).data }
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        session.writes.removeAll()
        MouseEventSynthesizer(window: window).click(at: text.convert(point, to: nil))
        XCTAssertEqual(session.writes.joined(), "\u{1b}[<0;\(column + 1);\(buttonRow + 1)M\u{1b}[<0;\(column + 1);\(buttonRow + 1)m")
        XCTAssertFalse(text.selection.hasSelection)
        XCTAssertEqual((0..<session.screen.numberOfLines()).map { session.screen.screenCharArray(forLine: $0).data }, source)
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        await withCheckedContinuation { continuation in DispatchQueue.main.async { DispatchQueue.main.async { continuation.resume() } } }
    }

    func testNativeWheelOwnershipTracksProfileAndClientModes() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings: [String: Any] = ["ProportionalScrollWheelReporting": false,
            "DoubleReportScrollWheel": false, "AlternateMouseScrollStringForUp": "",
            "AlternateMouseScrollStringForDown": ""]
        // Restore the real preference values, not assumed machine defaults.
        let restoredKeys = Array(settings.keys) + ["CopySelection", "MalayalamVisualWrap", "MalayalamParagraphFlow"]
        let previous = Dictionary(uniqueKeysWithValues: restoredKeys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            let drained = expectation(description: "queued margin work before fixture release")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
            for key in restoredKeys {
                if let value = previous[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 30)
        feed(String(repeating: "ചരിത്രം\r\n", count: 20) + "\u{1b}[?1049h\u{1b}[?1006h\u{1b}[Hമലയാളം", to: session)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        _ = text.refresh()
        let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
        var profile = try XCTUnwrap(session.profile)
        profile[KEY_ALLOW_ALTERNATE_MOUSE_SCROLL] = false
        profile[KEY_AUTOMATICALLY_ENABLE_ALTERNATE_MOUSE_SCROLL] = false
        profile[KEY_RESTRICT_MOUSE_REPORTING_TO_ALTERNATE_SCREEN_MODE] = true
        enum Event: CaseIterable { case reporting, wheelAllowed, clientMode, writable, up, down }
        let events = Event.allCases
        let traces: [[Event]] = [[]] + events.map { [$0] } + events.flatMap { a in events.map { [a, $0] } }
        // Two starts include the observed broken profile and the corrected preview contract.
        for initialReporting in [false, true] {
            for trace in traces {
                var reporting = initialReporting, allowed = true, client = true, writable = true
                func apply() {
                    profile[KEY_XTERM_MOUSE_REPORTING] = reporting
                    profile[KEY_XTERM_MOUSE_REPORTING_ALLOW_MOUSE_WHEEL] = allowed
                    session.setPreferencesFromAddressBookEntry(profile)
                    session.wheelWritableTTY = writable
                    feed(client ? "\u{1b}[?1000h" : "\u{1b}[?1000l", to: session)
                }
                apply()
                text.scrollEnd()
                scroller.userScroll = false
                XCTAssertGreaterThanOrEqual(view.scrollview.documentVisibleRect.maxY,
                    try XCTUnwrap(view.scrollview.documentView).frame.maxY - 1)
                // Observe both directions after every settings pair, including pairs without a wheel.
                for event in trace + [.up, .down] {
                    switch event {
                    case .reporting: reporting.toggle(); apply()
                    case .wheelAllowed: allowed.toggle(); apply()
                    case .clientMode: client.toggle(); apply()
                    case .writable: writable.toggle(); apply()
                    case .up, .down:
                        let source = (0..<session.screen.numberOfLines()).map { row -> Data in
                            let line = session.screen.screenCharArray(forLine: row)
                            return Data(bytes: line.line, count: Int(session.screen.width()) * MemoryLayout<screen_char_t>.stride)
                        }
                        let cursor = (session.screen.cursorX(), session.screen.cursorY())
                        let clip = view.scrollview.contentView.bounds
                        session.writes.removeAll()
                        let live = NSRect(x: CGFloat(iTermPreferences.sideMargins()),
                            y: CGFloat(session.screen.numberOfScrollbackLines()) * text.lineHeight,
                            width: CGFloat(session.screen.width()) * text.charWidth,
                            height: CGFloat(session.screen.height()) * text.lineHeight)
                        let visibleLive = text.visibleRect.intersection(live)
                        XCTAssertFalse(visibleLive.isEmpty, "wheel must start over visible live terminal cells")
                        guard !visibleLive.isEmpty else { return }
                        let target = text.convert(NSPoint(x: visibleLive.midX, y: visibleLive.midY), to: nil)
                        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line,
                            wheelCount: 1, wheel1: event == .up ? 1 : -1, wheel2: 0, wheel3: 0))
                        cg.location = CGPoint(x: target.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - target.y)
                        let wheel = try XCTUnwrap(NSEvent(cgEvent: cg))
                        XCTAssertEqual(wheel.locationInWindow.x, target.x, accuracy: 0.5)
                        XCTAssertEqual(wheel.locationInWindow.y, target.y, accuracy: 0.5)
                        XCTAssertTrue(visibleLive.contains(text.convert(wheel.locationInWindow, from: nil)))
                        text.scrollWheel(with: wheel)
                        let clientOwns = reporting && allowed && client && writable
                        let context = "start reporting=\(initialReporting), events=\(trace)"
                        if clientOwns {
                            XCTAssertEqual(session.writes.count, 1, context)
                            let report = session.writes.joined()
                            XCTAssertTrue(report.hasPrefix(event == .up ? "\u{1b}[<64;" : "\u{1b}[<65;"), context + report.debugDescription)
                            XCTAssertTrue(report.hasSuffix("M"), context)
                            XCTAssertEqual(view.scrollview.contentView.bounds, clip, "client owner must not also scroll local clip: " + context)
                        } else { XCTAssertTrue(session.writes.isEmpty, context) }
                        XCTAssertEqual(session.screen.cursorX(), cursor.0)
                        XCTAssertEqual(session.screen.cursorY(), cursor.1)
                        for row in 0..<session.screen.numberOfLines() {
                            let line = session.screen.screenCharArray(forLine: row)
                            XCTAssertEqual(Data(bytes: line.line, count: Int(session.screen.width()) * MemoryLayout<screen_char_t>.stride), source[Int(row)], context)
                        }
                    }
                }
            }
        }
        // Client reports must name the source cell under the rendered button, not a visual fragment.
        defaults.set(false, forKey: "CopySelection")
        defaults.set(true, forKey: "MalayalamVisualWrap")
        defaults.set(false, forKey: "MalayalamParagraphFlow")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        profile[KEY_XTERM_MOUSE_REPORTING] = true
        profile[KEY_XTERM_MOUSE_REPORTING_ALLOW_CLICKS_AND_DRAGS] = true
        session.setPreferencesFromAddressBookEntry(profile)
        session.wheelWritableTTY = true
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.makeFirstResponder(text))
        feed("\u{1b}[?1000h\u{1b}[?1006h\u{1b}[1;1H\u{1b}[2K" + String(repeating: "മ", count: 24) + " ", to: session)
        let buttonColumn = session.screen.cursorX() - 1
        feed("CLICK\u{1b}[2;3HASCII\u{1b}[6;1H", to: session)
        let buttonRow = session.screen.numberOfScrollbackLines()
        let mouseSource = (0..<session.screen.numberOfLines()).map { session.screen.screenCharArray(forLine: $0).data }
        let mouseCursor = (session.screen.cursorX(), session.screen.cursorY())
        var mouseNumber = 1000
        for (natural, width) in [(false, 640), (true, 180)] {
            defaults.set(natural, forKey: "MalayalamNaturalRows")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            view.setFrameSize(NSSize(width: CGFloat(width), height: view.compactFrame().height))
            _ = text.refresh()
            var point = text.point(for: VT100GridCoordMake(buttonColumn, buttonRow))
            let next = text.point(for: VT100GridCoordMake(buttonColumn + 1, buttonRow))
            point.x = (point.x + next.x) / 2
            point.y += text.lineHeight / 2
            if natural {
                let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
                let piece = try XCTUnwrap(map.fragment(forColumn: Int(buttonColumn), sourceRow: Int(buttonRow)))
                let layout = try XCTUnwrap(piece.layout)
                let local = try XCTUnwrap(piece.localColumn(Int(buttonColumn), sourceRow: Int(buttonRow))).intValue
                let left = CTLineGetOffsetForStringIndex(layout.line, layout.cellUTF16Boundaries[local].intValue, nil)
                let right = CTLineGetOffsetForStringIndex(layout.line, layout.cellUTF16Boundaries[local + 1].intValue, nil)
                XCTAssertEqual(point.x, CGFloat(iTermPreferences.sideMargins()) + piece.originX + (left + right) / 2, accuracy: 0.01)
            }
            scroller.userScroll = true
            let clip = view.scrollview.contentView
            clip.scroll(to: NSPoint(x: 0, y: max(0, point.y - 2 * text.lineHeight)))
            view.scrollview.reflectScrolledClipView(clip)
            XCTAssertGreaterThan(clip.bounds.minY, 0, "probe must include a genuinely scrolled viewport")
            point = text.point(for: VT100GridCoordMake(buttonColumn, buttonRow))
            let visibleNext = text.point(for: VT100GridCoordMake(buttonColumn + 1, buttonRow))
            point.x = (point.x + visibleNext.x) / 2
            point.y += text.lineHeight / 2
            XCTAssertTrue(text.visibleRect.contains(point))
            session.writes.removeAll()
            text.selection.clear()
            let reported = text.clientMouseCell(forViewPoint: point)
            XCTAssertEqual(reported.x, buttonColumn)
            XCTAssertEqual(reported.y, 0)
            var rightSide = point
            rightSide.x += (visibleNext.x - point.x) * 0.6
            XCTAssertEqual(text.clientMouseCell(forViewPoint: rightSide).x, buttonColumn,
                           "the right side of shaped ASCII C still belongs to C")
            var ascii = text.point(for: VT100GridCoordMake(2, buttonRow + 1))
            let asciiNext = text.point(for: VT100GridCoordMake(3, buttonRow + 1))
            ascii.x += (asciiNext.x - ascii.x) * 0.8
            ascii.y += text.lineHeight / 2
            XCTAssertTrue(text.visibleRect.contains(ascii))
            let asciiCell = text.clientMouseCell(forViewPoint: ascii)
            XCTAssertEqual(asciiCell.x, 2, "ASCII grid cells use containment, not selection rounding")
            XCTAssertEqual(asciiCell.y, 1)
            session.writes.removeAll()
            var end = text.point(for: VT100GridCoordMake(buttonColumn + 5, buttonRow))
            end.y += text.lineHeight / 2
            for (kind, target) in [(NSEvent.EventType.leftMouseDown, point), (.leftMouseDragged, end), (.leftMouseUp, end)] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: text.convert(target, to: nil),
                    modifierFlags: [.option], timestamp: Double(mouseNumber), windowNumber: window.windowNumber,
                    context: nil, eventNumber: mouseNumber, clickCount: 1, pressure: 1))
                mouseNumber += 1
                if kind == .leftMouseDown { text.mouseDown(with: event) }
                else if kind == .leftMouseDragged { text.mouseDragged(with: event) }
                else { text.mouseUp(with: event) }
            }
            XCTAssertEqual(text.selectedText, "CLICK", "Option-drag must use the displayed source cells")
            XCTAssertTrue(session.writes.isEmpty)
            XCTAssertEqual((0..<session.screen.numberOfLines()).map { session.screen.screenCharArray(forLine: $0).data }, mouseSource)
            XCTAssertEqual(session.screen.cursorX(), mouseCursor.0)
            XCTAssertEqual(session.screen.cursorY(), mouseCursor.1)
        }
        defaults.set(true, forKey: "MalayalamNaturalRows")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        // Clearing archived TUI frames must leave the inspected viewport inside the surviving grid.
        profile[KEY_SCROLLBACK_IN_ALTERNATE_SCREEN] = true
        session.setPreferencesFromAddressBookEntry(profile)
        let frame = (1...6).map { "\u{1b}[\($0);1H\u{1b}[5mമലയാളം FRAME \($0)\u{1b}[0m" }.joined()
        feed("\u{1b}[?1049h\u{1b}[2J" + frame + "\u{1b}[2J" + frame, to: session)
        _ = text.refresh()
        XCTAssertNotNil(text.drawingHelper.malayalamDisplayMap, "blink uses local grid fragments")
        XCTAssertNil(text.drawingHelper.malayalamLayout(atLine: session.screen.numberOfScrollbackLines()))
        let history = session.screen.numberOfScrollbackLines()
        XCTAssertGreaterThan(history, 6)
        let grid = (0..<6).map { session.screen.screenCharArray(forLine: history + $0).data }
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let clip = view.scrollview.contentView
        let document = try XCTUnwrap(view.scrollview.documentView)
        scroller.userScroll = true
        clip.scroll(to: NSPoint(x: 0, y: CGFloat(history - 4) * text.lineHeight))
        view.scrollview.reflectScrolledClipView(clip)
        XCTAssertGreaterThan(clip.bounds.minY, 6 * text.lineHeight)
        let before = "clip=\(clip.bounds), document=\(document.frame), text=\(text.frame), desired=\(text.desiredHeight)"
        session.writes.removeAll()
        session.clearScrollbackBuffer()
        let afterAction = "clip=\(clip.bounds), document=\(document.frame), text=\(text.frame), desired=\(text.desiredHeight)"
        let expectedHeight = max(clip.bounds.height, text.desiredHeight + CGFloat(iTermPreferences.topBottomMargins()))
        XCTAssertEqual(document.frame.height, expectedHeight, accuracy: 0.5,
                       "clear must complete its joined display refresh before returning")
        let geometry = XCTAttachment(string: "before: \(before)\nafter action: \(afterAction)")
        geometry.name = "clear-scrollback-viewport"
        geometry.lifetime = .keepAlways
        add(geometry)
        XCTAssertEqual(session.screen.numberOfScrollbackLines(), 0)
        XCTAssertTrue(session.screen.showingAlternateScreen())
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertEqual((0..<6).map { session.screen.screenCharArray(forLine: $0).data }, grid)
        XCTAssertLessThanOrEqual(clip.bounds.minY, document.frame.minY + max(0, document.frame.height - clip.bounds.height) + 0.5,
                                 "cleared history cannot remain the visible scroll target")
        XCTAssertGreaterThan(clip.bounds.intersection(document.frame).height, 0)
        let survivingInspection = clip.bounds
        XCTAssertTrue(scroller.userScroll, "clamping must not cancel deliberate inspection")
        session.clearScrollbackBuffer()
        XCTAssertEqual(clip.bounds, survivingInspection, "a second clear with no history preserves valid inspection")
        XCTAssertTrue(scroller.userScroll)
        XCTAssertEqual((0..<6).map { session.screen.screenCharArray(forLine: $0).data }, grid)
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testNativeWheelRoundTripsThroughPrivateTmuxDocument() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ITERM2_MALAYALAM_SCROLL_LIVE"] == "1",
                          "Explicit opt-in installed-tmux roundtrip")
        let tmux = "/opt/homebrew/bin/tmux"
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: tmux))
        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent("ml-wheel-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        let socket = root.appendingPathComponent("socket").path
        let config = root.appendingPathComponent("tmux.conf")
        try """
            set -s set-clipboard off
            set -g mouse on
            set -g status off
            set -g history-limit 1000
            bind -T copy-mode WheelUpPane send-keys -X -N 5 cursor-up
            bind -T copy-mode WheelDownPane send-keys -X -N 5 cursor-down
            """.write(to: config, atomically: true, encoding: .utf8)
        let environment = ["HOME": root.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                           "SHELL": "/bin/bash", "TERM": "xterm-256color", "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8"]
        let base = ["-u", "-S", socket, "-f", config.path]
        // Same Process/readback pattern as TmuxWorkgroupLiveHarness, but with a real PTY client.
        func control(_ args: [String]) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = base + args
            process.environment = environment
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, args.joined(separator: " "))
            return String(decoding: data, as: UTF8.self)
        }
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["RunJobsInServers", "ProportionalScrollWheelReporting", "DoubleReportScrollWheel"]
        let previous = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        for key in keys { defaults.set(false, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        defer {
            _ = try? control(["kill-server"])
            try? FileManager.default.removeItem(at: root)
            for key in keys {
                if let value = previous[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 100)
        session.forwardWritesToPTY = true
        defer {
            session.shell.delegate = nil
            session.shell.stop()
            let drained = expectation(description: "queued margin work before real fixture release")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
        }
        var profile = try XCTUnwrap(session.profile)
        profile[KEY_XTERM_MOUSE_REPORTING] = true
        profile[KEY_XTERM_MOUSE_REPORTING_ALLOW_MOUSE_WHEEL] = true
        profile[KEY_SCROLLBACK_IN_ALTERNATE_SCREEN] = false
        profile[KEY_ALLOW_ALTERNATE_MOUSE_SCROLL] = false
        profile[KEY_AUTOMATICALLY_ENABLE_ALTERNATE_MOUSE_SCROLL] = false
        session.profile = profile
        session.setPreferencesFromAddressBookEntry(profile)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = view
        session.setSize(VT100GridSizeMake(60, 10))
        let expected = (1...60).map { String(format: "ROW%03d മലയാളം", $0) }
        func active() -> String {
            let first = session.screen.numberOfScrollbackLines()
            return (first..<(first + session.screen.height())).map {
                session.screen.screenCharArray(forLine: $0).stringValue
            }.joined(separator: "\n")
        }
        func observed(_ label: String, _ predicate: @escaping () -> Bool) {
            let ready = expectation(for: NSPredicate { _, _ in predicate() }, evaluatedWith: nil)
            wait(for: [ready], timeout: 10)
            XCTAssertTrue(predicate(), label)
        }
        let program = "for ((i=1;i<=60;i++)); do printf 'ROW%03d മലയാളം' \"$i\"; ((i==60)) || printf '\\r\\n'; done; exec /bin/cat"
        func quote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let pane = "/bin/bash --noprofile --norc -c " + quote(program)
        let launched = expectation(description: "private PTY tmux client launched")
        session.shell.launch(withPath: "/usr/bin/env", arguments: ["-i"] + environment.sorted(by: { $0.key < $1.key }).map { $0.key + "=" + $0.value } +
            [tmux] + base + ["new-session", "-s", "document", pane], environment: environment,
            customShell: nil, gridSize: VT100GridSizeMake(60, 10), viewSize: view.frame.size,
            maybeScaleFactor: 1, isUTF8: true) { launched.fulfill() }
        wait(for: [launched], timeout: 10)
        observed("real child output parsed") { active().contains("ROW060") }
        XCTAssertGreaterThan(session.shell.pid, 0)
        XCTAssertTrue(session.textViewCanWriteToTTY(), "use real task writability, not the test override")
        _ = try control(["copy-mode", "-t", "document:0.0"])
        _ = try control(["send-keys", "-t", "document:0.0", "-X", "history-top"])
        observed("copy view starts at document top") { active().contains("ROW001") }
        func canonical() throws {
            let rows = try control(["capture-pane", "-p", "-J", "-S", "-", "-t", "document:0.0"])
                .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            XCTAssertEqual(rows, expected)
        }
        func wheel(up: Bool, pixel: Bool = false, expectedReport: Bool = true) throws {
            _ = text.refresh()
            let live = NSRect(x: CGFloat(iTermPreferences.sideMargins()),
                y: CGFloat(session.screen.numberOfScrollbackLines()) * text.lineHeight,
                width: CGFloat(session.screen.width()) * text.charWidth,
                height: CGFloat(session.screen.height()) * text.lineHeight)
            let visible = text.visibleRect.intersection(live)
            XCTAssertFalse(visible.isEmpty)
            guard !visible.isEmpty else { return }
            let point = text.convert(NSPoint(x: visible.midX, y: visible.midY), to: nil)
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: pixel ? .pixel : .line,
                wheelCount: 1, wheel1: up ? (pixel ? 27 : 1) : (pixel ? -27 : -1), wheel2: 0, wheel3: 0))
            cg.flags = [] // This fixture sends plain wheel input, independent of ambient keyboard state.
            cg.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
            let event = try XCTUnwrap(NSEvent(cgEvent: cg))
            XCTAssertTrue(event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty)
            XCTAssertTrue(visible.contains(text.convert(event.locationInWindow, from: nil)))
            let clip = view.scrollview.contentView.bounds
            session.writes.removeAll()
            text.scrollWheel(with: event)
            XCTAssertEqual(session.writes.count, expectedReport ? 1 : 0, "native event obeys the actual profile gate")
            if expectedReport {
                let report = try XCTUnwrap(session.writes.first)
                XCTAssertEqual(report.components(separatedBy: ";").first, "\u{1b}[<\(up ? 64 : 65)",
                               "plain wheel must emit the unmodified SGR button code")
                XCTAssertEqual(view.scrollview.contentView.bounds, clip, "client owns the immediate event")
            }
        }
        try canonical()
        let copyState = ["display", "-p", "-t", "document:0.0", "#{copy_cursor_x},#{copy_cursor_y},#{scroll_position}"]
        let beforeBlocked = try control(copyState)
        let sourceBeforeBlocked = active()
        profile[KEY_XTERM_MOUSE_REPORTING] = false
        session.profile = profile
        session.setPreferencesFromAddressBookEntry(profile)
        try wheel(up: false, expectedReport: false)
        XCTAssertEqual(try control(copyState), beforeBlocked, "observed bad profile cannot move the real tmux document")
        XCTAssertEqual(active(), sourceBeforeBlocked)
        try canonical()
        profile[KEY_XTERM_MOUSE_REPORTING] = true
        session.profile = profile
        session.setPreferencesFromAddressBookEntry(profile)
        for _ in 0..<14 { try wheel(up: false) }
        observed("native down reaches actual document bottom") { active().contains("ROW060") && !active().contains("ROW001") }
        XCTAssertTrue(try control(["display", "-p", "-t", "document:0.0", "#{pane_in_mode}"]).hasPrefix("1"))
        try canonical()
        for (columns, rows) in [(60, 6), (80, 12), (60, 10)] {
            session.setSize(VT100GridSizeMake(Int32(columns), Int32(rows)))
            observed("actual PTY resize acknowledged") {
                (try? control(["display", "-p", "-t", "document:0.0", "#{pane_width}x#{pane_height}"])) == "\(columns)x\(rows)\n"
            }
            try canonical()
        }
        for _ in 0..<14 { try wheel(up: true) }
        observed("native up returns actual document top") { active().contains("ROW001") && !active().contains("ROW060") }
        // A pixel scroll uses the same native conversion path, not a prebuilt mouse report.
        let beforePixel = session.screen.cursorY()
        try wheel(up: false, pixel: true)
        observed("pixel down moves actual client copy cursor") { session.screen.cursorY() != beforePixel }
        for _ in 0..<2 { try wheel(up: true) }
        observed("native top restored after pixel leg") { active().contains("ROW001") }
        try canonical()
        let image = try XCTUnwrap(text.renderImage(withLines: NSRange(location: Int(session.screen.numberOfScrollbackLines()),
            length: Int(session.screen.height())), includeMargins: true, backgroundColor: .black,
            showCursor: true, includeSelection: false))
        let attachment = XCTAttachment(image: image)
        attachment.name = "native-PTY-document-top"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testFooterScrollReachesLaterCellsWithoutClientInput() throws {
        let (session, view, text, footer) = try fixture()
        view.setFrameSize(NSSize(width: 640, height: view.frame.height))
        feed("\u{1b}[2J\u{1b}[HQക്ഷR" + String(repeating: "a", count: 16) + "Z" +
             String(repeating: "b", count: 19) + "\u{1b}[H", to: session)
        drawNotification(text)
        XCTAssertEqual(footer.visibleColumns, NSRange(location: 0, length: 20))
        XCTAssertTrue(footer.rect(forColumn: 20).isEmpty)
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let horizontal = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
            wheelCount: 2, wheel1: 0, wheel2: -240, wheel3: 0))
        footer.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: horizontal)))
        XCTAssertFalse(footer.rect(forColumn: 20).isEmpty, "horizontal scrolling must expose later source cells")
        XCTAssertFalse(text.selection.hasSelection, "navigation alone must not select source")
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertTrue(session.writes.isEmpty)
        guard !footer.rect(forColumn: 20).isEmpty else { return }
        drawNotification(text) // An unchanged client cursor must not undo independent navigation.
        XCTAssertFalse(footer.rect(forColumn: 20).isEmpty)
        try click(footer, column: 20)
        XCTAssertEqual(text.selectedText, "Z", "the revealed hit target must select the exact stored cell")
        let selected = text.selectedText
        let vertical = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line,
            wheelCount: 1, wheel1: 40, wheel2: 0, wheel3: 0))
        footer.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: vertical)))
        XCTAssertEqual(footer.visibleColumns.location, 0, "mouse wheel must navigate independently too")
        XCTAssertEqual(text.selectedText, selected)
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testWrappedDrawClickCopiesActualCellWithoutClientInput() throws {
        let (session, view, text, footer) = try fixture()
        drawNotification(text)
        guard footer.columnCount == Int(session.screen.width()) else {
            XCTFail("actual wrapped child must populate footer")
            return
        }
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let row = session.screen.numberOfScrollbackLines() + cursor.1 - 1
        let absolute = Int64(row) + session.screen.totalScrollbackOverflow()
        let source = try XCTUnwrap(session.screen.screenCharArray(forLine: row))
        let expected = ScreenCharToStr(source.line.advanced(by: 1)) ?? ""
        XCTAssertFalse(expected.isEmpty)
        try click(footer, column: 1)
        XCTAssertEqual(text.selection.selectedIndexes(onAbsoluteLine: absolute), IndexSet(integer: 1))
        XCTAssertEqual(text.selectedText, expected, "copy uses the exact stored source cell, not a whole-cluster expansion")
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertTrue(session.writes.isEmpty)
        XCTAssertLessThanOrEqual(footer.frame.maxY, view.scrollview.frame.minY)

        let other = try fixture()
        let beforeOtherDraw = footer.selectedColumns
        drawNotification(other.2)
        XCTAssertEqual(footer.selectedColumns, beforeOtherDraw, "another session's draw cannot change this footer")
        drawNotification(text)
        XCTAssertEqual(footer.selectedColumns, IndexSet(integer: 1))
        session.screen.performBlock(joinedThreads: { _, state, _ in state.maxScrollbackLines = 1 })
        feed(String(repeating: "filler\r\n", count: 12), to: session)
        guard session.screen.totalScrollbackOverflow() > absolute else {
            XCTFail("fixture must evict the displayed absolute row before its next draw")
            return
        }
        let before = text.selectedText
        let afterOutputCursor = (session.screen.cursorX(), session.screen.cursorY())
        try click(footer, column: 1) // The displayed absolute row has expired before its next draw.
        XCTAssertEqual(text.selectedText, before)
        XCTAssertEqual(session.screen.cursorX(), afterOutputCursor.0)
        XCTAssertEqual(session.screen.cursorY(), afterOutputCursor.1)
        XCTAssertTrue(session.writes.isEmpty)
    }

    private func prefixes(_ events: [Int], depth: Int, eventCount: Int = 4,
                          check: ([Int]) throws -> Void) throws {
        try check(events)
        if depth > 0 {
            for event in 0..<eventCount {
                try prefixes(events + [event], depth: depth - 1, eventCount: eventCount, check: check)
            }
        }
    }

    private func settleRefreshCallbacks() {
        let drained = expectation(description: "refresh callbacks drained")
        DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
        wait(for: [drained], timeout: 5)
    }

    func testWrappedBottomClickResumesFollowingAcrossScrollSequences() throws {
        try withVisualWrap {
            let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 80)
            view.setFrameSize(NSSize(width: 180, height: view.compactFrame().height))
            let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 180,
                height: view.compactFrame().height), styleMask: [.titled, .closable],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            windows.append(window)
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            XCTAssertTrue(window.makeFirstResponder(text))
            let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
            let clip = view.scrollview.contentView
            let line = String(repeating: "മലയാളം ", count: 10)
            var eventNumber = 2000
            // Append, inspect history, return to bottom, click. Exercise every three-event sequence.
            for screen in [false, true] {
                for sequence in 0..<64 {
                    feed("\u{1b}[?1049l\u{1b}[3J\u{1b}[2J\u{1b}[H", to: session)
                    session.clearScrollbackBuffer()
                    if screen { feed("\u{1b}[?1049h", to: session) }
                    feed(Array(repeating: line, count: 12).joined(separator: "\r\n"), to: session)
                    scroller.userScroll = false
                    _ = text.refresh()
                    for shift in [0, 2, 4] {
                        switch (sequence >> shift) & 3 {
                        case 0:
                            feed("\r\n" + line, to: session)
                        case 1:
                            scroller.userScroll = true
                            clip.scroll(to: .zero)
                            view.scrollview.reflectScrolledClipView(clip)
                        case 2:
                            scroller.userScroll = true
                            // Use the actual document extent, independently of the terminal row count.
                            var bounds = clip.bounds
                            bounds.origin.y = try XCTUnwrap(view.scrollview.documentView).frame.maxY
                            clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
                            view.scrollview.reflectScrolledClipView(clip)
                            XCTAssertGreaterThanOrEqual(clip.bounds.maxY,
                                try XCTUnwrap(view.scrollview.documentView).frame.maxY - 1,
                                "return-to-bottom must really reach the document end")
                        default:
                            let atBottom = clip.bounds.maxY >=
                                (try XCTUnwrap(view.scrollview.documentView).frame.maxY) - 1
                            XCTAssertEqual(text.scrolledToBottom, atBottom,
                                "screen=\(screen), sequence=\(sequence), step=\(shift)")
                            let point = NSPoint(x: 24, y: text.visibleRect.midY)
                            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                                let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind,
                                    location: text.convert(point, to: nil), modifierFlags: [],
                                    timestamp: Double(eventNumber), windowNumber: window.windowNumber,
                                    context: nil, eventNumber: eventNumber, clickCount: 1, pressure: 1))
                                eventNumber += 1
                                if kind == .leftMouseDown {
                                    text.mouseDown(with: event)
                                    // Model a selection lock even when this synthetic window receives first mouse.
                                    text.lockScroll()
                                }
                                else { text.mouseUp(with: event) }
                            }
                            XCTAssertEqual(scroller.userScroll, !atBottom,
                                "bottom=\(atBottom), visible=\(text.visibleRect), frame=\(text.frame), document=\(view.scrollview.documentVisibleRect)")
                        }
                        _ = text.refresh()
                        let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
                        XCTAssertGreaterThan(map.displayRowCount, map.sourceRowCount,
                            "the fixture must expand stored rows into more displayed rows")
                        if !scroller.userScroll {
                            let cursor = text.cursorFrame
                            let viewport = text.textDrawingHelperVisibleRectExcludingTopMargin()
                            XCTAssertGreaterThanOrEqual(cursor.minY, viewport.minY)
                            XCTAssertLessThanOrEqual(cursor.maxY, viewport.maxY)
                        }
                    }
                }
            }
            XCTAssertTrue(session.writes.isEmpty)
            settleRefreshCallbacks()
        }
    }

    private func withVisualWrap(_ enabled: Bool = true, paragraphFlow: Bool = false,
                                body: @MainActor () throws -> Void) rethrows {
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["MalayalamVisualWrap", "MalayalamParagraphFlow"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        defaults.set(enabled, forKey: keys[0])
        defaults.set(paragraphFlow, forKey: keys[1])
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        try body()
    }

    /// Checks the whole document geometry of one terminal against the terminal's own rows.
    private func assertDocumentGeometry(_ session: FooterWriteCapturingSession, _ view: SessionView,
                                        _ text: PTYTextView, _ trace: String) throws {
        let helper = try XCTUnwrap(text.drawingHelper)
        let map = try XCTUnwrap(helper.malayalamDisplayMap, "wrapping is on, so there is a map: \(trace)")
        // Thousands of rows per test: collect failures and report them once, instead of one XCTAssert per cell.
        var failures = [String]()
        func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
            if !condition && failures.count < 8 { failures.append(message()) }
        }
        let screen = session.screen
        let total = Int(screen.numberOfLines())
        let alternate = screen.showingAlternateScreen()
        expect(map.sourceRowCount == total, "source row count \(map.sourceRowCount) != \(total)")
        // Both screens retain natural geometry for every source row, including the oldest history.
        expect(map.leadingRows == 0, "leading rows \(map.leadingRows) != 0")
        let available = view.scrollview.documentVisibleRect.width - 2 * CGFloat(iTermPreferences.sideMargins()) - 2
        var displayRows = 0
        var row = 0
        while row < total {
            let pieces = map.fragments(forSourceRow: row)
            expect(!pieces.isEmpty, "row \(row) has no fragment")
            // (d) display rows increase strictly with source rows, with no gap between neighbours.
            expect(map.firstDisplayRow(forSourceRow: row) == displayRows, "row \(row) starts at the wrong display row")
            if let paragraph = pieces.first?.paragraph {
                // A run of source rows that the terminal wrapped is one paragraph with one set of fragments.
                let count = paragraph.rows.count
                let columns = paragraph.columns
                expect(paragraph.firstSourceRow == row, "paragraph starts at row \(row)")
                expect(paragraph.rows.map(\.row) == Array(row..<row + count), "paragraph rows are not consecutive at \(row)")
                for (offset, piece) in pieces.enumerated() {
                    expect(piece.paragraph === paragraph && piece.displayRow == displayRows + offset,
                           "row \(row) paragraph fragment numbering")
                    expect(map.fragment(atDisplayRow: displayRows + offset) === piece, "paragraph fragment at display row, row \(row)")
                }
                for member in row..<row + count {
                    let start = map.firstDisplayRow(forSourceRow: member)
                    expect(start >= displayRows && start < displayRows + pieces.count, "row \(member) starts outside its paragraph")
                    expect(map.fragments(forSourceRow: member).first === pieces.first, "row \(member) lost its paragraph")
                    expect(helper.malayalamLayout(atLine: Int32(member)) != nil, "paragraph row \(member) has no layout")
                }
                // (a) the fragments cover the whole paragraph, in order, with no gap and no overlap.
                let combined = paragraph.layout
                let text = combined.attributedString.string as NSString
                let flat = count * columns
                expect(pieces.first?.firstColumn == 0 && pieces.first?.sourceRange.location == 0,
                       "paragraph \(row) does not start at column 0")
                expect(pieces.last?.endColumn == flat && NSMaxRange(pieces.last?.sourceRange ?? NSRange()) == text.length,
                       "paragraph \(row) does not reach its end")
                for (left, right) in zip(pieces, pieces.dropFirst()) {
                    expect(left.endColumn == right.firstColumn && NSMaxRange(left.sourceRange) == right.sourceRange.location,
                           "paragraph \(row) has a gap or an overlap")
                }
                expect(pieces.map { combined.attributedString.attributedSubstring(from: $0.sourceRange).string }.joined() ==
                       combined.attributedString.string, "paragraph \(row) text is not recovered")
                // (j) every source cell of the run has exactly one display position, and maps back to itself.
                var covered: [Int] = []
                for piece in pieces {
                    covered += Array(piece.firstColumn..<piece.endColumn)
                    for column in piece.firstColumn..<piece.endColumn {
                        let cell = piece.sourceCell(forLocalColumn: column - piece.firstColumn).pointValue
                        expect(Int(cell.x) == column % columns && Int(cell.y) == paragraph.rows[column / columns].row,
                               "paragraph \(row) flat column \(column) maps to \(cell)")
                        let owner = map.fragment(forColumn: column % columns, sourceRow: paragraph.rows[column / columns].row)
                        expect(owner === piece, "flat column \(column) of paragraph \(row) has another display position")
                    }
                }
                expect(covered == Array(0..<flat), "paragraph \(row) cells are not covered exactly once")
                for piece in pieces {
                    // (b) no fragment is wider than the viewport, except one indivisible cluster.
                    guard let fragmentLayout = piece.layout else { expect(false, "paragraph \(row) fragment lacks a layout"); continue }
                    let ink = CTLineGetBoundsWithOptions(fragmentLayout.line, .useGlyphPathBounds)
                    let occupied = piece.originX + max(fragmentLayout.naturalWidth, ink.isNull ? 0 : ink.maxX)
                    expect(piece.oversizedCluster || occupied <= available + 0.000001,
                           "paragraph \(row) fragment is \(occupied) wide in \(available)")
                }
                // (i) no display row breaks inside a word, unless that one word is wider than the viewport.
                func space(_ index: Int) -> Bool { index < 0 || index >= text.length || text.character(at: index) == 0x20 }
                for piece in pieces.dropLast() {
                    let at = NSMaxRange(piece.sourceRange)
                    if space(at - 1) || space(at) { continue }
                    var low = at, high = at
                    while !space(low - 1) { low -= 1 }
                    while !space(high) { high += 1 }
                    let width = CTLineGetOffsetForStringIndex(combined.line, high, nil) -
                        CTLineGetOffsetForStringIndex(combined.line, low, nil)
                    expect(width > available, "paragraph \(row) breaks inside a word of width \(width) at \(at)")
                }
                displayRows += pieces.count
                row += count
                continue
            }
            for (offset, piece) in pieces.enumerated() {
                expect(piece.sourceRow == row && piece.displayRow == displayRows + offset, "row \(row) fragment numbering")
                expect(map.sourceRow(atDisplayRow: displayRows + offset) == row, "display row to source row, row \(row)")
                expect(map.fragment(atDisplayRow: displayRows + offset).sourceRow == row, "fragment at display row, row \(row)")
            }
            let source = try XCTUnwrap(screen.screenCharArray(forLine: Int32(row)))
            let layout = helper.malayalamLayout(atLine: Int32(row))
            let hasMalayalam = source.stringValue.unicodeScalars.contains { (0x0d00..<0x0d80).contains($0.value) }
            let plainAttribute = source.metadata.lineAttribute.rawValue != 0 // not single width
            expect((layout != nil) == (hasMalayalam && !plainAttribute), "row \(row) layout presence")
            // (l) a laid-out row that the terminal soft-wrapped into a single-width row (Malayalam or not) is
            // joined with it, so no continuation, not even a lone ".", is left on a display row of its own.
            // History and the alternate grid are separate screens: nothing wraps from one into the other.
            let seam = alternate && row == Int(screen.numberOfScrollbackLines()) - 1
            expect(!(row + 1 < total && source.eol != 0 && layout != nil && !seam &&
                     screen.screenCharArray(forLine: Int32(row + 1)).metadata.lineAttribute.rawValue == 0),
                   "row \(row) is soft wrapped into row \(row + 1) but was not joined")
            if let layout, let first = pieces.first, let last = pieces.last {
                // (a) the fragments cover the whole row, in order, with no gap and no overlap.
                expect(first.firstColumn == 0 && first.sourceRange.location == 0, "row \(row) does not start at column 0")
                expect(last.endColumn == layout.cellUTF16Boundaries.count - 1 &&
                       NSMaxRange(last.sourceRange) == layout.attributedString.length, "row \(row) does not reach its end")
                for (left, right) in zip(pieces, pieces.dropFirst()) {
                    expect(left.endColumn == right.firstColumn && NSMaxRange(left.sourceRange) == right.sourceRange.location,
                           "row \(row) has a gap or an overlap")
                }
                expect(pieces.map { layout.attributedString.attributedSubstring(from: $0.sourceRange).string }.joined() ==
                       layout.attributedString.string, "row \(row) text is not recovered")
                for piece in pieces {
                    // (b) no fragment is wider than the viewport, except one indivisible cluster.
                    guard let fragmentLayout = piece.layout else { expect(false, "row \(row) fragment lacks a layout"); continue }
                    let ink = CTLineGetBoundsWithOptions(fragmentLayout.line, .useGlyphPathBounds)
                    let occupied = piece.originX + max(fragmentLayout.naturalWidth, ink.isNull ? 0 : ink.maxX)
                    expect(piece.oversizedCluster || occupied <= available + 0.000001,
                           "row \(row) fragment is \(occupied) wide in \(available)")
                }
            } else {
                expect(layout == nil && pieces.count == 1 && pieces[0].layout == nil, "row \(row) must stay one plain row")
            }
            displayRows += pieces.count
            row += 1
        }
        // (h) the document height is the sum of the display rows.
        expect(map.displayRowCount == displayRows, "display row count \(map.displayRowCount) != \(displayRows)")
        expect(abs((text.desiredHeight - text.excess) - Double(displayRows) * Double(text.lineHeight)) < 0.0001,
               "document height \(text.desiredHeight - text.excess) != \(displayRows) rows")
        // (c) the cursor row is inside the document.
        let cursorRow = Int(screen.numberOfScrollbackLines()) + Int(screen.cursorY()) - 1
        expect(map.firstDisplayRow(forSourceRow: cursorRow) < displayRows, "cursor row is outside the document")
        expect(map.fragment(forColumn: Int(screen.cursorX()) - 1, sourceRow: cursorRow) != nil, "no fragment at the cursor")
        XCTAssertTrue(failures.isEmpty, "\(trace): " + failures.joined(separator: "; "))
    }

    func testPrimaryScreenWrapCoversWholeDocumentOverEveryShortSequence() throws {
        let previousBoundary = 300 // Historical cutoff, used only to size the fixture workload.
        let long = String(repeating: "കേ", count: 39)
        // 0 append ASCII, 1 append long Malayalam, 2 scroll one row into history, 3 push rows past the former history cutoff,
        // 4 narrower, 5 wider, 6 clear screen, 7 clear scrollback, 8 enter alternate screen, 9 leave alternate screen,
        // 10 append a Malayalam line that the terminal soft-wraps into 2 source rows, 11 the same into 3 source rows,
        // 12 a full 40 cell Malayalam row whose soft-wrapped continuation row is just ".", 13 the same with "abc".
        let eventNames = ["ascii", "malayalam", "scrollOne", "push", "narrower", "wider", "clearScreen",
                          "clearScrollback", "enterAlternate", "leaveAlternate", "soft2", "soft3", "dot", "asciiWord"]
        let softWord = "കവതലമ " // five one-cell letters and a space: 6 cells, so column 40 splits a word
        let fullRow = String(repeating: softWord, count: 6) + "കവതല" // exactly 40 cells
        try withVisualWrap {
            var sequences = 0
            // One terminal serves a hundred sequences: a new one per sequence is slow, and the cost grows with
            // the number of terminals made. Each sequence starts from a cleared screen, scrollback, width and
            // primary screen, and its first check below proves the start state.
            @MainActor func run(_ events: [Int], in terminal: (FooterWriteCapturingSession, SessionView, PTYTextView)) throws {
                let (session, view, text) = terminal
                feed("\u{1b}[?1049l\u{1b}[0m\u{1b}[2J\u{1b}[H", to: session)
                session.clearScrollbackBuffer()
                view.setFrameSize(NSSize(width: 640, height: view.frame.height))
                var counter = 0
                _ = text.refresh()
                try assertDocumentGeometry(session, view, text, "start of \(events.map { eventNames[$0] })")
                for (index, event) in events.enumerated() {
                    let trace = "sequence \(events.prefix(index + 1).map { eventNames[$0] })"
                    switch event {
                    case 0:
                        feed("ASCII \(counter)\r\n", to: session)
                    case 1:
                        feed(long + "\r\n", to: session)
                    case 2:
                        let before = session.screen.numberOfScrollbackLines()
                        var guardCount = 0
                        while session.screen.numberOfScrollbackLines() == before && guardCount < 20 {
                            feed("row \(counter)\r\n", to: session)
                            guardCount += 1
                        }
                    case 3:
                        var lines = ""
                        for line in 0..<(previousBoundary + 10) { lines += (line % 40 == 0 ? long : "push \(line)") + "\r\n" }
                        feed(lines, to: session)
                    case 4:
                        view.setFrameSize(NSSize(width: 360, height: view.frame.height))
                    case 5:
                        view.setFrameSize(NSSize(width: 640, height: view.frame.height))
                    case 6:
                        feed("\u{1b}[2J\u{1b}[H", to: session)
                    case 7:
                        session.clearScrollbackBuffer()
                    case 8:
                        feed("\u{1b}[?1049h", to: session)
                    case 9:
                        feed("\u{1b}[?1049l", to: session)
                    case 10:
                        feed(String(repeating: softWord, count: 10) + "\r\n", to: session)
                    case 11:
                        feed(String(repeating: softWord, count: 15) + "\r\n", to: session)
                    case 12:
                        feed(fullRow + ".\r\n", to: session)
                    default:
                        feed(fullRow + "abc\r\n", to: session)
                    }
                    counter += 1
                    _ = text.refresh()
                    try assertDocumentGeometry(session, view, text, trace)
                    XCTAssertTrue(session.writes.isEmpty, trace)
                }
                sequences += 1
            }
            @MainActor func every(_ prefix: [Int], depth: Int, in terminal: (FooterWriteCapturingSession, SessionView, PTYTextView)) throws {
                if depth == 0 { try run(prefix, in: terminal); return }
                for event in 0..<eventNames.count { try every(prefix + [event], depth: depth - 1, in: terminal) }
            }
            // Every sequence of length 3 also checks each of its shorter prefixes after every event.
            for first in 0..<eventNames.count {
                let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
                try every([first], depth: 2, in: (session, view, text))
                settleRefreshCallbacks()
                sessions.removeAll()
                parents.removeAll()
            }
            XCTAssertEqual(sequences, 2744)
        }
    }

    func testTerminalSoftWrappedRowsAreRejoinedAtWordBoundaries() throws {
        let softWord = "കവതലമ " // 6 cells; the 40 column terminal splits the 7th word in the middle
        for paragraphFlow in [false, true] {
            try withVisualWrap(paragraphFlow: paragraphFlow) {
                let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
                defer { settleRefreshCallbacks() }
                // Two soft-wrapped rows, a hard break, then three soft-wrapped rows with the cursor on the last
                // one, like a long prompt line being typed.
                feed(String(repeating: softWord, count: 10) + "\r\n" + String(repeating: softWord, count: 15), to: session)
                _ = text.refresh()
                let helper = try XCTUnwrap(text.drawingHelper)
                let map = try XCTUnwrap(helper.malayalamDisplayMap)
                let base = Int(session.screen.numberOfScrollbackLines())
                let label = "paragraph flow \(paragraphFlow)"
                let first = try XCTUnwrap(map.fragments(forSourceRow: base).first?.paragraph, label)
                let second = try XCTUnwrap(map.fragments(forSourceRow: base + 2).first?.paragraph, label)
                XCTAssertEqual(first.rows.map(\.row), [base, base + 1], label)
                XCTAssertEqual(second.rows.map(\.row), [base + 2, base + 3, base + 4], label)
                XCTAssertFalse(first === second, "a hard break ends the run: \(label)")
                XCTAssertGreaterThan(map.fragments(forSourceRow: base).count, 1, label)
                // The joined text wraps at word boundaries, so no fragment ends inside a word.
                let joined = first.layout.attributedString.string as NSString
                for piece in map.fragments(forSourceRow: base).dropLast() {
                    let end = NSMaxRange(piece.sourceRange)
                    XCTAssertTrue(joined.character(at: end - 1) == 0x20 || joined.character(at: end) == 0x20, label)
                }
                try assertDocumentGeometry(session, view, text, label)
                // The cursor is on the last source row of the joined run, on the paragraph's last display row.
                let cursorRow = base + Int(session.screen.cursorY()) - 1
                XCTAssertEqual(cursorRow, base + 4, label)
                let caret = try XCTUnwrap(map.fragment(forColumn: Int(session.screen.cursorX()) - 1, sourceRow: cursorRow), label)
                XCTAssertTrue(caret.paragraph === second, label)
                XCTAssertEqual(caret.displayRow, map.firstDisplayRow(forSourceRow: cursorRow + 1) - 1, label)
                XCTAssertNotNil(helper.malayalamX(forColumn: session.screen.cursorX() - 1, line: Int32(cursorRow)), label)
                // Selecting across the run still copies the source text, with no inserted newline.
                text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                    VT100GridAbsCoordRangeMake(0, Int64(base + 2), 10, Int64(base + 4)), 0, 0), mode: .kiTermSelectionModeCharacter)
                XCTAssertEqual(text.selectedText?.trimmingCharacters(in: .whitespaces),
                               String(repeating: softWord, count: 15).trimmingCharacters(in: .whitespaces), label)
                text.selection.clear()
                // Hit-testing reports source cells of the right row, on the display row that was hit.
                for member in [base, base + 1, base + 2, base + 3, base + 4] {
                    for column in 0..<40 {
                        guard let fragment = map.fragment(forColumn: column, sourceRow: member),
                              let x = helper.malayalamX(forColumn: Int32(column), line: Int32(member))?.doubleValue,
                              let cell = helper.malayalamCell(forX: CGFloat(x), displayRow: Int32(fragment.displayRow))?.pointValue
                        else { continue }
                        let back = try XCTUnwrap(map.fragment(forColumn: Int(cell.x), sourceRow: Int(cell.y)), label)
                        XCTAssertEqual(back.displayRow, fragment.displayRow, "row \(member) column \(column): \(label)")
                    }
                }
                let image = try XCTUnwrap(text.renderLines(toImage: NSRange(location: base, length: 5)), label)
                XCTAssertEqual(image.size.height, CGFloat(map.firstDisplayRow(forSourceRow: base + 5) -
                                                          map.firstDisplayRow(forSourceRow: base)) * text.lineHeight, label)
            }
        }
    }

    func testSoftWrappedMalayalamRowTakesItsAsciiContinuationRow() throws {
        let fullRow = String(repeating: "കവതലമ ", count: 6) + "കവതല" // exactly 40 cells
        for paragraphFlow in [false, true] {
            try withVisualWrap(paragraphFlow: paragraphFlow) {
                let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
                defer { settleRefreshCallbacks() }
                // Continuation rows of "." and of an ASCII word, then a line with a space and a dot.
                feed(fullRow + ".\r\n" + fullRow + "abc\r\n" + fullRow + " .\r\n", to: session)
                _ = text.refresh()
                let helper = try XCTUnwrap(text.drawingHelper)
                let map = try XCTUnwrap(helper.malayalamDisplayMap)
                // Three lines of two rows each; the cursor is on the row below them.
                let base = Int(session.screen.numberOfScrollbackLines()) + Int(session.screen.cursorY()) - 1 - 6
                for (index, tail) in [".", "abc", " ."].enumerated() {
                    let first = base + 2 * index
                    let label = "continuation \(tail.debugDescription), paragraph flow \(paragraphFlow)"
                    XCTAssertNotEqual(session.screen.screenCharArray(forLine: Int32(first)).eol, 0, "fixture: \(label)")
                    let paragraph = try XCTUnwrap(map.fragments(forSourceRow: first).first?.paragraph, label)
                    XCTAssertEqual(paragraph.rows.map(\.row), [first, first + 1], label)
                    XCTAssertTrue(paragraph === map.fragments(forSourceRow: first + 1).first?.paragraph, label)
                    // The continuation is drawn with its line, not on a display row of its own.
                    let joined = paragraph.layout.attributedString.string as NSString
                    XCTAssertTrue(joined.hasSuffix(tail), label)
                    for piece in map.fragments(forSourceRow: first) {
                        XCTAssertNotEqual(joined.substring(with: piece.sourceRange).trimmingCharacters(in: .whitespaces),
                                          tail.trimmingCharacters(in: .whitespaces), label)
                    }
                    XCTAssertNotNil(helper.malayalamLayout(atLine: Int32(first + 1)), "the continuation row has a layout to paint: \(label)")
                }
                try assertDocumentGeometry(session, view, text, "ascii continuation, paragraph flow \(paragraphFlow)")
            }
        }
    }

    func testSoftWrappedAsciiRunStaysPlainAndOldNaturalParagraphStaysJoined() throws {
        try withVisualWrap {
            let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
            defer { settleRefreshCallbacks() }
            // All-ASCII soft wrap: no layout, so no paragraph and the same single rows as before.
            feed(String(repeating: "abcdefghi ", count: 12) + "\r\n", to: session)
            _ = text.refresh()
            var map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            let asciiBase = Int(session.screen.numberOfScrollbackLines())
            XCTAssertNotEqual(session.screen.screenCharArray(forLine: Int32(asciiBase)).eol, 0, "fixture: ASCII row is soft wrapped")
            for row in asciiBase..<asciiBase + 3 {
                XCTAssertEqual(map.fragments(forSourceRow: row).count, 1)
                XCTAssertNil(map.fragments(forSourceRow: row)[0].layout)
            }
            // A soft-wrapped Malayalam row followed by an ASCII-only continuation takes that row into its paragraph.
            feed(String(repeating: "കവതലമ ", count: 7) + String(repeating: "abcdefghi ", count: 4) + "\r\n", to: session)
            _ = text.refresh()
            map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            // 42 Malayalam cells and 40 ASCII cells make three source rows: Malayalam, Malayalam plus ASCII, ASCII.
            let mixed = Int(session.screen.numberOfScrollbackLines()) + Int(session.screen.cursorY()) - 4
            XCTAssertEqual(session.screen.screenCharArray(forLine: Int32(mixed)).eol, 1)
            XCTAssertEqual(session.screen.screenCharArray(forLine: Int32(mixed + 1)).eol, 1)
            XCTAssertEqual(map.fragments(forSourceRow: mixed).first?.paragraph?.rows.map(\.row), [mixed, mixed + 1, mixed + 2])
            // A run that starts with ASCII-only rows stays as it was: the ASCII head is plain, the run starts at
            // the first row with natural script.
            feed(String(repeating: "abcdefghi ", count: 4) + "കവതലമ\r\n", to: session)
            _ = text.refresh()
            map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            let head = Int(session.screen.numberOfScrollbackLines()) + Int(session.screen.cursorY()) - 3
            XCTAssertEqual(session.screen.screenCharArray(forLine: Int32(head)).eol, 1)
            XCTAssertEqual(map.fragments(forSourceRow: head).count, 1, "an ASCII head row stays a plain row")
            XCTAssertNil(map.fragments(forSourceRow: head)[0].paragraph)
            XCTAssertNil(map.fragments(forSourceRow: head + 1).first?.paragraph, "a single natural row has nothing to join")
            // Appending past the former cutoff must not split a retained natural paragraph.
            let (historySession, historyView, historyText, _) = try fixture(initialText: "", scrollbackLines: 2000)
            feed(String(repeating: "x\r\n", count: 5), to: historySession)
            let run = Int(historySession.screen.numberOfScrollbackLines()) + Int(historySession.screen.cursorY()) - 1
            feed(String(repeating: "കവതലമ ", count: 15) + "\r\n", to: historySession) // 3 source rows
            feed(String(repeating: "y\r\n", count: 350), to: historySession)
            _ = historyText.refresh()
            let historyMap = try XCTUnwrap(historyText.drawingHelper.malayalamDisplayMap)
            XCTAssertEqual(historyMap.leadingRows, 0)
            let paragraph = try XCTUnwrap(historyMap.fragments(forSourceRow: run).first?.paragraph)
            XCTAssertEqual(paragraph.rows.map(\.row), [run, run + 1, run + 2], "the entire retained run stays joined")
            for row in run..<run + 3 {
                XCTAssertTrue(historyMap.fragments(forSourceRow: row).first?.paragraph === paragraph)
            }
            try assertDocumentGeometry(historySession, historyView, historyText, "old retained soft-wrapped run")
        }
    }

    func testStreamingSoftWrappedHistoryReusesPreparedRows() throws {
        try withVisualWrap {
            let (session, _, text, _) = try fixture(initialText: "", scrollbackLines: 20000)
            defer { settleRefreshCallbacks() }
            let line = String(repeating: "കവതലമ ", count: 15) + "\r\n" // three source rows
            feed(String(repeating: line, count: 400), to: session)
            _ = text.refresh()
            let helper = try XCTUnwrap(text.drawingHelper)
            // Every append gives the last history block a new identity, but only the new rows changed.
            var worst: UInt = 0
            for index in 0..<10 {
                let before = helper.malayalamRowLayoutPreparationCount
                feed(line, to: session)
                _ = text.refresh()
                worst = max(worst, helper.malayalamRowLayoutPreparationCount - before)
                XCTAssertNotNil(text.drawingHelper.malayalamDisplayMap, "append \(index)")
            }
            XCTAssertLessThanOrEqual(worst, 12, "rows prepared by one refresh after a three-row append")
            // An idle refresh prepares nothing.
            let idle = helper.malayalamRowLayoutPreparationCount
            _ = text.refresh()
            XCTAssertEqual(helper.malayalamRowLayoutPreparationCount, idle)
        }
    }

    func testSelectionBaselineConstructorRejectsDifferentTextAndChains() throws {
        let font = try XCTUnwrap(NSFont(name: "NotoSansMalayalam-Regular", size: 20))
        let foreground = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, foreground: NSColor.red.cgColor]
        let source = NSAttributedString(string: "Qക്ഷR", attributes: attributes)
        let boundaries: [NSNumber] = [0, 1, 3, 4, 5]
        let baseline = try XCTUnwrap(iTermMalayalamRowLayout(attributedString: source,
            cellUTF16Boundaries: boundaries, cellWidth: 12))
        let paint = NSMutableAttributedString(attributedString: source)
        paint.addAttribute(foreground, value: NSColor.green.cgColor, range: NSRange(location: 1, length: 3))
        let selected = try XCTUnwrap(iTermMalayalamRowLayout(attributedString: paint,
            cellUTF16Boundaries: boundaries, cellWidth: 12, selectionBaseline: baseline))
        XCTAssertTrue(selected.selectionBaseline === baseline)
        XCTAssertTrue(selected.hasEquivalentGeometry(to: baseline))
        XCTAssertNil(baseline.selectionBaseline)
        XCTAssertNil(iTermMalayalamRowLayout(attributedString: NSAttributedString(string: "Qക്ഷS", attributes: attributes),
            cellUTF16Boundaries: boundaries, cellWidth: 12, selectionBaseline: baseline))
        XCTAssertNil(iTermMalayalamRowLayout(attributedString: paint, cellUTF16Boundaries: boundaries,
            cellWidth: 12, selectionBaseline: selected))
    }

    func testSelectedOldHistoryReusesGeometryAndKeepsCurrentPaint() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let copyKeys = ["CopySelection", "CopyLastNewline"]
        let savedCopy = copyKeys.map { defaults.object(forKey: $0) }
        for key in copyKeys { defaults.set(false, forKey: key) }
        defer {
            settleRefreshCallbacks()
            for (key, value) in zip(copyKeys, savedCopy) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        try withVisualWrap {
            let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
            var profile = try XCTUnwrap(session.profile)
            profile[KEY_USE_SELECTED_TEXT_COLOR] = true
            profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = false
            profile[KEY_MINIMUM_CONTRAST] = 0
            profile[KEY_CURSOR_BOOST] = 0
            session.profile = profile
            session.setPreferencesFromAddressBookEntry(profile)
            session.setSize(VT100GridSizeMake(110, 6))
            let literal = "Qക്ഷR " + String(repeating: "മ", count: 90)
            feed(literal + "\r\n" + String(repeating: "newer output\r\n", count: 350), to: session)
            let source = session.screen.screenCharArray(forLine: 0).stringValueIncludingEmbeddedNulls
            let cursor = (session.screen.cursorX(), session.screen.cursorY())
            XCTAssertEqual(session.screen.screenCharArray(forLine: 0).stringValue, literal)
            XCTAssertEqual(session.screen.screenCharArray(forLine: 0).eol, Int32(EOL_HARD))
            XCTAssertGreaterThan(session.screen.numberOfScrollbackLines(), 300)
            XCTAssertFalse(session.screen.showingAlternateScreen())
            let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
            scroller.userScroll = true
            view.scrollview.contentView.scroll(to: .zero)
            view.scrollview.reflectScrolledClipView(view.scrollview.contentView)
            let helper = try XCTUnwrap(text.drawingHelper)
            let highlights = try XCTUnwrap(text.findOnPageHelper.value(forKey: "highlightMap") as? NSMutableDictionary)
            var whole = true, green = false, large = false, found = false
            @MainActor func select() {
                text.selection.clear()
                text.selection.begin(at: VT100GridAbsCoordMake(1, 0),
                    mode: .kiTermSelectionModeCharacter, resume: false, append: false)
                text.selection.moveEndpoint(to: VT100GridAbsCoordMake(whole ? 3 : 2, 0))
                text.selection.endLive()
            }
            @MainActor func colors() {
                session.screen.performBlock(joinedThreads: { _, state, _ in
                    state.mutateColorMap { colors in
                        colors.setColor(.red, forKey: Int32(kColorMapForeground))
                        colors.setColor(.black, forKey: Int32(kColorMapBackground))
                        colors.setColor(.black, forKey: Int32(kColorMapSelection))
                        colors.setColor(green ? .green : .white, forKey: Int32(kColorMapSelectedText))
                        colors.setColor(.yellow, forKey: Int32(kColorMapMatch))
                        colors.minimumContrast = 0
                        colors.dimmingAmount = 0
                        colors.mutingAmount = 0
                    }
                })
                session.sync()
            }
            @MainActor func font() throws {
                var profile = try XCTUnwrap(session.profile)
                profile[KEY_NORMAL_FONT] = "Monaco \(large ? 22 : 20)"
                profile[KEY_NON_ASCII_FONT] = "NotoSansMalayalam-Regular \(large ? 22 : 20)"
                text.setFontTable(FontTable.fontTable(forProfile: profile), horizontalSpacing: 1, verticalSpacing: 1)
            }
            @MainActor func check(_ events: [Int]) throws {
                _ = text.refresh()
                let layout = try XCTUnwrap(helper.malayalamLayout(atLine: 0))
                let currentFont = try XCTUnwrap(layout.attributedString.attribute(.font, at: 1, effectiveRange: nil) as? NSFont)
                XCTAssertEqual(currentFont.pointSize, large ? 22 : 20, "current font must not reuse stale geometry")
                XCTAssertGreaterThan(try XCTUnwrap(helper.malayalamDisplayMap).fragments(forSourceRow: 0).count, 1)
                XCTAssertEqual(text.selectedText, whole ? "ക്ഷ" : "ക്", "\(events)")
                for (index, color) in [(1, whole ? (green ? NSColor.green : .white) : .red),
                                       (0, found ? NSColor.black : .red)] {
                    let actual = try foregroundColor(layout, at: index)
                    let expected = try XCTUnwrap(color.usingColorSpace(.sRGB))
                    XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.001, "\(events)")
                    XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.001, "\(events)")
                    XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.001, "\(events)")
                }
                let builds = helper.malayalamRowLayoutBuildCount
                let preparations = helper.malayalamRowLayoutPreparationCount
                for _ in 0..<2 {
                    _ = text.refresh()
                    _ = try XCTUnwrap(helper.malayalamLayout(atLine: 0))
                    XCTAssertEqual(helper.malayalamRowLayoutBuildCount, builds, "unchanged selected refresh: \(events)")
                    if !found {
                        XCTAssertEqual(helper.malayalamRowLayoutPreparationCount, preparations,
                                       "unchanged pure-selection preparation: \(events)")
                    }
                }
                XCTAssertEqual(session.screen.screenCharArray(forLine: 0).stringValueIncludingEmbeddedNulls, source)
                XCTAssertEqual(session.screen.screenCharArray(forLine: 0).eol, Int32(EOL_HARD))
                XCTAssertEqual(session.screen.cursorX(), cursor.0)
                XCTAssertEqual(session.screen.cursorY(), cursor.1)
                XCTAssertEqual(session.screen.width(), 110)
                XCTAssertEqual(session.screen.height(), 6)
                XCTAssertEqual(session.screen.totalScrollbackOverflow(), 0)
                XCTAssertTrue(session.writes.isEmpty)
            }
            for first in 0..<4 {
                for second in 0..<4 {
                    whole = true; green = false; large = false; found = false
                    highlights.removeAllObjects()
                    colors(); try font(); select()
                    try check([])
                    for event in [first, second] {
                        switch event {
                        case 0: whole.toggle(); select()
                        case 1: green.toggle(); colors()
                        case 2: large.toggle(); try font()
                        default:
                            found.toggle()
                            if found { highlights[NSNumber(value: 0)] = Data([1]) }
                            else { highlights.removeAllObjects() }
                        }
                        try check([first, second, event])
                    }
                }
            }
            whole = false
            select()
            try check([4]) // Interior selection keeps ordinary paint while retaining its geometry baseline.
            text.selection.clear()
            _ = text.refresh()
            XCTAssertNil(try XCTUnwrap(helper.malayalamLayout(atLine: 0)).selectionBaseline,
                         "deselection must release the uncolored selection baseline")
            select()
            try check([4, 5])
            XCTAssertNotNil(try XCTUnwrap(helper.malayalamLayout(atLine: 0)).selectionBaseline,
                            "reselecting an interior cell must retain a baseline despite unchanged foreground")
        }
    }

    func testPreparedSelectionContextMatchesColdPaintAcrossShortPairs() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let copyKeys = ["CopySelection", "CopyLastNewline"]
        let savedCopy = copyKeys.map { defaults.object(forKey: $0) }
        for key in copyKeys { defaults.set(false, forKey: key) }
        defer {
            settleRefreshCallbacks()
            for (key, value) in zip(copyKeys, savedCopy) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        try withVisualWrap {
            let (session, _, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
            var profile = try XCTUnwrap(session.profile)
            profile[KEY_USE_SELECTED_TEXT_COLOR] = true
            profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = false
            profile[KEY_MINIMUM_CONTRAST] = 0.8
            profile[KEY_CURSOR_BOOST] = 0
            session.profile = profile
            session.setPreferencesFromAddressBookEntry(profile)
            session.setSize(VT100GridSizeMake(110, 6))
            session.screen.performBlock(joinedThreads: { _, state, _ in
                state.mutateColorMap { colors in
                    colors.setColor(NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1), forKey: Int32(kColorMapForeground))
                    colors.setColor(NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1), forKey: Int32(kColorMapSelectedText))
                    colors.setColor(.black, forKey: Int32(kColorMapBackground))
                    colors.setColor(.black, forKey: Int32(kColorMapSelection))
                    colors.minimumContrast = 0.8
                    colors.dimmingAmount = 0
                    colors.mutingAmount = 0
                }
            })
            session.sync()
            feed(String(repeating: "\u{1b}[2mQക്ഷR\u{1b}[0m\r\n", count: 2) +
                 String(repeating: "tail\r\n", count: 16), to: session)
            _ = text.refresh()
            let source = session.screen.screenCharArray(forLine: 0).data
            XCTAssertEqual(session.screen.screenCharArray(forLine: 1).data, source)
            let helper = try XCTUnwrap(text.drawingHelper)
            var selection = 0, front = true, pale = true
            @MainActor func select() {
                text.selection.clear()
                guard selection != 2 else { return }
                for row in 0..<2 {
                    text.selection.begin(at: VT100GridAbsCoordMake(1, Int64(row)),
                        mode: .kiTermSelectionModeCharacter, resume: false, append: row == 1)
                    let whole = (row == 0) == (selection == 0)
                    text.selection.moveEndpoint(to: VT100GridAbsCoordMake(whole ? 3 : 2, Int64(row)))
                    text.selection.endLive()
                }
                XCTAssertEqual(text.selection.selectedIndexes(onAbsoluteLine: 0), selection == 0 ? IndexSet(integersIn: 1..<3) : IndexSet(integer: 1))
                XCTAssertEqual(text.selection.selectedIndexes(onAbsoluteLine: 1), selection == 0 ? IndexSet(integer: 1) : IndexSet(integersIn: 1..<3))
            }
            @MainActor func check(_ trace: [Int]) throws -> NSColor {
                // No refresh after these overrides: direct queries exercise this exact paint configuration.
                helper.isFrontTextView = front
                helper.unfocusedSelectionColor = NSColor(srgbRed: pale ? 1 : 0, green: pale ? 1 : 0, blue: pale ? 1 : 0, alpha: 1)
                helper.minimumContrast = 0.8
                helper.useSelectedTextColor = true
                helper.didFinishSetup()
                helper.beginMalayalamMapPass(withPreviousSourceRowShift: 0)
                var warm = [iTermMalayalamRowLayout]()
                do {
                    for row: Int32 in [0, 1] { warm.append(try XCTUnwrap(helper.malayalamLayout(atLine: row))) }
                } catch { helper.endMalayalamMapPass(); throw error }
                helper.endMalayalamMapPass()
                let cold = try XCTUnwrap(text.perform(NSSelectorFromString("newDrawingHelperForOffscreenRendering"))?
                    .takeRetainedValue() as? iTermTextDrawingHelper)
                cold.selection = helper.selection
                cold.useSelectedTextColor = helper.useSelectedTextColor
                cold.isFrontTextView = helper.isFrontTextView
                cold.unfocusedSelectionColor = helper.unfocusedSelectionColor
                cold.minimumContrast = helper.minimumContrast
                cold.underlinedRange = helper.underlinedRange
                cold.didFinishSetup()
                for row: Int32 in [0, 1] {
                    let expected = try XCTUnwrap(cold.malayalamLayout(atLine: row))
                    XCTAssertEqual(warm[Int(row)].attributedString, expected.attributedString, "\(trace), row \(row)")
                    XCTAssertEqual(warm[Int(row)].cellUTF16Boundaries, expected.cellUTF16Boundaries)
                    XCTAssertTrue(warm[Int(row)].hasEquivalentGeometry(to: expected))
                    let repeated = try XCTUnwrap(helper.malayalamLayout(atLine: row))
                    XCTAssertEqual(repeated.attributedString, expected.attributedString, "unchanged direct query: \(trace)")
                    XCTAssertEqual(session.screen.screenCharArray(forLine: row).data, source)
                }
                XCTAssertTrue(session.writes.isEmpty)
                return try foregroundColor(warm[0], at: 1)
            }
            select()
            let focused = try check([])
            front = false
            let unfocused = try check([1])
            XCTAssertGreaterThan(abs(focused.redComponent - unfocused.redComponent), 0.1,
                                 "fixture: focus changes actual contrast-sensitive foreground, not just metadata")
            for first in 0..<4 {
                for second in 0..<4 {
                    selection = 0; front = true; pale = true; select()
                    _ = try check([])
                    for event in [first, second] {
                        switch event {
                        case 0: selection = (selection + 1) % 3; select()
                        case 1: front.toggle()
                        case 2: pale.toggle()
                        default:
                            let before = session.screen.contentIdentity(forLine: 0)
                            feed("tail\r\n", to: session)
                            _ = text.refresh() // Update source generations before reapplying direct-query configuration.
                            let after = session.screen.contentIdentity(forLine: 0)
                            XCTAssertTrue(before.generation != after.generation || before.mutationCount != after.mutationCount)
                        }
                        _ = try check([first, second, event])
                    }
                }
            }
        }
    }

    // The prepared-row cache may only return what a fresh preparation would draw.
    func testPreparedRowCacheNeverReturnsADifferentLayoutOverEverySequence() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let hindiSaved = defaults.object(forKey: "HindiNaturalRows")
        defer {
            if let hindiSaved { defaults.set(hindiSaved, forKey: "HindiNaturalRows") }
            else { defaults.removeObject(forKey: "HindiNaturalRows") }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let softLine = String(repeating: "കവതലമ ", count: 15)
        let names = ["soft", "ascii", "editRow", "attributes", "hyperlink", "toggleWidth", "paragraphFlow", "hindiMode"]
        try withVisualWrap {
            var sequences = 0
            @MainActor func run(_ events: [Int], in terminal: (FooterWriteCapturingSession, SessionView, PTYTextView)) throws {
                let (session, view, text) = terminal
                defaults.set(false, forKey: "MalayalamParagraphFlow")
                defaults.set(false, forKey: "HindiNaturalRows")
                iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                session.setSize(VT100GridSizeMake(40, 6))
                feed("\u{1b}[?1049l\u{1b}[0m\u{1b}[2J\u{1b}[H", to: session)
                session.clearScrollbackBuffer()
                var flow = false, hindi = false, narrow = false, counter = 0
                // Warm every cache with a screenful of rows that the events then change around.
                feed(String(repeating: softLine + "\r\n", count: 8), to: session)
                _ = text.refresh()
                for (index, event) in events.enumerated() {
                    let trace = "sequence \(events.prefix(index + 1).map { names[$0] })"
                    switch event {
                    case 0: feed(softLine + "\r\n", to: session)
                    case 1: feed("ASCII \(counter)\r\n", to: session)
                    case 2: feed("\u{1b}[3;1Hമലയാളം\(counter)", to: session)
                    case 3: feed("\u{1b}[4;1H\u{1b}[1;31mകവതലമ\u{1b}[0m", to: session)
                    case 4: feed("\u{1b}[5;1H\u{1b}]8;;http://example.com\u{1b}\\കവതലമ\u{1b}]8;;\u{1b}\\", to: session)
                    case 5:
                        narrow.toggle()
                        session.setSize(VT100GridSizeMake(narrow ? 30 : 40, 6))
                    case 6:
                        flow.toggle()
                        defaults.set(flow, forKey: "MalayalamParagraphFlow")
                        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                    default:
                        hindi.toggle()
                        defaults.set(hindi, forKey: "HindiNaturalRows")
                        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                    }
                    counter += 1
                    _ = text.refresh()
                    // Every shorter sequence runs on its own, so only the final state needs the fresh-layout check.
                    guard index == events.count - 1 else { continue }
                    let helper = try XCTUnwrap(text.drawingHelper)
                    let cold = try XCTUnwrap(text.perform(NSSelectorFromString("newDrawingHelperForOffscreenRendering"))?
                        .takeRetainedValue() as? iTermTextDrawingHelper)
                    cold.didFinishSetup()
                    let total = Int32(session.screen.numberOfLines())
                    var mismatches = [String]()
                    for row in max(0, total - 16)..<total {
                        let actual = helper.malayalamLayout(atLine: row)
                        let expected = cold.malayalamLayout(atLine: row)
                        if (actual == nil) != (expected == nil) || actual?.attributedString != expected?.attributedString ||
                            actual?.cellUTF16Boundaries != expected?.cellUTF16Boundaries {
                            mismatches.append("row \(row)")
                        }
                    }
                    XCTAssertTrue(mismatches.isEmpty, "\(trace): the cached layout differs from a fresh one at \(mismatches.prefix(5))")
                    XCTAssertTrue(session.writes.isEmpty, trace)
                }
                _ = view
                sequences += 1
            }
            @MainActor func every(_ prefix: [Int], depth: Int, in terminal: (FooterWriteCapturingSession, SessionView, PTYTextView)) throws {
                try run(prefix, in: terminal)
                if depth == 0 { return }
                // A fresh reference layout costs most of the time, so length 3 uses the events that change rows,
                // attributes, width or a setting; every event still takes part in every sequence of length 2.
                let wide = [0, 2, 3, 4, 5, 6]
                if prefix.count >= 2 && !prefix.allSatisfy(wide.contains) { return }
                for event in (prefix.count >= 2 ? wide : Array(0..<names.count)) {
                    try every(prefix + [event], depth: depth - 1, in: terminal)
                }
            }
            for first in 0..<names.count {
                let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
                try every([first], depth: 2, in: (session, view, text))
                settleRefreshCallbacks()
                sessions.removeAll()
                parents.removeAll()
            }
            XCTAssertEqual(sequences, 8 + 64 + 216) // lengths 1 and 2 over all events, length 3 over six of them
        }
    }

    func testSoftWrappedRunsAreUnchangedWithWrapOff() throws {
        try withVisualWrap(false) {
            let (session, _, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
            defer { settleRefreshCallbacks() }
            feed(String(repeating: "കവതലമ ", count: 15) + "\r\n", to: session)
            _ = text.refresh()
            XCTAssertNil(text.drawingHelper.malayalamDisplayMap)
            XCTAssertEqual(text.desiredHeight - text.excess, Double(session.screen.numberOfLines()) * Double(text.lineHeight), accuracy: 0.0001)
        }
    }

    func testPrimaryScreenWrapDrawsAnUnlayableRowAsOnePlainRow() throws {
        try withVisualWrap {
            let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
            let long = String(repeating: "കേ", count: 39)
            // A double-width line cannot be laid out. It sits between wrapped rows and must not end wrapping.
            feed(long + "\r\n\u{1b}#6wide\r\n" + long + "\r\n", to: session)
            _ = text.refresh()
            let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            let base = Int(session.screen.numberOfScrollbackLines())
            XCTAssertGreaterThan(map.fragments(forSourceRow: base).count, 1)
            XCTAssertEqual(map.fragments(forSourceRow: base + 1).count, 1)
            XCTAssertNil(map.fragments(forSourceRow: base + 1)[0].layout)
            XCTAssertGreaterThan(map.fragments(forSourceRow: base + 2).count, 1)
            try assertDocumentGeometry(session, view, text, "plain row between wrapped rows")
        }
    }

    func testPrimaryScreenWrapSwitchedOffKeepsTheUnwrappedGeometry() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let long = String(repeating: "കേ", count: 39)
        var unwrappedHeight: CGFloat = 0
        try withVisualWrap(false) {
            let (session, _, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
            feed(String(repeating: long + "\r\n", count: 320), to: session)
            _ = text.refresh()
            XCTAssertNil(text.drawingHelper.malayalamDisplayMap)
            unwrappedHeight = text.desiredHeight
            XCTAssertEqual(unwrappedHeight - text.excess, Double(session.screen.numberOfLines()) * Double(text.lineHeight), accuracy: 0.0001)
            defaults.set(true, forKey: "MalayalamVisualWrap")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            _ = text.refresh()
            XCTAssertNotNil(text.drawingHelper.malayalamDisplayMap)
            XCTAssertGreaterThan(text.desiredHeight, unwrappedHeight)
            // Natural rows off: no layout, so no map and the unwrapped geometry again.
            defaults.set(false, forKey: "MalayalamNaturalRows")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            _ = text.refresh()
            XCTAssertNil(text.drawingHelper.malayalamDisplayMap)
            XCTAssertEqual(text.desiredHeight, unwrappedHeight)
            defaults.set(true, forKey: "MalayalamNaturalRows")
            defaults.set(false, forKey: "MalayalamVisualWrap")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            _ = text.refresh()
            XCTAssertNil(text.drawingHelper.malayalamDisplayMap)
            XCTAssertEqual(text.desiredHeight, unwrappedHeight)
            settleRefreshCallbacks()
        }
    }

    func testPrimaryScreenOldHistoryKeepsNaturalWrappingAfterNewOutput() throws {
        try withVisualWrap {
            let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
            defer { settleRefreshCallbacks() }
            feed(String(repeating: "കേ", count: 39) + "\r\n", to: session)
            _ = text.refresh()
            let initial = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            XCTAssertGreaterThan(initial.fragments(forSourceRow: 0).count, 1,
                                 "fixture: the natural row really exceeds the viewport")
            let source = try XCTUnwrap(session.screen.screenCharArray(forLine: 0)).stringValue
            feed(String(repeating: "newer output\r\n", count: 350), to: session)
            _ = text.refresh()
            XCTAssertFalse(session.screen.showingAlternateScreen())
            XCTAssertGreaterThan(session.screen.numberOfLines(), 300)
            XCTAssertEqual(session.screen.totalScrollbackOverflow(), 0, "the source row was not evicted")
            let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
            scroller.userScroll = true
            view.scrollview.contentView.scroll(to: .zero)
            view.scrollview.reflectScrolledClipView(view.scrollview.contentView)
            _ = text.refresh()
            let history = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            XCTAssertNotNil(history.sourceLayout(forRow: 0), "old retained history must keep its natural layout")
            XCTAssertGreaterThan(history.fragments(forSourceRow: 0).count, 1,
                                 "newer output must not turn an older wrapped row into one clipped row")
            XCTAssertEqual(session.screen.screenCharArray(forLine: 0).stringValue, source)
            XCTAssertTrue(session.writes.isEmpty)
        }
    }

    func testPrimaryScreenHistoryOverflowKeepsTheViewOnItsWrappedSourceRow() throws {
        try withVisualWrap {
            // Only 400 rows are kept, so appending drops the oldest rows without flattening retained history.
            let previousBoundary = 300 // Historical cutoff, used only to verify the fixture reaches older history.
            let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 400)
            defer { settleRefreshCallbacks() }
            let long = String(repeating: "കേ", count: 39)
            var lines = ""
            for line in 0..<390 { lines += (line % 7 == 0 ? long : "line \(line)") + "\r\n" }
            feed(lines, to: session)
            _ = text.refresh()
            let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
            scroller.userScroll = true
            let clip = view.scrollview.contentView
            let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            // A middle-history row survives 100 appends, then lies beyond the former 300-row cutoff.
            let target = try XCTUnwrap((map.sourceRowCount / 3..<map.sourceRowCount).first {
                map.fragments(forSourceRow: $0).count > 1
            }, "fixture: a wrapped row that survives the later overflow")
            clip.scroll(to: NSPoint(x: 0, y: CGFloat(map.firstDisplayRow(forSourceRow: target)) * text.lineHeight))
            view.scrollview.reflectScrolledClipView(clip)
            _ = text.refresh()
            let absoluteTarget = Int64(target) + session.screen.totalScrollbackOverflow()
            XCTAssertEqual(text.firstVisibleAbsoluteLineNumber, absoluteTarget)
            var droppedAny = false
            for step in 0..<20 {
                feed((0..<5).map { line in (line == 2 ? long : "more \(step) \(line)") + "\r\n" }.joined(), to: session)
                _ = text.refresh()
                droppedAny = droppedAny || session.screen.totalScrollbackOverflow() > 0
                let now = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
                XCTAssertEqual(text.firstVisibleAbsoluteLineNumber, absoluteTarget, "step \(step)")
                XCTAssertEqual(text.absoluteScrollPosition, absoluteTarget, "step \(step)")
                let row = Int(absoluteTarget - session.screen.totalScrollbackOverflow())
                XCTAssertEqual(CGFloat(now.firstDisplayRow(forSourceRow: row)) * text.lineHeight,
                               clip.bounds.origin.y, accuracy: 0.0001, "step \(step)")
            }
            XCTAssertTrue(droppedAny, "fixture must overflow the scrollback limit")
            let final = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            let row = Int(absoluteTarget - session.screen.totalScrollbackOverflow())
            XCTAssertGreaterThanOrEqual(row, 0, "the inspected source row must remain retained")
            XCTAssertGreaterThan(final.sourceRowCount - row, previousBoundary, "fixture: inspected history is older than the former cutoff")
            XCTAssertEqual(final.leadingRows, 0)
            XCTAssertGreaterThan(final.fragments(forSourceRow: row).count, 1, "retained history stays naturally wrapped")
        }
    }

    func testAlternateScreenVisualWrapAddsPresentationHeightWithoutChangingSource() throws {
        defer {
            // Margin-color updates are queued by refresh. Finish them before releasing their source fixtures.
            let drained = expectation(description: "fixture refresh callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
        }
        let defaults = iTermUserDefaults.userDefaults()
        let saved = defaults.object(forKey: "MalayalamVisualWrap")
        addTeardownBlock {
            if let saved { defaults.set(saved, forKey: "MalayalamVisualWrap") }
            else { defaults.removeObject(forKey: "MalayalamVisualWrap") }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        defaults.set(false, forKey: "MalayalamVisualWrap")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, view, text, _) = try fixture(initialText: "")
        feed("\u{1b}[?1049h\u{1b}[2J\u{1b}[H" + String(repeating: "കേ", count: 39) + "\r\nASCII\r\n", to: session)
        XCTAssertTrue(session.screen.showingAlternateScreen())
        XCTAssertEqual(session.screen.numberOfScrollbackLines(), 0)
        let first = try XCTUnwrap(session.screen.screenCharArray(forLine: 0)).stringValue
        let second = try XCTUnwrap(session.screen.screenCharArray(forLine: 1)).stringValue
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let sourceLines = session.screen.numberOfLines()
        let sourceWidth = session.screen.width()
        let layout = try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: 0))
        XCTAssertGreaterThan(layout.naturalWidth, view.scrollview.contentSize.width,
                             "fixture must genuinely overflow the real viewport without client wrapping")
        let unwrappedHeight = text.desiredHeight
        let boxCursor = try XCTUnwrap(ITermCursorType(rawValue: 2)) // Existing CURSOR_BOX enum value.
        let baselineHelper = try XCTUnwrap(text.drawingHelper)
        baselineHelper.cursorType = boxCursor
        baselineHelper.cursorCoord = VT100GridCoordMake(0, 1) // ASCII row, not the Malayalam native caret.
        let ordinaryCursor = baselineHelper.cursorFrameForSolidRectangle
        defaults.set(true, forKey: "MalayalamVisualWrap")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        _ = text.refresh()
        XCTAssertGreaterThan(text.desiredHeight, unwrappedHeight,
                             "alternate-screen visual fragments must reserve height before the following ASCII row")
        XCTAssertEqual(try XCTUnwrap(session.screen.screenCharArray(forLine: 0)).stringValue, first)
        XCTAssertEqual(try XCTUnwrap(session.screen.screenCharArray(forLine: 1)).stringValue, second)
        XCTAssertEqual(session.screen.numberOfLines(), sourceLines)
        XCTAssertEqual(session.screen.width(), sourceWidth)
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertTrue(session.writes.isEmpty)

        // Every short prefix of width, addressed redraw, rollout mode and screen transitions.
        // These are native geometry/source checks, not physical mouse-input proof.
        func check(_ events: [Int]) throws {
            // CSI 2 J does not reset terminal history. Independent prefixes need independent terminals.
            defaults.set(false, forKey: "MalayalamVisualWrap")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            let (session, view, text, _) = try fixture(initialText: "")
            feed("\u{1b}[?1049h\u{1b}[2J\u{1b}[H" + String(repeating: "കേ", count: 39) + "\r\nASCII\r\n", to: session)
            let unwrappedHeight = text.desiredHeight
            XCTAssertEqual(session.screen.numberOfScrollbackLines(), 0, "fresh prefix fixture: \(events)")
            var enabled = true
            var narrow = false
            var short = false
            var alternate = true
            defaults.set(true, forKey: "MalayalamVisualWrap")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            for (index, event) in events.enumerated() {
                let trace = "event prefix \(Array(events.prefix(index + 1)))"
                switch event {
                case 0:
                    narrow.toggle()
                    view.setFrameSize(NSSize(width: narrow ? 360 : 640, height: view.frame.height))
                case 1:
                    short.toggle()
                    // Real CUP/EL repaint replaces a source row without inserting a protocol line.
                    feed("\u{1b}[1;1H\u{1b}[2K" + String(repeating: "കേ", count: short ? 3 : 39) +
                         "\u{1b}[2;1HASCII\u{1b}[K\u{1b}[3;1H", to: session)
                case 2:
                    enabled.toggle()
                    defaults.set(enabled, forKey: "MalayalamVisualWrap")
                    iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                default:
                    alternate.toggle()
                    feed(alternate ? "\u{1b}[?1049h" : "\u{1b}[?1049l", to: session)
                    feed("\u{1b}[2J\u{1b}[H" + String(repeating: "കേ", count: short ? 3 : 39) + "\r\nASCII\r\n", to: session)
                }
                _ = text.refresh()
                let helper = try XCTUnwrap(text.drawingHelper)
                let source = try XCTUnwrap(session.screen.screenCharArray(forLine: 0)).stringValue
                let following = try XCTUnwrap(session.screen.screenCharArray(forLine: 1)).stringValue
                XCTAssertEqual(source.replacingOccurrences(of: "\0", with: ""), String(repeating: "കേ", count: short ? 3 : 39), trace)
                XCTAssertEqual(following.replacingOccurrences(of: "\0", with: ""), "ASCII", trace)
                XCTAssertEqual(session.screen.cursorX(), 1, trace)
                XCTAssertEqual(session.screen.cursorY(), 3, trace)
                XCTAssertEqual(session.screen.numberOfScrollbackLines(), 0, trace)
                XCTAssertEqual(session.screen.width(), sourceWidth, trace)
                XCTAssertEqual(session.screen.numberOfLines(), sourceLines, trace)
                if enabled && alternate {
                    let map = try XCTUnwrap(helper.malayalamDisplayMap, "enabled alternate-grid mapping: \(trace)")
                    let pieces = map.fragments(forSourceRow: 0)
                    XCTAssertFalse(pieces.isEmpty)
                    XCTAssertEqual(map.firstDisplayRow(forSourceRow: 1), pieces.count)
                    if !short { XCTAssertGreaterThan(pieces.count, 1) }
                    let layout = try XCTUnwrap(helper.malayalamLayout(atLine: 0))
                    let recovered = pieces.map { layout.attributedString.attributedSubstring(from: $0.sourceRange).string }.joined()
                    XCTAssertEqual(recovered, layout.attributedString.string, "visual breaks must not insert source newlines")
                    for fragment in pieces {
                        let piece = try XCTUnwrap(fragment.layout)
                        let ink = CTLineGetBoundsWithOptions(piece.line, .useGlyphPathBounds)
                        let occupied = fragment.originX + max(piece.naturalWidth, ink.isNull ? 0 : ink.maxX)
                        let available = view.scrollview.documentVisibleRect.width - 2 * CGFloat(iTermPreferences.sideMargins()) - 2
                        if fragment.oversizedCluster {
                            XCTAssertGreaterThan(occupied, available)
                            let interior = (fragment.firstColumn + 1..<fragment.endColumn).contains {
                                guard let position = layout.projection(atColumn: $0) else { return false }
                                return position.kind == .nativeEdge && position.utf16Index > fragment.sourceRange.location &&
                                    position.utf16Index < NSMaxRange(fragment.sourceRange)
                            }
                            XCTAssertFalse(interior, "only one indivisible native interval may overflow")
                        } else {
                            XCTAssertLessThanOrEqual(occupied, available + 0.000001)
                        }
                        for column in fragment.firstColumn..<fragment.endColumn {
                            guard let edge = piece.projection(atColumn: column - fragment.firstColumn)?.nativeEdge else { continue }
                            let x = CGFloat(iTermPreferences.sideMargins()) + fragment.originX + edge.x
                            let hit = try XCTUnwrap(helper.malayalamColumnFor(x: x, displayRow: Int32(fragment.displayRow)))
                            let candidate = Int(hit.intValue) - fragment.firstColumn
                            XCTAssertTrue(try XCTUnwrap(piece.hitTest(nativeX: edge.x)).logicalColumns.contains(NSNumber(value: candidate)))
                        }
                    }
                    // Exact source ownership spans fragments; selected extraction has no visual newline.
                    text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                        VT100GridAbsCoordRangeMake(0, 0, short ? 3 : 39, 0), 0, 0), mode: .kiTermSelectionModeCharacter)
                    XCTAssertEqual(text.selectedText, String(repeating: "കേ", count: short ? 3 : 39))
                    var partial = ObjCBool(false)
                    let rects = try XCTUnwrap(helper.malayalamSelectionRects(NSRange(location: 0, length: short ? 3 : 39),
                        layout: layout, line: 0, partial: &partial))
                    XCTAssertFalse(partial.boolValue)
                    XCTAssertEqual(rects.count, pieces.count)
                    text.selection.clear()
                    let image = try XCTUnwrap(text.renderLines(toImage: NSRange(location: 0, length: 2)))
                    XCTAssertEqual(image.size.height, CGFloat(map.firstDisplayRow(forSourceRow: 2)) * text.lineHeight)
                    XCTAssertEqual(text.superview?.frame.height, text.frame.height + CGFloat(iTermPreferences.topBottomMargins()), "production wrapper follows presentation height")
                    let originalType = helper.cursorType
                    let originalCoord = helper.cursorCoord
                    helper.cursorType = boxCursor
                    helper.cursorCoord = VT100GridCoordMake(0, 1)
                    let shiftedCursor = helper.cursorFrameForSolidRectangle
                    XCTAssertEqual(shiftedCursor.width, ordinaryCursor.width, "ASCII keeps the configured box cursor")
                    XCTAssertEqual(shiftedCursor.height, ordinaryCursor.height)
                    XCTAssertEqual(shiftedCursor.origin.y - ordinaryCursor.origin.y,
                        CGFloat(map.firstDisplayRow(forSourceRow: 1) - 1) * text.lineHeight)
                    helper.cursorType = originalType
                    helper.cursorCoord = originalCoord
                } else if enabled {
                    // Primary screen with wrapping on: it has a map now, and six rows sit inside the window.
                    XCTAssertEqual(try XCTUnwrap(helper.malayalamDisplayMap, trace).leadingRows, 0, trace)
                } else {
                    XCTAssertNil(helper.malayalamDisplayMap)
                    XCTAssertEqual(text.desiredHeight, unwrappedHeight, trace)
                }
                XCTAssertTrue(session.writes.isEmpty)
            }
        }
        try prefixes([], depth: 2, check: check)
        try check([0, 1, 0]) // width restore after a client repaint
        try check([2, 1, 2]) // reenable after a client repaint must not retain stale fragments

        // Retained primary history is part of the same document as the alternate grid.
        func checkHistory(_ events: [Int]) throws {
            defaults.set(true, forKey: "MalayalamVisualWrap")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 8)
            XCTAssertEqual(session.screen.width(), 40)
            XCTAssertEqual(session.screen.height(), 6)
            let sample = String(repeating: "കേ", count: 39)
            feed(String(repeating: sample + "\r\n", count: 14), to: session)
            feed("\u{1b}[?1049h\u{1b}[2J\u{1b}[H" + sample + "\r\nASCII\u{1b}[6;1H", to: session)
            _ = text.refresh()
            let retained = session.screen.numberOfScrollbackLines()
            XCTAssertEqual(retained, 8, "fourteen unwrapped source rows must fill the eight-row history limit")
            let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
            let clip = view.scrollview.contentView
            var narrow = false
            var gappedStyle = false
            var editedASCII = false
            var fontSize = 20
            var inspect = false
            var inspectedRow = Int(retained) - 1
            var inspectedColumn = 0
            for event in [-1] + events {
                let beforeOverflow = session.screen.totalScrollbackOverflow()
                let previousMap = text.drawingHelper.malayalamDisplayMap
                switch event {
                case 0:
                    narrow.toggle()
                    view.setFrameSize(NSSize(width: narrow ? 360 : 640, height: view.frame.height))
                case 1:
                    gappedStyle.toggle()
                    // Interior NUL cells, changed source boundaries and synthesized style must all miss stale geometry.
                    let row = gappedStyle ? "\u{1b}[1;3H\u{1b}[1;3m" + String(repeating: "കേ", count: 37) :
                        "\u{1b}[1;1H\u{1b}[0m" + sample
                    feed("\u{1b}[1;1H\u{1b}[2K" + row + "\u{1b}[0m\u{1b}[6;1H", to: session)
                case 2:
                    feed("\u{1b}[?1049l", to: session)
                    _ = text.refresh()
                    // The primary screen now has its own map; its few rows sit inside the primary wrap window.
                    XCTAssertEqual(try XCTUnwrap(text.drawingHelper.malayalamDisplayMap).leadingRows, 0)
                    feed("\u{1b}[?1049h\u{1b}[2J\u{1b}[H" + sample + "\r\nASCII\u{1b}[6;1H", to: session)
                    gappedStyle = false
                    editedASCII = false
                    inspect = false
                    scroller.userScroll = false
                case 3:
                    // Inspect a surviving history cell while one older wrapped source row is evicted.
                    let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
                    let fragment = try XCTUnwrap(map.fragments(forSourceRow: Int(retained) - 1).last)
                    inspectedRow = fragment.sourceRow
                    inspectedColumn = fragment.firstColumn
                    inspect = true
                    scroller.userScroll = true
                    clip.scroll(to: NSPoint(x: 0, y: CGFloat(fragment.displayRow) * text.lineHeight))
                    view.scrollview.reflectScrolledClipView(clip)
                    feed("\u{1b}[?1049l\u{1b}[6;1H\r\n\u{1b}[?47h", to: session)
                case 4:
                    fontSize = fontSize == 20 ? 22 : 20
                    var profile = try XCTUnwrap(session.profile)
                    profile[KEY_NORMAL_FONT] = "Monaco \(fontSize)"
                    profile[KEY_NON_ASCII_FONT] = "NotoSansMalayalam-Regular \(fontSize)"
                    text.setFontTable(FontTable.fontTable(forProfile: profile), horizontalSpacing: 1, verticalSpacing: 1)
                default: break
                }
                let overflow = session.screen.totalScrollbackOverflow() - beforeOverflow
                if event == 3 {
                    XCTAssertEqual(overflow, 1, "one primary source row must actually be evicted: \(events)")
                    inspectedRow -= Int(overflow)
                    // API sync leaves overflow pending; the following normal refresh sees it again.
                    session.sync()
                    let syncedMap = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
                    let syncedAnchor = try XCTUnwrap(syncedMap.fragment(forColumn: inspectedColumn, sourceRow: inspectedRow))
                    XCTAssertEqual(clip.bounds.minY, CGFloat(syncedAnchor.displayRow) * text.lineHeight)
                }
                let rowsBefore = (0..<session.screen.numberOfLines()).map {
                    session.screen.screenCharArray(forLine: $0).stringValue
                }
                let cursorBefore = (session.screen.cursorX(), session.screen.cursorY())
                _ = text.refresh()
                let helper = try XCTUnwrap(text.drawingHelper)
                let map = try XCTUnwrap(helper.malayalamDisplayMap, "history must not disable mapping: \(events)")
                if [0, 1, 4].contains(event) {
                    XCTAssertFalse(map === previousMap, "viewport, content/style/boundaries or fonts must invalidate geometry")
                }
                let rowBuilds = helper.malayalamRowLayoutBuildCount
                _ = text.refresh()
                XCTAssertTrue(text.drawingHelper.malayalamDisplayMap === map,
                              "unchanged source and viewport reuse mapped geometry: \(events)")
                XCTAssertEqual(helper.malayalamRowLayoutBuildCount, rowBuilds,
                               "unchanged refresh must not shape replacement source rows: \(events)")
                let history = Int(session.screen.numberOfScrollbackLines())
                XCTAssertEqual(history, Int(retained))
                XCTAssertEqual(session.screen.width(), 40, "view reflow must not change the client grid")
                XCTAssertEqual(session.screen.height(), 6)
                XCTAssertEqual(map.sourceRowCount, rowsBefore.count)
                XCTAssertGreaterThan(map.fragments(forSourceRow: 0).count, 1, "Malayalam history wraps naturally")
                XCTAssertGreaterThan(map.fragments(forSourceRow: history).count, 1, "alternate grid also wraps")
                XCTAssertEqual((0..<session.screen.numberOfLines()).map {
                    session.screen.screenCharArray(forLine: $0).stringValue
                }, rowsBefore, "mapping must preserve all source history and active rows")
                XCTAssertEqual(session.screen.cursorX(), cursorBefore.0)
                XCTAssertEqual(session.screen.cursorY(), cursorBefore.1)
                let cursor = helper.cursorFrameForSolidRectangle
                let cursorRow = history + Int(cursorBefore.1) - 1
                XCTAssertEqual(cursor.minY, CGFloat(map.firstDisplayRow(forSourceRow: cursorRow)) * text.lineHeight)
                if inspect {
                    let anchor = try XCTUnwrap(map.fragment(forColumn: inspectedColumn, sourceRow: inspectedRow))
                    XCTAssertEqual(clip.bounds.minY, CGFloat(anchor.displayRow) * text.lineHeight,
                                   "history eviction and resize preserve the same surviving source cell exactly once")
                } else {
                    let viewport = text.textDrawingHelperVisibleRectExcludingTopMargin()
                    XCTAssertGreaterThanOrEqual(cursor.minY, viewport.minY)
                    XCTAssertLessThanOrEqual(cursor.maxY, viewport.maxY)
                }
                let historyLayout = try XCTUnwrap(helper.malayalamLayout(atLine: 0))
                let recovered = map.fragments(forSourceRow: 0).map {
                    historyLayout.attributedString.attributedSubstring(from: $0.sourceRange).string
                }.joined()
                XCTAssertEqual(recovered, historyLayout.attributedString.string)
                var duplicateBoundaryChecked = false
                for fragment in map.fragments(forSourceRow: history) {
                    let piece = try XCTUnwrap(fragment.layout)
                    for edge in piece.nativeEdges {
                        guard let hit = piece.hitTest(nativeX: edge.x), !hit.logicalColumns.isEmpty else { continue }
                        duplicateBoundaryChecked = duplicateBoundaryChecked || hit.logicalColumns.count > 1
                        let column = fragment.firstColumn + (try XCTUnwrap(hit.logicalColumns.last)).intValue
                        let savedCursor = helper.cursorCoord
                        helper.cursorCoord = VT100GridCoordMake(Int32(column), 0)
                        let actual = helper.malayalamColumnFor(x: CGFloat(iTermPreferences.sideMargins()) + fragment.originX + edge.x,
                                                              displayRow: Int32(fragment.displayRow))
                        XCTAssertEqual(actual?.intValue, column, "duplicate hit boundaries preserve the active grid cursor with history")
                        helper.cursorCoord = savedCursor
                    }
                }
                XCTAssertTrue(duplicateBoundaryChecked, "blank continuation cells must exercise cursor-hit affinity")
                let image = try XCTUnwrap(text.renderLines(toImage: NSRange(location: 0, length: history + 1)))
                XCTAssertEqual(image.size.height, CGFloat(map.firstDisplayRow(forSourceRow: history + 1)) * text.lineHeight)
                text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                    VT100GridAbsCoordRangeMake(0, session.screen.totalScrollbackOverflow(), 39,
                                              session.screen.totalScrollbackOverflow()), 0, 0), mode: .kiTermSelectionModeCharacter)
                XCTAssertEqual(text.selectedText, sample, "copy retains source text without visual newlines")
                text.selection.clear()
                session.redrawRects.removeAll()
                editedASCII.toggle()
                feed("\u{1b}[2;1H" + (editedASCII ? "EDIT!" : "ASCII") + "\u{1b}[6;1H", to: session)
                _ = text.refresh()
                XCTAssertTrue(text.drawingHelper.malayalamDisplayMap === map, "ASCII repaint does not rebuild Malayalam geometry")
                XCTAssertFalse(session.redrawRects.isEmpty, "same-map ASCII edits still reach the real redraw delegate")
                XCTAssertTrue(session.writes.isEmpty)
            }
        }
        try prefixes([], depth: 2, eventCount: 5, check: checkHistory)
        try checkHistory([3, 0, 1])
        try checkHistory([0, 3, 0])
        try checkHistory([1, 2, 1])
        try checkHistory([4, 0, 4])
        try checkHistory([3, 4, 4])

        // A correct native caret rectangle must also remain inside the rendered viewport after CUP.
        let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
        scroller.userScroll = false
        defaults.set(true, forKey: "MalayalamVisualWrap")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        view.setFrameSize(NSSize(width: 130, height: view.frame.height))
        feed("\u{1b}[?1049h\u{1b}[2J\u{1b}[H" + String(repeating: "കേ", count: 39) + "\r\nASCII\r\n", to: session)
        _ = text.refresh()
        feed("\u{1b}[1;1H", to: session)
        _ = text.refresh()
        let viewport = text.textDrawingHelperVisibleRectExcludingTopMargin()
        let caret = text.drawingHelper.cursorFrameForSolidRectangle
        XCTAssertGreaterThanOrEqual(caret.minY, viewport.minY)
        XCTAssertLessThanOrEqual(caret.maxY, viewport.maxY)
        XCTAssertEqual(text.virtualOffset + CGFloat(iTermPreferences.topBottomMargins()), viewport.minY)

        // Deliberate inspection follows the same source cell through reflow and an addressed repaint.
        scroller.userScroll = true
        let before = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
        let inspected = try XCTUnwrap(before.fragments(forSourceRow: 0).dropFirst(2).first)
        let clip = view.scrollview.contentView
        clip.scroll(to: NSPoint(x: 0, y: CGFloat(inspected.displayRow) * text.lineHeight))
        view.scrollview.reflectScrolledClipView(clip)
        let anchorColumn = inspected.firstColumn
        let fullImage = try XCTUnwrap(text.renderLines(toImage: NSRange(location: 0, length: 2)))
        var batchedImage: NSImage?
        var completed = 0
        let token = text.renderLinesToImage(inBatches: NSRange(location: 0, length: 2), batchSize: 1,
            progress: { done, _ in completed = Int(done) }, completion: { batchedImage = $0 })
        XCTAssertNotNil(token, "synchronous mapped capture still returns the existing cancellation token")
        XCTAssertEqual(completed, 2)
        XCTAssertEqual(try XCTUnwrap(batchedImage).size, fullImage.size)
        XCTAssertEqual(batchedImage?.tiffRepresentation, fullImage.tiffRepresentation)
        let attachment = XCTAttachment(image: fullImage)
        attachment.name = "alternate-wrap-130"
        attachment.lifetime = .keepAlways
        add(attachment)
        for width in [180, 130] {
            view.setFrameSize(NSSize(width: CGFloat(width), height: view.frame.height))
            feed("\u{1b}[2;1HASCII\u{1b}[K\u{1b}[1;1H", to: session)
            _ = text.refresh()
            let after = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            let projected = try XCTUnwrap(after.fragment(forColumn: anchorColumn, sourceRow: 0))
            // Display rows belong to clip coordinates; documentVisibleRect subtracts the wrapper margin.
            XCTAssertEqual(clip.bounds.minY, CGFloat(projected.displayRow) * text.lineHeight)
            let rendered = text.textDrawingHelperVisibleRectExcludingTopMargin()
            XCTAssertEqual(rendered.minY, CGFloat(projected.displayRow) * text.lineHeight)
            XCTAssertEqual(text.virtualOffset + CGFloat(iTermPreferences.topBottomMargins()), rendered.minY)
            // A repaint without another resize must not recapture a margin-biased source cell.
            feed("\u{1b}[2;1HASCII\u{1b}[K\u{1b}[1;1H", to: session)
            _ = text.refresh()
            XCTAssertEqual(clip.bounds.minY, CGFloat(projected.displayRow) * text.lineHeight)
            XCTAssertEqual(text.textDrawingHelperVisibleRectExcludingTopMargin().minY, rendered.minY)
            XCTAssertTrue(scroller.userScroll, "addressed output must not cancel deliberate inspection")
            XCTAssertEqual(try XCTUnwrap(session.screen.screenCharArray(forLine: 0)).stringValue, first)
        }
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testClaudePaintedRowsCanReplayAsOneProseParagraph() throws {
        defer {
            let drained = expectation(description: "paragraph replay callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
        }
        let (session, _, text, _) = try fixture(initialText: "")
        session.setSize(VT100GridSizeMake(110, 6))
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.mutateColorMap { colors in
                colors.setColor(.white, forKey: Int32(kColorMapForeground))
                colors.setColor(.black, forKey: Int32(kColorMapBackground))
                colors.minimumContrast = 0
            }
        })
        session.sync()
        let phrase = "കേരനിരകളാടും ഹരിത"
        let painted = phrase.replacingOccurrences(of: " ", with: "\u{1b}[1C")
        // Client-style positioned output: nine phrases, then seven, both HARD-ended.
        feed("\u{1b}[?1049h\u{1b}[H⏺\u{1b}[1C\u{1b}[4mകേരളപ്പിറവി\u{1b}[0m" +
             "\u{1b}[3;3H" + Array(repeating: painted, count: 9).joined(separator: "\u{1b}[1C") +
             "\u{1b}[4;3H" + Array(repeating: painted, count: 7).joined(separator: "\u{1b}[1C") +
             "\u{1b}[5;3HWRAP-END", to: session)
        let first = session.screen.numberOfScrollbackLines()
        let stored = (0..<5).map { session.screen.screenCharArray(forLine: first + Int32($0)) }
        let sourceBytes = stored.map { Data(bytes: $0.line, count: 110 * MemoryLayout<screen_char_t>.stride) }
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let helper = try XCTUnwrap(text.drawingHelper)
        let rows = stored.enumerated().map { index, source in
            iTermMalayalamProseSourceRow(row: Int(first) + index,
                layout: helper.malayalamLayout(atLine: first + Int32(index)), eol: source.eol, rawText: source.stringValue)
        }
        XCTAssertTrue(rows.allSatisfy { $0.eol == Int32(EOL_HARD) })
        XCTAssertEqual(rows[2].usedColumns, 109)
        XCTAssertEqual(rows[3].usedColumns, 85)
        let width = CGFloat(110) * helper.cellSize.width
        let disabled = iTermMalayalamProseFlow.groups(rows, columns: 110, width: width)
        XCTAssertEqual(disabled.count, 5, "ordinary terminal policy never guesses across HARD rows")
        let groups = iTermMalayalamProseFlow.groups(rows, columns: 110, width: width, clientProse: true)
        XCTAssertEqual(groups.map { $0.rows.count }, [1, 1, 2, 1], "heading, blank line and following hard block stay separate")
        let paragraph = try XCTUnwrap(groups[2].paragraph)
        // The source deliberately contains one sixteen-phrase body paragraph.
        XCTAssertEqual(paragraph.layout.attributedString.string, Array(repeating: phrase, count: 16).joined(separator: " "))
        XCTAssertGreaterThan(paragraph.indentWidth, 0)
        let firstBodyEnd = paragraph.layout.cellUTF16Boundaries[109].intValue
        let secondBodyStart = paragraph.layout.cellUTF16Boundaries[112].intValue
        XCTAssertTrue(paragraph.map.fragments.contains {
            $0.sourceRange.location < firstBodyEnd && NSMaxRange($0.sourceRange) > secondBodyStart
        }, "one visual line must contain visible text from both sides of the old client-painted seam")
        for (offset, count) in [(0, 109), (1, 85)] {
            let sourceRow = Int(first) + 2 + offset
            for column in 0..<count {
                let cell = iTermMalayalamProseCell(row: sourceRow, column: column)
                let point = try XCTUnwrap(paragraph.projection(cell))
                XCTAssertEqual(point.caret.logicalColumn + point.fragment.firstColumn, offset * 110 + column)
                if point.caret.kind == .nativeEdge, let edge = point.caret.nativeEdge {
                    let hits = paragraph.hit(x: paragraph.indentWidth + point.fragment.originX + edge.x,
                                             displayRow: point.fragment.displayRow)
                    XCTAssertTrue(hits.contains(cell), "native caret/hit keeps its source row and column")
                }
            }
            XCTAssertFalse(paragraph.selectionRects(iTermMalayalamProseSpan(sourceRow: sourceRow,
                columns: NSRange(location: 2, length: count - 2)), lineHeight: text.lineHeight).isEmpty)
        }
        let shifted = rows.map { iTermMalayalamProseSourceRow(row: $0.row + 5, layout: $0.layout, eol: $0.eol, rawText: $0.rawText) }
        let moved = try XCTUnwrap(iTermMalayalamProseFlow.groups(shifted, columns: 110, width: width,
            clientProse: true, previousParagraphs: [paragraph])[2].paragraph)
        XCTAssertTrue(moved.layout === paragraph.layout)
        XCTAssertTrue(moved.map === paragraph.map, "reuse immutable geometry, not old source coordinates")
        XCTAssertEqual(moved.rows.map(\.row), paragraph.rows.map { $0.row + 5 })
        let movedPoint = try XCTUnwrap(moved.projection(iTermMalayalamProseCell(row: Int(first) + 8, column: 2)))
        let movedEdge = try XCTUnwrap(movedPoint.caret.nativeEdge)
        XCTAssertTrue(moved.hit(x: moved.indentWidth + movedPoint.fragment.originX + movedEdge.x,
            displayRow: movedPoint.fragment.displayRow).contains(iTermMalayalamProseCell(row: Int(first) + 8, column: 2)))
        // Every short pair changes source ownership, policy inputs, or immutable presentation.
        let traces = [[]] + (0..<6).map { [$0] } + (0..<6).flatMap { a in (0..<6).map { [a, $0] } }
        for events in traces {
            var layouts = Dictionary(uniqueKeysWithValues: rows.enumerated().compactMap { index, row in
                row.layout.map { (NSNumber(value: index), $0) }
            })
            var eols = rows.map { NSNumber(value: $0.eol) }
            var texts = rows.map(\.rawText)
            var currentWidth = width
            func makeMap(previous: iTermMalayalamDisplayMap?) throws -> iTermMalayalamDisplayMap {
                try XCTUnwrap(iTermMalayalamDisplayMap(rows: layouts, rowCount: texts.count, columns: 110,
                    width: currentWidth, sourceEols: eols, sourceTexts: texts, previousMap: previous))
            }
            var prior = try makeMap(previous: nil)
            for event in events {
                switch event {
                case 0:
                    layouts = Dictionary(uniqueKeysWithValues: layouts.map { (NSNumber(value: $0.key.intValue + 1), $0.value) })
                    eols.insert(NSNumber(value: EOL_HARD), at: 0)
                    texts.insert("", at: 0)
                    layouts[0] = layouts[3] // A shared source layout may own multiple row IDs.
                case 1:
                    eols = eols.map { NSNumber(value: $0.int32Value == Int32(EOL_HARD) ? EOL_SOFT : EOL_HARD) }
                case 2, 3:
                    let key = try XCTUnwrap(layouts.keys.sorted { $0.intValue < $1.intValue }.first {
                        layouts[$0]?.attributedString.string.contains("കേര") == true
                    })
                    let old = try XCTUnwrap(layouts[key])
                    let value = old.attributedString.mutableCopy() as! NSMutableAttributedString
                    if event == 2 {
                        value.addAttribute(.foregroundColor, value: NSColor.green,
                                           range: NSRange(location: 0, length: value.length))
                    } else {
                        value.mutableString.replaceOccurrences(of: "ക", with: "മ", options: [], range: NSRange(location: 0, length: value.length))
                    }
                    layouts[key] = try XCTUnwrap(iTermMalayalamRowLayout(attributedString: value,
                        cellUTF16Boundaries: old.cellUTF16Boundaries))
                case 4: currentWidth *= 0.8
                case 5:
                    layouts.removeValue(forKey: 1)
                    texts[1] = "```"
                default: break
                }
                let warm = try makeMap(previous: prior)
                let cold = try makeMap(previous: nil)
                XCTAssertEqual(warm.displayRowCount, cold.displayRowCount, "\(events)")
                XCTAssertEqual(warm.fragments.map(\.sourceRow), cold.fragments.map(\.sourceRow))
                XCTAssertEqual(warm.fragments.map(\.sourceRange), cold.fragments.map(\.sourceRange))
                for (key, facts) in warm.proseFacts {
                    XCTAssertTrue(layouts.values.contains { $0 === facts.layout }, "snapshot retains only current source layouts")
                    if let saved = prior.proseFacts[key] { XCTAssertTrue(facts === saved, "same immutable layout reuses facts") }
                    let uncached = iTermMalayalamProseSourceRow(row: 0, layout: facts.layout, eol: Int32(EOL_HARD))
                    XCTAssertEqual(facts.indent, uncached.indent)
                    XCTAssertEqual(facts.usedColumns, uncached.usedColumns)
                    XCTAssertEqual(facts.firstWordCellWidth, uncached.firstWordCellWidth)
                    XCTAssertEqual(facts.isPlainProse, uncached.isPlainProse)
                    XCTAssertEqual(facts.background, uncached.background)
                }
                let wrapOnly = try XCTUnwrap(iTermMalayalamDisplayMap(rows: layouts, rowCount: texts.count,
                    columns: 110, width: currentWidth, previousMap: warm))
                XCTAssertTrue(wrapOnly.proseFacts.isEmpty, "wrap-only policy never derives prose facts")
                prior = warm
            }
        }
        let size = NSSize(width: width, height: CGFloat(paragraph.map.displayRowCount) * text.lineHeight)
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.black.setFill()
            rect.fill()
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            for piece in paragraph.map.fragments {
                guard let line = piece.layout?.line else { continue }
                context.saveGState()
                context.setShouldAntialias(false)
                context.translateBy(x: paragraph.indentWidth + piece.originX,
                    y: CGFloat(piece.displayRow) * text.lineHeight + helper.baselineOffset + text.lineHeight)
                context.scaleBy(x: 1, y: -1)
                context.textMatrix = .identity
                context.textPosition = .zero
                CTLineDraw(line, context)
                context.restoreGState()
            }
            return true
        }
        let preview = XCTAttachment(image: image)
        preview.name = "Claude-prose-paragraph-replay-only"
        preview.lifetime = .keepAlways
        add(preview)
        for (index, original) in sourceBytes.enumerated() {
            let source = session.screen.screenCharArray(forLine: first + Int32(index))
            XCTAssertEqual(Data(bytes: source.line, count: 110 * MemoryLayout<screen_char_t>.stride), original)
            XCTAssertEqual(source.eol, Int32(EOL_HARD))
        }
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testQuotedMalayalamRowsJoinOnlyConservativeContinuations() throws {
        try withVisualWrap(paragraphFlow: true) {
            let (session, _, text, _) = try fixture(initialText: "")
            defer { settleRefreshCallbacks() }
            session.setSize(VT100GridSizeMake(83, 6))
            let defaults = iTermUserDefaults.userDefaults()
            let phrase = "കേരനിരകളാടും ഹരിത"
            let body = Array(repeating: phrase, count: 6).joined(separator: " ")
            let firstLiteral = "  ▎ 🔊 " + body
            let secondLiteral = "  ▎ " + phrase
            var firstRow: Int32 = 0
            @MainActor func paint(_ second: String, fenced: Bool = false, quotedFence: Bool = false,
                                  leadingIcon: Bool = true) {
                for row in 1...4 { feed("\u{1b}[\(row);1H\u{1b}[2K", to: session) }
                firstRow = fenced || quotedFence ? 1 : 0
                let fence = quotedFence ? "  ▎ ```" : "```"
                if fenced || quotedFence { feed("\u{1b}[1;1H" + fence, to: session) }
                let quotedFirst = "  \u{1b}[2m▎\u{1b}[0m \u{1b}[3m" +
                    (leadingIcon ? "🔊 " : "") + body + "\u{1b}[0m"
                let quotedSecond = second.hasPrefix("  ▎ ") ?
                    "  \u{1b}[2m▎\u{1b}[0m \u{1b}[3m" + String(second.dropFirst(4)) : second
                feed("\u{1b}[\(firstRow + 1);1H" + quotedFirst +
                     "\u{1b}[\(firstRow + 2);1H" + quotedSecond + "\u{1b}[0m", to: session)
                if fenced || quotedFence { feed("\u{1b}[4;1H" + fence, to: session) }
            }
            @MainActor func paragraph() throws -> iTermMalayalamProseParagraph? {
                _ = text.refresh()
                let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
                return map.fragments(forSourceRow: Int(firstRow)).first?.paragraph
            }
            feed("\u{1b}[?1049h", to: session)
            // Structural boundaries must not become quoted prose just because the row is nearly full.
            for second in ["", "  ▎ 🔊 " + phrase, "  ▎ # " + phrase, "  ▎ - " + phrase,
                           "  ▎ ```", "  ▏ " + phrase, "  " + phrase] {
                paint(second)
                XCTAssertNil(try paragraph(), "separate boundary: \(second)")
            }
            paint(secondLiteral, leadingIcon: false)
            XCTAssertNil(try paragraph(), "ordinary quotes keep a fitting first word on its own HARD row")
            let ordinary = try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: 0))
            XCTAssertEqual(iTermMalayalamProseSourceRow(row: 0, layout: ordinary,
                eol: Int32(EOL_HARD)).usedColumns, 75, "eight free cells fit separator plus seven-cell word")
            paint("  ▎ ടോക്കൺ")
            XCTAssertNotNil(try paragraph(), "the readaloud marker declares its continuation even at exact fit")
            let exactFit = try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: 1))
            XCTAssertEqual(iTermMalayalamProseSourceRow(row: 1, layout: exactFit,
                eol: Int32(EOL_HARD)).firstWordCellWidth, 4)
            XCTAssertEqual(83 - 78, 1 + 4, "actual-wire boundary: five free cells equal separator plus next word")
            paint(secondLiteral, fenced: true)
            XCTAssertNil(try paragraph(), "an unquoted code fence still protects quoted-looking contents")
            paint("  ▎ " + body, quotedFence: true)
            XCTAssertNil(try paragraph(), "a quoted code fence protects both near-full quoted body rows")
            paint(secondLiteral)
            let helper = try XCTUnwrap(text.drawingHelper)
            let firstLayout = try XCTUnwrap(helper.malayalamLayout(atLine: 0))
            let secondLayout = try XCTUnwrap(helper.malayalamLayout(atLine: 1))
            let firstFacts = iTermMalayalamProseSourceRow(row: 0, layout: firstLayout, eol: Int32(EOL_HARD))
            XCTAssertEqual(firstFacts.usedColumns, 78, "the marked row leaves five source columns")
            XCTAssertLessThan(83 - firstFacts.usedColumns, 1 + 7, "the next Malayalam word cannot fit")
            XCTAssertEqual(session.screen.screenCharArray(forLine: 0).stringValue, firstLiteral)
            XCTAssertEqual(session.screen.screenCharArray(forLine: 1).stringValue, secondLiteral)
            let sources = (0...1).map { session.screen.screenCharArray(forLine: Int32($0)) }
            let sourceBytes = sources.map { Data(bytes: $0.line, count: 83 * MemoryLayout<screen_char_t>.stride) }
            let cursor = (session.screen.cursorX(), session.screen.cursorY())
            let joined = try XCTUnwrap(try paragraph(), "same quoted HARD rows need one conservative paragraph")
            XCTAssertEqual(joined.rows.map(\.row), [0, 1])
            XCTAssertEqual(joined.layout.attributedString.string,
                           "▎ 🔊 " + Array(repeating: phrase, count: 7).joined(separator: " "))
            XCTAssertEqual(joined.layout.attributedString.string.filter { $0 == "▎" }.count, 1)
            XCTAssertEqual(joined.layout.attributedString.string.filter { $0 == "🔊" }.count, 1)
            XCTAssertEqual(joined.layout.cellUTF16Boundaries.count, 167, "collapsed quote cells retain source addresses")
            for row in 0...1 {
                for column in 0...83 {
                    let cell = iTermMalayalamProseCell(row: row, column: column)
                    let projected = try XCTUnwrap(joined.projection(cell))
                    XCTAssertEqual(projected.fragment.firstColumn + projected.caret.logicalColumn, row * 83 + column)
                }
            }
            // Exact source copying keeps the original second quote and HARD newline, not semantic display text.
            let secondColumns = secondLayout.cellUTF16Boundaries.count - 1
            let secondEnd = iTermMalayalamProseSourceRow(row: 1, layout: secondLayout,
                                                       eol: Int32(EOL_HARD)).usedColumns
            XCTAssertLessThan(secondEnd, secondColumns)
            text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                VT100GridAbsCoordRangeMake(0, 0, Int32(secondEnd), 1), 0, 0), mode: .kiTermSelectionModeCharacter)
            XCTAssertEqual(text.selectedText, firstLiteral + "\n" + secondLiteral)
            text.selection.clear()
            // All ordered pairs of policy and fresh-speaker changes must invalidate stale grouping.
            for first in 0..<2 {
                for second in 0..<2 {
                    var enabled = true
                    var freshSpeaker = false
                    defaults.set(true, forKey: "MalayalamParagraphFlow")
                    iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                    paint(secondLiteral)
                    XCTAssertNotNil(try paragraph())
                    for event in [first, second] {
                        if event == 0 { enabled.toggle() } else { freshSpeaker.toggle() }
                        defaults.set(enabled, forKey: "MalayalamParagraphFlow")
                        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                        paint(freshSpeaker ? "  ▎ 🔊 " + phrase : secondLiteral)
                        let current = try paragraph()
                        XCTAssertEqual(current != nil, enabled && !freshSpeaker, "events \(first),\(second)")
                    }
                }
            }
            defaults.set(true, forKey: "MalayalamParagraphFlow")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            paint(secondLiteral)
            XCTAssertNotNil(try paragraph())
            for row in 0...1 {
                let source = session.screen.screenCharArray(forLine: Int32(row))
                XCTAssertEqual(Data(bytes: source.line, count: 83 * MemoryLayout<screen_char_t>.stride), sourceBytes[row])
                XCTAssertEqual(source.eol, Int32(EOL_HARD))
            }
            XCTAssertEqual(session.screen.cursorX(), cursor.0)
            XCTAssertEqual(session.screen.cursorY(), cursor.1)
            XCTAssertEqual(session.screen.width(), 83)
            XCTAssertEqual(session.screen.height(), 6)
            XCTAssertTrue(session.writes.isEmpty)
        }
    }

    func testSyntheticParagraphsUseSourceCellWordWrapEvidence() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["MalayalamVisualWrap", "MalayalamParagraphFlow"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            let drained = expectation(description: "synthetic corpus callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
        }
        keys.forEach { defaults.set(true, forKey: $0) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, _, text, _) = try fixture(initialText: "")
        session.setSize(VT100GridSizeMake(212, 16))
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.mutateColorMap { colors in
                colors.setColor(.white, forKey: Int32(kColorMapForeground))
                colors.setColor(.black, forKey: Int32(kColorMapBackground))
                colors.minimumContrast = 0
            }
        })
        session.sync()
        // Synthetic syllable specimens retain cell packing, gaps, styles and conjunct boundaries.
        let captured: [(row: Int, text: String, counts: [Int], bold: NSRange)] = [
            (0, "\u{0}\u{0}നികൃക്ഷക്മാക:\u{0}രകമക്കൃ\u{0}ക്ഷമാ\u{0}കൃക്ഷകക്ഷ.\u{0}മക്മാ\u{0}മകോക്ഷക്നികൃ\u{0}മക്മാനിക്കോക്\u{0}മക്ഷക്കൈക്ഷ\u{0}കൃകോകൈ\u{0}മക്കൃക്ഷക്\u{0}കകൃനക്കേക്നി\u{0}കകൈനരനിക്.\u{0}കക്ക്കൃ\u{0}\"നക്നിമകോകും\u{0}മാക്ഷകോക്കേര\"\u{0}നക്ഷമാനി\u{0}കമകേ\u{0}\"മകും\u{0}കമാ\u{0}കൃകോകൈ\u{0}മാകകൃനക്കേമാ\u{0}കൃകോ\u{0}കേരനിക്\"\u{0}കക്ഷകൃകോകൈക്ഷനി\u{0}നക്ഷ\u{0}നിക്ഷകൈകേ\u{0}നിമക്കൈക്\u{0}നിര\u{0}കൈകേക്നിക്കോ.\u{0}മനക്കോ\u{0}നരനികൃക്കൈക്ഷക്\u{0}ക\u{0}കേമാനി\u{0}നകൈകേ",
             [1, 1, 2, 2, 2, 1, 2, 2, 1, 1, 1, 1, 1, 1, 2, 2, 1, 2, 1, 2, 1, 2, 2, 1, 1, 2, 1, 1, 1, 1, 2, 2, 1, 1, 2, 2, 1, 2, 2, 2, 1, 1, 2, 2, 2, 2, 2, 2, 1, 1, 2, 1, 2, 2, 2, 1, 1, 2, 2, 2, 1, 1, 2, 2, 2, 1, 2, 1, 1, 2, 1, 2, 2, 2, 2, 1, 1, 2, 1, 1, 2, 2, 1, 1, 1, 2, 2, 2, 1, 1, 1, 2, 2, 1, 2, 3, 1, 2, 2, 1, 2, 2, 2, 1, 1, 1, 1, 2, 1, 2, 2, 1, 1, 1, 2, 1, 1, 1, 3, 1, 1, 2, 1, 2, 2, 2, 1, 2, 1, 2, 1, 2, 2, 2, 1, 2, 2, 1, 2, 1, 2, 2, 1, 1, 1, 2, 1, 2, 2, 2, 2, 1, 2, 1, 1, 2, 1, 1, 2, 2, 1, 2, 2, 1, 2, 1, 2, 2, 2, 1, 2, 1, 1, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 1, 2, 1, 1, 1, 2, 2, 2, 1, 1, 2, 2], NSRange(location: 2, length: 8)),
            (1, "\u{0}\u{0}നരക്ക്ഷമാ,\u{0}നകൈക്\u{0}നക്ഷ\u{0}നമാ\u{0}കൃകോ,\u{0}മനിക്\u{0}മനരക\u{0}നരക്ഷക്കൃകോകൈ\u{0}മാനിമന\u{0}കമനിരക\u{0}നരക്ഷകോക്കേ\u{0}നക്കോ\u{0}കേക്ഷക്ഷകൈകേക്.",
             [1, 1, 1, 1, 2, 2, 1, 2, 1, 1, 1, 2, 2, 1, 1, 2, 1, 1, 1, 2, 1, 2, 2, 1, 1, 1, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 2, 1, 2, 2, 2, 2, 1, 2, 2, 1, 1, 1, 1, 1, 2, 1, 1, 1, 1, 1, 2, 1, 2, 2, 2, 1, 1, 2, 2, 1, 2, 2, 1, 2, 1, 2, 2, 2, 1], NSRange(location: 0, length: 0)),
            (2, "\u{0}\u{0}നര\u{0}മക്കും\u{0}കൃകോകൈകേക്ക്\u{0}കോക്ഷര\u{0}മനകൈക്ഷക്\u{0}കകൈകേക്.\u{0}നക്കേ\u{0}നിര\u{0}മക്മാനിക്ഷക്\u{0}amplesa\u{0}മക്,\u{0}amples\u{0}കക്ഷ.\u{0}ക്ക്കൃക്ഷക്\u{0}കകൃക്കൈകമാക്,\u{0}മക്\u{0}കകും\u{0}രകക്കും\u{0}കമകേര\u{0}കൃക്ഷക്ഷനക്ഷ.\u{0}amplesa\u{0}കൃകോ\u{0}നക്ഷകും\u{0}കൈകക്ഷ\u{0}കോകൈ\u{0}മാനിക്കോകൈകും\u{0}നിക്കോക്കേമാകും\u{0}കോകൈക്മാന\u{0}കകൈകേര\u{0}മക്ഷകേക്,\u{0}കോക്ഷര\u{0}മനക്ഷകും\u{0}രകോമക്മാ.\u{0}നക്കേമ\u{0}രക്കൈകേ\u{0}നിമകോകൈകമ\u{0}രക്കൈന",
             [1, 1, 1, 1, 1, 1, 2, 3, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 1, 1, 1, 1, 1, 2, 2, 1, 2, 1, 1, 2, 2, 2, 1, 1, 1, 2, 2, 1, 2, 1, 1, 1, 2, 2, 2, 2, 1, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 1, 1, 1, 2, 2, 2, 2, 1, 2, 1, 1, 2, 2, 2, 1, 2, 2, 1, 1, 1, 2, 1, 1, 3, 1, 1, 1, 2, 3, 1, 1, 1, 2, 1, 1, 2, 2, 1, 2, 1, 1, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 1, 1, 2, 1, 3, 1, 2, 1, 2, 1, 1, 2, 2, 1, 2, 2, 2, 2, 2, 3, 1, 2, 2, 2, 2, 2, 2, 3, 1, 2, 2, 2, 2, 1, 1, 1, 2, 2, 1, 1, 1, 2, 1, 2, 2, 1, 1, 2, 2, 1, 1, 1, 1, 1, 2, 1, 3, 1, 1, 2, 1, 2, 2, 1, 1, 1, 2, 2, 1, 1, 1, 2, 2, 2, 1, 2, 1, 2, 2, 1, 1, 1, 1, 2, 2, 1], NSRange(location: 0, length: 0)),
            (3, "\u{0}\u{0}നകൃക\u{0}നരകകൃക്ഷ.\u{0}നകൃക്കൈന\u{0}കമക്ഷക്ഷന\u{0}കമക്മാക്കൃക്ഷക്\u{0}നകൃ\u{0}മനമാകകൃകോ\u{0}കമാ\u{0}രകോമക്മാക്കൃ\u{0}രക്ക്ഷകൃകോ\u{0}നക്ഷകൃക്\u{0}ക്ഷക്കൃകോ.\u{0}രനികൃ\u{0}രകേ\u{0}ക്കൃകോകൈന\u{0}നിക്ഷകൈക്ക്.\u{0}\"മനമാകമക്ഷ,\u{0}നക്ക്കൈ\u{0}മാക്കൃ\"\u{0}കക്നികൃക്കൈന\u{0}കമക്ക്\u{0}മാനിക്ഷകൈ\u{0}മാക്ക്കോര\u{0}മാക്ഷകോ\u{0}നമാക്കൃന\u{0}കക്നി\u{0}കോക്കേക്ഷക്\u{0}ര\u{0}മനക്കോകൈകേക്കും.\u{0}രകേക്ക്\u{0}കോകും\u{0}രനി\u{0}കോകൈകേ\u{0}നകൃകോമ\u{0}രകക്കോകൈ",
             [1, 1, 1, 2, 1, 1, 1, 1, 1, 2, 2, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 2, 1, 2, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 1, 2, 1, 1, 2, 1, 1, 1, 2, 1, 2, 2, 1, 1, 2, 1, 1, 2, 1, 2, 2, 2, 2, 1, 1, 2, 2, 1, 2, 2, 1, 1, 2, 1, 2, 2, 1, 2, 1, 2, 2, 2, 1, 1, 1, 2, 2, 1, 1, 2, 1, 2, 2, 2, 2, 1, 1, 2, 2, 1, 2, 2, 2, 1, 1, 1, 1, 1, 2, 1, 1, 2, 1, 1, 1, 1, 2, 2, 2, 1, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 1, 1, 1, 1, 2, 2, 1, 2, 2, 2, 1, 2, 1, 2, 2, 2, 2, 1, 1, 2, 2, 1, 2, 1, 1, 2, 2, 2, 1, 1, 1, 2, 2, 1, 2, 2, 2, 2, 1, 2, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 3, 1, 1, 1, 2, 2, 2, 1, 2, 3, 1, 1, 2, 1, 2, 2, 2, 1, 1, 2, 2, 1, 1, 1, 1, 2, 2, 2], NSRange(location: 0, length: 0)),
            (4, "\u{0}\u{0}നിക്കോമക്മാനിക്കോ.\u{0}മനികൃക്ക്\u{0}മാകമനരകേമ\u{0}രകകൈനമാനി\u{0}ക്ഷക്മാനിക്ഷമകേക്നിക്കോക്കേകും,\u{0}ക്കൈനരനിക്ഷ\u{0}കമാ\u{0}ക്കോമനരകകൃന\u{0}കമക്ക്\u{0}കൈക്മാകകും.",
             [1, 1, 2, 2, 2, 1, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 1, 2, 1, 1, 1, 1, 2, 1, 1, 1, 1, 2, 1, 2, 2, 1, 2, 1, 2, 2, 2, 2, 1, 1, 2, 2, 2, 2, 2, 2, 2, 3, 1, 1, 2, 2, 1, 1, 2, 2, 1, 1, 1, 2, 1, 2, 2, 1, 1, 1, 1, 2, 1, 1, 1, 1, 2, 2, 1, 2, 2, 2, 1, 3, 1], NSRange(location: 0, length: 0)),
            (5, "\u{0}\u{0}mpl\u{0}നമാനികൃക്ഷ\u{0}മക്ഷ\u{0}കൈക്ഷനികൃ\u{0}കൈകമക്കൃക്\u{0}കേര\u{0}കൃകോക്കേക്നി,\u{0}കൈക്ക്\u{0}കൃനരക്ഷനിര:",
             [1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 1, 1, 1, 2, 1, 1, 2, 2, 1, 2, 2, 1, 2, 1, 1, 2, 2, 2, 1, 2, 1, 1, 2, 2, 2, 2, 2, 2, 1, 1, 2, 2, 2, 1, 2, 1, 1, 2, 1, 2, 1, 1], NSRange(location: 0, length: 0)),
            (6, "\u{0}\u{0}1. \"നക്ഷക്ക്\" am \"ക്ക്മാക്ഷക്\"",
             [1, 1, 1, 1, 1, 1, 1, 2, 1, 2, 2, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 1, 2, 1], NSRange(location: 2, length: 22)),
            (7, "\u{0}\u{0}-\u{0}കമനക്ഷമ:\u{0}sa\u{0}കൃകമകേ\u{0}കകൃകോ\u{0}കേമാനിക്\u{0}മക്ഷനിക്\u{0}ക്ഷമാന\u{0}കോക്കേ.\u{0}കൃനകൈകേ\u{0}നരകോക്ഷ\u{0}കകൃകോരക്മാക്കൃക,\u{0}മാകക്കോരക്ക്\u{0}\u{0}കമകേ\u{0}കമനക്ഷമനിക്ഷ\u{0}കേമാകമന\u{0}(മനിക്ഷ\u{0}കേരകമക്ക്\u{0}മക്ക്,\u{0}കേരനികൃകോ\u{0}കേമനിര\u{0}മക്ക്\u{0}കൃകോ)\u{0}മാനിരക\u{0}ക്മാകമകും\u{0}കക്ഷക്കും\u{0}നരനികൃക്കും.",
             [1, 1, 1, 1, 1, 1, 1, 2, 1, 1, 1, 1, 1, 1, 1, 2, 1, 1, 2, 1, 1, 2, 2, 1, 2, 2, 2, 2, 1, 1, 2, 1, 2, 2, 1, 2, 1, 2, 1, 1, 2, 2, 2, 1, 1, 2, 1, 2, 2, 1, 1, 1, 2, 2, 1, 1, 1, 2, 2, 1, 2, 2, 2, 2, 1, 1, 1, 2, 1, 2, 2, 1, 2, 2, 1, 1, 1, 1, 2, 1, 1, 1, 1, 2, 1, 1, 2, 2, 1, 1, 2, 2, 1, 1, 1, 1, 1, 1, 2, 2, 1, 1, 2, 1, 1, 1, 2, 2, 1, 1, 2, 2, 1, 1, 2, 1, 2, 2, 2, 1, 2, 1, 2, 1, 1, 1, 2, 2, 1, 2, 2, 1, 1, 2, 2, 1, 1, 1, 2, 2, 1, 1, 3, 1, 1, 2, 1, 2, 3, 1, 1, 1, 2, 2, 2, 3, 1], NSRange(location: 4, length: 7)),
            (8, "\u{0}\u{0}-\u{0}കമക്ഷകും നകൈക്ഷനകും:\u{0}sam\u{0}നകൈകേമാ\u{0}രകകും,\u{0}കക്കോ\u{0}കേക്നികൃകോക്ഷ\u{0}കകൃ\u{0}രകമാക്ഷ.\u{0}നമാക്ഷനക്കേക്\u{0}ക്ഷകൈനമാ\u{0}മക്ഷ\u{0}മക്കൃ\u{0}കൈനമാകക്ഷരകേക്നിര,\u{0}sa\u{0}ക്ക്\u{0}കമനി\u{0}കക്ക്മാനികൃക്ഷ\u{0}മാനരകമ\u{0}മാനി.\u{0}രകേമനകൃ:\u{0}നമാകമകോ,\u{0}മന,\u{0}മനമാകകൃ,\u{0}\u{0}മാനിക്കോ,\u{0}രനിമ\u{0}കൈകമാ,\u{0}\"മകേക്ഷമ\u{0}കൈക്ഷക്\"\u{0}മക്ഷനിക്\u{0}കൈക\u{0}നരക്കൈക്മാക്ഷ\u{0}കൈകമാനര.",
             [1, 1, 1, 1, 1, 1, 2, 1, 3, 1, 1, 2, 2, 1, 1, 3, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 3, 1, 1, 1, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 1, 1, 1, 2, 2, 1, 1, 1, 1, 2, 2, 1, 1, 2, 2, 2, 1, 2, 1, 2, 1, 2, 1, 1, 2, 1, 1, 1, 2, 2, 1, 2, 1, 2, 1, 2, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 2, 2, 1, 1, 1, 2, 1, 1, 2, 2, 2, 2, 2, 2, 1, 1, 2, 1, 1, 1, 1, 1, 2, 2, 1, 1, 1, 2, 1, 1, 2, 1, 1, 1, 2, 1, 1, 2, 1, 1, 1, 1, 1, 1, 1, 1, 2, 1, 2, 1, 1, 1, 2, 2, 2, 2, 1, 1, 1, 2, 1, 1, 2, 1, 2, 1, 1, 1, 1, 2, 2, 1, 1, 1, 2, 2, 1, 2, 1, 1, 1, 2, 1, 2, 2, 1, 2, 1, 1, 1, 1, 2, 2, 2, 2, 2, 1, 1, 2, 1, 2, 1, 1, 1], NSRange(location: 4, length: 13)),
            (9, "\u{0}\u{0}-\u{0}ക്ക്കേക്ഷക് രക്ഷനി കമകേമാക്കൃക്ഷ:\u{0}നകൃക്കൈന\u{0}കക്കോക്ഷമ\u{0}രകോക്ഷമാനിക്കോര,\u{0}നിരകക്കേ\u{0}\u{0}plesamples\u{0}mples\u{0}നിക്ക്\u{0}കേകും:\u{0}ക്ഷകേ,\u{0}ക്ഷക്ഷ,\u{0}ക്ഷരക്മാ,\u{0}കക്ഷക്ഷമ.\u{0}കമാനിക്ക്\u{0}കേക്നിക്ഷക്കേമാക്ഷ\u{0}ക്കേക്നിമകോ\u{0}ക്മാനികൃകകൈകേ\u{0}നിമകോരക്കും,\u{0}\"കൈക്മാക\"\u{0}ക്ഷമാനര\u{0}കൈകേമാനി\u{0}നക്കേക്ക്കൃകും\u{0}കേക്നിമകോക്ഷ.",
             [1, 1, 1, 1, 2, 2, 2, 2, 1, 2, 1, 1, 2, 1, 2, 1, 1, 1, 2, 2, 2, 2, 2, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 2, 2, 1, 2, 2, 2, 2, 1, 1, 1, 2, 1, 1, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 2, 3, 1, 1, 2, 1, 2, 1, 1, 2, 1, 2, 1, 1, 1, 2, 1, 1, 2, 2, 1, 1, 1, 2, 1, 2, 1, 1, 1, 1, 1, 2, 2, 2, 2, 1, 2, 2, 2, 2, 1, 2, 2, 2, 2, 1, 1, 2, 2, 2, 2, 1, 2, 1, 2, 2, 2, 2, 1, 2, 2, 1, 2, 1, 2, 1, 2, 3, 1, 1, 1, 2, 2, 2, 1, 1, 1, 2, 1, 2, 1, 1, 1, 2, 2, 2, 2, 1, 1, 2, 2, 2, 2, 2, 3, 1, 2, 2, 2, 1, 2, 2, 1, 1], NSRange(location: 4, length: 21))
        ]
        var expected: [[String]] = []
        var replay = "\u{1b}[?1049h\u{1b}[0m\u{1b}[2J"
        for (row, fixture) in captured.enumerated() {
            let scalars = Array(fixture.text.unicodeScalars)
            var offset = 0
            var cells: [String] = []
            for (column, count) in fixture.counts.enumerated() {
                let cell = String(String.UnicodeScalarView(scalars[offset..<(offset + count)]))
                offset += count
                cells.append(cell)
                if cell == "\u{0}" { continue }
                replay += "\u{1b}[\(row + 1);\(column + 1)H\u{1b}[\(NSLocationInRange(column, fixture.bold) ? 1 : 0)m" + cell
            }
            XCTAssertEqual(offset, scalars.count)
            expected.append(cells)
        }
        // Visible CUP-indented fences must protect otherwise joinable prose rows.
        replay += "\u{1b}[0m\u{1b}[11;3H```\u{1b}[12;3H" + captured[2].text.dropFirst(2).replacingOccurrences(of: "\u{0}", with: "\u{1b}[1C") +
                  "\u{1b}[13;3H" + captured[3].text.dropFirst(2).replacingOccurrences(of: "\u{0}", with: "\u{1b}[1C") + "\u{1b}[14;3H```\u{1b}[16;3H"
        feed(replay, to: session)
        _ = text.refresh()
        let first = session.screen.numberOfScrollbackLines()
        let helper = try XCTUnwrap(text.drawingHelper)
        let map = try XCTUnwrap(helper.malayalamDisplayMap)
        var sourceBytes: [Data] = []
        for (index, fixture) in captured.enumerated() {
            let source = session.screen.screenCharArray(forLine: first + Int32(index))
            XCTAssertEqual(source.stringValueIncludingEmbeddedNulls, fixture.text, "specimen row \(fixture.row)")
            XCTAssertEqual(source.eol, Int32(EOL_HARD))
            sourceBytes.append(Data(bytes: source.line, count: 212 * MemoryLayout<screen_char_t>.stride))
            for column in 0..<212 {
                let cell = source.line.advanced(by: column)
                if column < expected[index].count {
                    XCTAssertEqual(ScreenCharToStr(cell), expected[index][column], "row \(fixture.row), cell \(column)")
                } else { XCTAssertEqual(cell.pointee.code, 0) }
                XCTAssertEqual(cell.pointee.bold, NSLocationInRange(column, fixture.bold) ? 1 : 0)
                XCTAssertEqual(cell.pointee.backgroundColorMode, UInt32(ColorModeAlternate.rawValue))
                XCTAssertEqual(cell.pointee.backgroundColor, 0)
            }
        }
        // Independent source-cell packing evidence, including two gaps larger than the old threshold.
        for (a, b, used, word) in [(0, 1, 205, 7), (2, 3, 211, 3), (3, 4, 204, 10)] {
            let layout = try XCTUnwrap(helper.malayalamLayout(atLine: first + Int32(a)))
            let row = iTermMalayalamProseSourceRow(row: a, layout: layout, eol: Int32(EOL_HARD))
            XCTAssertEqual(row.usedColumns, used)
            XCTAssertEqual(expected[b].dropFirst(2).prefix { $0 != "\u{0}" }.count, word)
            XCTAssertLessThan(212 - used, 1 + word)
        }
        for indexes in [[0, 1], [2, 3, 4]] {
            let paragraph = try XCTUnwrap(map.fragments(forSourceRow: Int(first) + indexes[0]).first?.paragraph)
            XCTAssertEqual(paragraph.rows.map(\.row), indexes.map { Int(first) + $0 })
            let semantic = indexes.map { captured[$0].text.dropFirst(2).replacingOccurrences(of: "\u{0}", with: " ") }.joined(separator: " ")
            XCTAssertEqual(paragraph.layout.attributedString.string, semantic)
        }
        let latin = try XCTUnwrap(helper.malayalamLayout(atLine: first + 5))
        XCTAssertTrue(iTermMalayalamProseSourceRow(row: 5, layout: latin, eol: Int32(EOL_HARD)).isPlainProse)
        for index in [5, 6, 7, 8, 9, 11, 12] {
            XCTAssertNil(map.fragments(forSourceRow: Int(first) + index).first?.paragraph,
                         "short hard blocks, headings, distinct list items and fenced code stay separate")
        }
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        _ = try renderedBitmap(text, row: first + 3, name: "synthetic-cross-row-paragraph")
        for (index, bytes) in sourceBytes.enumerated() {
            let source = session.screen.screenCharArray(forLine: first + Int32(index))
            XCTAssertEqual(Data(bytes: source.line, count: 212 * MemoryLayout<screen_char_t>.stride), bytes)
            XCTAssertEqual(source.eol, Int32(EOL_HARD))
        }
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertTrue(session.writes.isEmpty)

        @MainActor func reducedFixture() throws -> (FooterWriteCapturingSession, PTYTextView) {
            let (session, _, text, _) = try fixture(initialText: "")
            session.setSize(VT100GridSizeMake(110, 6))
            session.screen.performBlock(joinedThreads: { _, state, _ in
                state.mutateColorMap { colors in
                    colors.setColor(.white, forKey: Int32(kColorMapForeground))
                    colors.setColor(.black, forKey: Int32(kColorMapBackground))
                    colors.minimumContrast = 0
                }
            })
            session.sync()
            return (session, text)
        }
        let phrase = "കേരനിരകളാടും ഹരിത"
        let painted = phrase.replacingOccurrences(of: " ", with: "\u{1b}[1C")
        let nine = Array(repeating: painted, count: 9).joined(separator: "\u{1b}[1C")
        let (complexSession, complexText) = try reducedFixture()
        feed("\u{1b}[?1049h\u{1b}[1;3H" + nine + "\u{1b}[2;3H" + painted + " \u{0d4d}", to: complexSession)
        let complexRow = complexSession.screen.numberOfScrollbackLines() + 1
        let complexSource = complexSession.screen.screenCharArray(forLine: complexRow)
        XCTAssertEqual(ScreenCharToStr(complexSource.line.advanced(by: 13)), " \u{0d4d}")
        XCTAssertNotEqual(complexSource.line[13].complexChar, 0)
        let complexBytes = Data(bytes: complexSource.line, count: 110 * MemoryLayout<screen_char_t>.stride)
        for enabled in [true, false, true] {
            defaults.set(enabled, forKey: "MalayalamParagraphFlow")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            _ = complexText.refresh()
            let helper = try XCTUnwrap(complexText.drawingHelper)
            let layout = try XCTUnwrap(helper.malayalamLayout(atLine: complexRow))
            XCTAssertEqual(layout.cellUTF16Boundaries.count, 111, "aliases retain every source cell")
            XCTAssertEqual(iTermMalayalamProseSourceRow(row: Int(complexRow), layout: layout,
                eol: Int32(EOL_HARD)).usedColumns, 14, "SPACE plus a Malayalam mark is visible content, not padding")
            let paragraph = helper.malayalamDisplayMap?.fragments(forSourceRow: Int(complexRow)).first?.paragraph
            if enabled {
                let joined = try XCTUnwrap(paragraph)
                XCTAssertEqual(joined.layout.attributedString.string,
                    Array(repeating: phrase, count: 10).joined(separator: " ") + " \u{0d4d}")
            } else { XCTAssertNil(paragraph) }
            let current = complexSession.screen.screenCharArray(forLine: complexRow)
            XCTAssertEqual(Data(bytes: current.line, count: 110 * MemoryLayout<screen_char_t>.stride), complexBytes)
            XCTAssertEqual(current.eol, Int32(EOL_HARD))
        }
        feed("\u{1b}[2;1H\u{1b}[2K\u{1b}[2;3H \u{0d4d}" + painted, to: complexSession)
        _ = complexText.refresh()
        let leading = try XCTUnwrap(complexText.drawingHelper?.malayalamLayout(atLine: complexRow))
        XCTAssertEqual(iTermMalayalamProseSourceRow(row: Int(complexRow), layout: leading,
            eol: Int32(EOL_HARD)).indent, 2, "a space-based complex cell is not another indentation cell")
        XCTAssertTrue(complexSession.writes.isEmpty)

        let (fenceSession, fenceText) = try reducedFixture()
        feed("\u{1b}[?1049h\u{1b}[1;3H````\u{1b}[3;3H" + nine + "\u{1b}[4;3H" + painted, to: fenceSession)
        for close in ["```", "```` info", "````   "] {
            feed("\u{1b}[2;1H\u{1b}[2K\u{1b}[2;3H" + close, to: fenceSession)
            let row = fenceSession.screen.numberOfScrollbackLines() + 2
            let source = fenceSession.screen.screenCharArray(forLine: row)
            let bytes = Data(bytes: source.line, count: 110 * MemoryLayout<screen_char_t>.stride)
            _ = fenceText.refresh()
            let paragraph = fenceText.drawingHelper?.malayalamDisplayMap?.fragments(forSourceRow: Int(row)).first?.paragraph
            if close == "````   " { XCTAssertNotNil(paragraph, "a proper close lets subsequent prose flow") }
            else { XCTAssertNil(paragraph, "a shorter or info-suffixed run cannot close the longer fence") }
            let current = fenceSession.screen.screenCharArray(forLine: row)
            XCTAssertEqual(Data(bytes: current.line, count: 110 * MemoryLayout<screen_char_t>.stride), bytes)
            XCTAssertEqual(current.eol, Int32(EOL_HARD))
        }
        XCTAssertTrue(fenceSession.writes.isEmpty)
    }

    func testClaudeParagraphFlowKeepsTerminalCellsAcrossEvents() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["MalayalamVisualWrap", "MalayalamParagraphFlow"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            let drained = expectation(description: "paragraph view callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
        }
        defaults.set(true, forKey: keys[0])
        defaults.set(false, forKey: keys[1])
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, view, text, _) = try fixture(initialText: "")
        var profile = try XCTUnwrap(session.profile)
        profile[KEY_USE_SELECTED_TEXT_COLOR] = true
        profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = false
        session.profile = profile
        session.setPreferencesFromAddressBookEntry(profile)
        session.setSize(VT100GridSizeMake(110, 6))
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.mutateColorMap { colors in
                colors.setColor(.red, forKey: Int32(kColorMapForeground))
                colors.setColor(.blue, forKey: Int32(kColorMapSelection))
                colors.setColor(.white, forKey: Int32(kColorMapSelectedText))
                colors.setColor(.black, forKey: Int32(kColorMapBackground))
                colors.minimumContrast = 0
            }
        })
        session.sync()
        let phrase = "കേരനിരകളാടും ഹരിത".replacingOccurrences(of: " ", with: "\u{1b}[1C")
        let firstText = Array(repeating: phrase, count: 9).joined(separator: "\u{1b}[1C")
        let secondText = Array(repeating: phrase, count: 7).joined(separator: "\u{1b}[1C")
        feed("\u{1b}[?1049h\u{1b}[H⏺\u{1b}[1C\u{1b}[4mകേരളപ്പിറവി\u{1b}[0m" +
             "\u{1b}[3;3H" + firstText + "\u{1b}[4;3H" + secondText + "\u{1b}[5;3HWRAP-END", to: session)
        // Every short pair changes real mode, viewport, decoration or exact-cell inspection state.
        for first in 0..<5 {
            for second in 0..<5 {
                var enabled = false, narrow = false, underlined = false, inspected = false, selected = false
                for (step, event) in [first, second].enumerated() {
                    switch event {
                    case 0: enabled.toggle()
                    case 1: narrow.toggle()
                    case 2: underlined.toggle()
                    case 3: inspected.toggle()
                    default: selected.toggle()
                    }
                    defaults.set(enabled, forKey: keys[1])
                    iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                    view.setFrameSize(NSSize(width: narrow ? 640 : 1347, height: 180))
                    feed("\u{1b}[3;3H" + (underlined ? "\u{1b}[4m" : "\u{1b}[0m") + firstText +
                         "\u{1b}[0m\u{1b}[4;3H" + secondText + "\u{1b}[5;3H", to: session)
                    let row = session.screen.numberOfScrollbackLines() + 2
                    if inspected { text.selectMalayalamColumn(108, absoluteRow: Int64(row + 1) + Int64(session.screen.totalScrollbackOverflow())) }
                    else {
                        text.selection.clear()
                        if selected {
                            let absolute = Int64(row) + Int64(session.screen.totalScrollbackOverflow())
                            text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                                VT100GridAbsCoordRangeMake(2, absolute, 109, absolute), 0, 0), mode: .kiTermSelectionModeCharacter)
                        }
                    }
                    guard session.screen.width() == 110 && session.screen.height() == 6 else {
                        XCTFail("viewport-only fixture must retain its requested terminal grid")
                        return
                    }
                    let source = (0..<6).map { session.screen.screenCharArray(forLine: row - 2 + Int32($0)) }
                    let bytes = source.map { Data(bytes: $0.line, count: 110 * MemoryLayout<screen_char_t>.stride) }
                    let cursor = (session.screen.cursorX(), session.screen.cursorY())
                    _ = text.refresh()
                    let helper = try XCTUnwrap(text.drawingHelper)
                    let map = try XCTUnwrap(helper.malayalamDisplayMap)
                    XCTAssertEqual(map.paragraphFlowEnabled, enabled)
                    let pieces = map.fragments(forSourceRow: Int(row))
                    XCTAssertEqual(pieces.first?.paragraph != nil, enabled && !underlined,
                                   "default HARD rows and decorated blocks remain separate")
                    for sourceRow in [row, row + 1] {
                        for column in 0..<110 {
                            let piece = try XCTUnwrap(map.fragment(forColumn: column, sourceRow: Int(sourceRow)))
                            let local = try XCTUnwrap(piece.localColumn(column, sourceRow: Int(sourceRow))).intValue
                            let point = try XCTUnwrap(piece.layout?.projection(atColumn: local))
                            guard let edge = point.nativeEdge else { continue }
                            let x = try XCTUnwrap(helper.malayalamX(forColumn: Int32(column), line: sourceRow)).doubleValue
                            XCTAssertTrue(x.isFinite)
                            if point.kind == .nativeEdge {
                                XCTAssertTrue(piece.sourceCells(forLocalColumn: local).contains {
                                    $0.pointValue == NSPoint(x: CGFloat(column), y: CGFloat(sourceRow))
                                })
                            }
                            if inspected && sourceRow == row + 1 && column == 108 {
                                if piece.paragraph != nil {
                                    let hit = try XCTUnwrap(helper.malayalamCell(forX: CGFloat(x), displayRow: Int32(piece.displayRow)))
                                    XCTAssertEqual(hit.pointValue, NSPoint(x: 108, y: CGFloat(sourceRow)),
                                                   "collapsed padding keeps its exact inspected source-cell alias")
                                }
                                XCTAssertEqual((text.malayalamCellStripState()?["focus"] as? NSNumber)?.intValue, 108)
                            }
                            XCTAssertTrue(edge.x.isFinite)
                        }
                    }
                    if let paragraph = pieces.first?.paragraph {
                        XCTAssertTrue(pieces.contains { paragraph.spans(in: $0).count == 2 })
                        // Rendering from a viewport starting within the group must still include its owner.
                        let middle = pieces[pieces.count / 2]
                        view.scrollview.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(middle.displayRow) * text.lineHeight))
                        let image = try renderedBitmap(text, row: row + 1, includeSelection: true,
                            name: "paragraph-partial-\(first)-\(second)-\(step)")
                        XCTAssertGreaterThan(image.pixelsHigh, 0)
                        if selected && !inspected {
                            let unselected = try renderedBitmap(text, row: row + 1, includeSelection: false,
                                name: "paragraph-clean-\(first)-\(second)-\(step)")
                            XCTAssertNotEqual(image.tiffRepresentation, unselected.tiffRepresentation,
                                              "current selection paint must reach a fragment shared by both source rows")
                        }
                    }
                    for (index, original) in bytes.enumerated() {
                        let current = session.screen.screenCharArray(forLine: row - 2 + Int32(index))
                        XCTAssertEqual(Data(bytes: current.line, count: 110 * MemoryLayout<screen_char_t>.stride), original)
                        XCTAssertEqual(current.eol, source[index].eol)
                    }
                    XCTAssertEqual(session.screen.cursorX(), cursor.0)
                    XCTAssertEqual(session.screen.cursorY(), cursor.1)
                    XCTAssertTrue(session.writes.isEmpty)
                }
            }
        }
    }

    func testClearHistoryReusesMovedNaturalLayoutsAcrossShortSequences() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings = ["MalayalamVisualWrap": true, "MalayalamParagraphFlow": true,
                        "ExtendBackgroundColorIntoMargins": true]
        let saved = Dictionary(uniqueKeysWithValues: settings.keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            let drained = expectation(description: "history layout reuse callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
            for key in settings.keys {
                if let value = saved[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let templates = (0..<9).map { "  മലയാളം വരി" + String(format: "%02d", $0) }
        // All twenty-seven length-three traces over refresh, real clear/redraw and replacement.
        for trace in 0..<27 {
            let events = [trace / 9, (trace / 3) % 3, trace % 3]
            let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 12)
            session.setSize(VT100GridSizeMake(110, 6))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: view.compactFrame().height),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            windows.append(window)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            var history = (0..<12).map { templates[$0 % templates.count] }
            var grid = Array(templates.prefix(6))
            func frame() -> String {
                grid.enumerated().map { "\u{1b}[\($0.offset + 1);1H" + $0.element }.joined()
            }
            feed((0..<17).map { templates[$0 % templates.count] + "\r\n" }.joined() +
                 "\u{1b}[?1049h" + frame(), to: session)
            _ = text.refresh()
            let helper = try XCTUnwrap(text.drawingHelper)
            let cursorX = session.screen.cursorX(), cursorY = session.screen.cursorY()
            func checkSource() {
                XCTAssertEqual(session.screen.numberOfScrollbackLines(), 12, "trace \(events)")
                XCTAssertEqual(session.screen.width(), 110)
                XCTAssertEqual(session.screen.height(), 6)
                XCTAssertEqual(session.screen.cursorX(), cursorX)
                XCTAssertEqual(session.screen.cursorY(), cursorY)
                for (index, expected) in (history + grid).enumerated() {
                    let row = session.screen.screenCharArray(forLine: Int32(index))
                    XCTAssertEqual(row.stringValue, expected, "trace \(events), row \(index)")
                    XCTAssertEqual(row.eol, Int32(EOL_HARD))
                }
                XCTAssertTrue(session.writes.isEmpty)
            }
            checkSource()
            for event in events {
                let before = try XCTUnwrap(helper.malayalamDisplayMap)
                let builds = helper.malayalamRowLayoutBuildCount
                let overflow = session.screen.totalScrollbackOverflow()
                switch event {
                case 0: break
                case 1:
                    history = Array((history + grid).suffix(12))
                    feed("\u{1b}[2J" + frame(), to: session)
                default:
                    grid[0] = templates[8]
                    // Accept data only; save/restore cursor makes the source-coordinate oracle independent.
                    feed("\u{1b}7\u{1b}[1;1H\u{1b}[2K" + grid[0] + "\u{1b}8", to: session)
                }
                _ = text.refresh()
                checkSource()
                let after = try XCTUnwrap(helper.malayalamDisplayMap)
                if event == 1 {
                    XCTAssertEqual(session.screen.totalScrollbackOverflow() - overflow, 6)
                    for row in 0..<18 {
                        let oldRow = row < 12 ? row + 6 : row
                        let old = try XCTUnwrap(before.sourceLayout(forRow: oldRow))
                        let new = try XCTUnwrap(after.sourceLayout(forRow: row))
                        XCTAssertTrue(old.attributedString.isEqual(to: new.attributedString))
                        XCTAssertEqual(old.cellUTF16Boundaries, new.cellUTF16Boundaries)
                    }
                }
                if event != 2 {
                    XCTAssertEqual(helper.malayalamRowLayoutBuildCount, builds,
                                   "trace \(events): unchanged or moved identical attributed rows need no new shaping")
                } else {
                    XCTAssertLessThanOrEqual(helper.malayalamRowLayoutBuildCount - builds, 1,
                                             "only the replaced source row may need shaping")
                }
                let prepared = helper.malayalamRowLayoutPreparationCount
                let shaped = helper.malayalamRowLayoutBuildCount
                _ = text.refresh()
                XCTAssertEqual(helper.malayalamRowLayoutPreparationCount, prepared)
                XCTAssertEqual(helper.malayalamRowLayoutBuildCount, shaped)
                checkSource()
            }
        }
    }

    func testResponsiveBoxTableKeepsNaturalCellsAndSharedColumns() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings = ["MalayalamVisualWrap": true, "MalayalamParagraphFlow": true, "CopySelection": false]
        let saved = Dictionary(uniqueKeysWithValues: settings.keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            let drained = expectation(description: "responsive table callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
            for key in settings.keys {
                if let value = saved[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let rows = [
            "  ├────────────────────────────────────────────────┼────────────────────┤",
            "  │ Outcome                                        │ Chance             │",
            "  ├────────────────────────────────────────────────┼────────────────────┤",
            "  │ Garden (തോട്ടത്തിൽ നിറയെ പൂക്കൾ, എല്ലാം bright green).    │ 25–35%             │",
            "  ├────────────────────────────────────────────────┼────────────────────┤",
            "  │ Lake map (കുളത്തിലെ ചെറുമീനുകൾ, കരയിൽ നിറമുള്ള മരങ്ങളും പൂക്കളും) │ 15–25%             │",
            "  ├────────────────────────────────────────────────┼────────────────────┤",
        ]
        let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 100)
        session.setSize(VT100GridSizeMake(110, 8))
        feed(rows.joined(separator: "\r\n") + String(repeating: "\r\n", count: 8) + "\u{1b}[?1049h", to: session)
        let height = view.compactFrame().height
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: height),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = view
        let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
        scroller.userScroll = true
        view.scrollview.contentView.scroll(to: .zero)
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let originalHistory = session.screen.numberOfScrollbackLines()
        XCTAssertGreaterThanOrEqual(originalHistory, Int32(rows.count))
        // Bounded pairs of narrow/wide presentation resize, unchanged redraw and real clear.
        for first in 0..<3 {
            for second in 0..<3 {
                for event in [first, second] {
                    if event == 0 {
                        view.setFrameSize(NSSize(width: view.frame.width < 700 ? 1100 : 430, height: height))
                    } else if event == 2 {
                        feed("\u{1b}[2J", to: session) // Empty alternate grid, retained table stays immutable.
                    }
                    _ = text.refresh()
                    let helper = try XCTUnwrap(text.drawingHelper)
                    let map = try XCTUnwrap(helper.malayalamDisplayMap)
                    let cell = helper.cellSize.width
                    let margin = CGFloat(iTermPreferences.sideMargins())
                    let budget = view.scrollview.documentVisibleRect.width - 2 * margin - 2
                    func x(_ column: Int32, _ row: Int32) -> CGFloat {
                        text.point(for: VT100GridCoordMake(column, row)).x
                    }
                    let anchors = [x(2, 0), x(51, 0), x(72, 0)]
                    XCTAssertEqual(anchors[0], margin + 2 * cell, accuracy: 0.01)
                    XCTAssertEqual(anchors[2] + cell, margin + budget - 2 * cell, accuracy: 0.01,
                                   "table fills the available width with a two-cell right gutter")
                    XCTAssertLessThanOrEqual(anchors[2] - anchors[1], 12 * cell, "short values stay compact")
                    for row in rows.indices {
                        for (index, column) in [2, 51, 72].enumerated() {
                            XCTAssertEqual(x(Int32(column), Int32(row)), anchors[index], accuracy: 0.01,
                                           "headers, horizontal borders and natural cells share anchors")
                        }
                        XCTAssertEqual(session.screen.screenCharArray(forLine: Int32(row)).stringValue, rows[row])
                        XCTAssertEqual(session.screen.screenCharArray(forLine: Int32(row)).eol, Int32(EOL_HARD))
                    }
                    if view.frame.width < 700 {
                        XCTAssertGreaterThan(map.fragments(forSourceRow: 5).count, 1, "Long catalogue text wraps inside its cell")
                    }
                    else {
                        let source = try XCTUnwrap(map.sourceLayout(forRow: 3))
                        let start = source.cellUTF16Boundaries[4].intValue
                        let end = source.cellUTF16Boundaries[47].intValue
                        let content = source.attributedString.attributedSubstring(from: NSRange(location: start, length: end - start))
                        let native = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(content), nil, nil, nil)
                        XCTAssertEqual(x(47, 3) - x(4, 3), native, accuracy: 0.01,
                                       "Malayalam cell content keeps its native advance, not a squeezed or spaced fit")
                    }
                    // Existing public geometry APIs must round-trip real indent, border, padding and ASCII cells.
                    let source = try XCTUnwrap(map.sourceLayout(forRow: 3))
                    for column: Int32 in [0, 1, 2, 3, 4, 51, 52, 53] {
                        let piece = try XCTUnwrap(map.fragment(forColumn: Int(column), sourceRow: 3))
                        let hit = try XCTUnwrap(helper.malayalamCell(forX: x(column, 3), displayRow: Int32(piece.displayRow)))
                        XCTAssertEqual(hit.pointValue, NSPoint(x: CGFloat(column), y: 3))
                        var partial: ObjCBool = false
                        let rectangles = try XCTUnwrap(helper.malayalamSelectionRects(NSRange(location: Int(column), length: 1),
                            layout: source, line: 3, partial: &partial))
                        XCTAssertFalse(rectangles.isEmpty, "real source whitespace still owns selection geometry")
                        for value in rectangles {
                            XCTAssertGreaterThanOrEqual(value.rectValue.minX, margin)
                            XCTAssertLessThanOrEqual(value.rectValue.maxX, column < 51 ? anchors[1] : anchors[2] + cell,
                                                     "selection stays inside its cell, not across the neighbor")
                        }
                    }
                    let overflow = session.screen.totalScrollbackOverflow()
                    text.selection.clear()
                    text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                        VT100GridAbsCoordRangeMake(0, overflow + 3, 73, overflow + 3), 0, 0),
                        mode: .kiTermSelectionModeCharacter)
                    XCTAssertEqual(text.selectedText, rows[3], "copy never adds presentation wraps")
                    text.selection.clear()
                    XCTAssertEqual(session.screen.cursorX(), cursor.0)
                    XCTAssertEqual(session.screen.cursorY(), cursor.1)
                    XCTAssertEqual(session.screen.width(), 110)
                    XCTAssertEqual(session.screen.height(), 8)
                    XCTAssertTrue(session.writes.isEmpty)
                }
            }
        }
        // Active-table style changes preserve geometry and painted source decorations.
        view.setFrameSize(NSSize(width: 1100, height: height))
        feed("\u{1b}[H" + rows.joined(separator: "\r\n"), to: session)
        _ = text.refresh()
        let active = session.screen.numberOfScrollbackLines()
        let body = active + 3, border = active + 2
        let styleCursor = (session.screen.cursorX(), session.screen.cursorY())
        feed("\u{1b}7\u{1b}[4;1H\u{1b}[4;38;2;0;255;0;58;2;0;255;0m  \u{1b}[0m\u{1b}8", to: session)
        _ = text.refresh()
        let prefix = try renderedBitmap(text, row: body, name: "responsive-table-underlined-source-indent")
        let prefixScale = CGFloat(prefix.pixelsWide) / prefix.size.width
        let prefixX = Int((CGFloat(iTermPreferences.sideMargins()) + 1.5 * text.drawingHelper.cellSize.width) * prefixScale)
        XCTAssertTrue((0..<prefix.pixelsHigh).contains { y in
            guard let color = prefix.colorAt(x: prefixX, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.greenComponent > 0.6 && color.redComponent < 0.4 && color.blueComponent < 0.4
        }, "underlined source indentation has visible ink, even though it is outside the first border")
        let beforeLetter = text.point(for: VT100GridCoordMake(4, body)).x
        feed("\u{1b}7\u{1b}[4;4H\u{1b}[4m \u{1b}[0m\u{1b}8", to: session)
        _ = text.refresh()
        XCTAssertEqual(text.point(for: VT100GridCoordMake(4, body)).x, beforeLetter, accuracy: 0.01,
                       "underlining an existing leading space must not add another inset")
        feed("\u{1b}7\u{1b}[4;53H\u{1b}[4m" + String(repeating: " ", count: 20) + "\u{1b}[0m\u{1b}8", to: session)
        _ = text.refresh()
        var currentMap = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
        let decoratedFragment = try XCTUnwrap(currentMap.fragment(forColumn: 53, sourceRow: Int(body)))
        let decorated = try XCTUnwrap(decoratedFragment.layout)
        let decoratedColumn = try XCTUnwrap(decoratedFragment.localColumn(53, sourceRow: Int(body))).intValue
        let decoratedOffset = decorated.cellUTF16Boundaries[decoratedColumn].intValue
        XCTAssertFalse(decorated.attributedString.string.isEmpty, "an underlined all-space cell must not vanish")
        XCTAssertTrue((decorated.attributedString.attribute(NSAttributedString.Key("iTermMalayalamUnderlineAttribute"),
            at: decoratedOffset, effectiveRange: nil) as? NSNumber)?.boolValue == true)
        feed("\u{1b}7\u{1b}[4;54H\u{1b}[0m\u{00a0}\u{1b}8", to: session)
        _ = text.refresh()
        currentMap = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
        let nonbreakingFragment = try XCTUnwrap(currentMap.fragment(forColumn: 53, sourceRow: Int(body)))
        let nonbreaking = try XCTUnwrap(nonbreakingFragment.layout)
        let nonbreakingColumn = try XCTUnwrap(nonbreakingFragment.localColumn(53, sourceRow: Int(body))).intValue
        let nonbreakingStart = nonbreaking.cellUTF16Boundaries[nonbreakingColumn].intValue
        let nonbreakingEnd = nonbreaking.cellUTF16Boundaries[nonbreakingColumn + 1].intValue
        XCTAssertEqual((nonbreaking.attributedString.string as NSString).substring(with:
            NSRange(location: nonbreakingStart, length: nonbreakingEnd - nonbreakingStart)), "\u{00a0}",
            "NBSP is content, not removable client fill")
        XCTAssertLessThanOrEqual(text.point(for: VT100GridCoordMake(72, body)).x -
            text.point(for: VT100GridCoordMake(51, body)).x, 12 * text.drawingHelper.cellSize.width,
            "a whitespace-only cell must not turn the compact value column into flexible prose")
        feed("\u{1b}7\u{1b}[4;4H\u{1b}[48;2;0;0;255m \u{1b}[0m\u{1b}8", to: session)
        _ = text.refresh()
        let background = try renderedBitmap(text, row: body, name: "responsive-table-padding-background-clip")
        XCTAssertEqual(background.size.height,
            CGFloat(try XCTUnwrap(text.drawingHelper.malayalamDisplayMap).fragments(forSourceRow: Int(body)).count) * text.lineHeight,
            accuracy: 0.01, "one source-row image includes all of its wrapped visual rows")
        let backgroundScale = CGFloat(background.pixelsWide) / background.size.width
        for (first, expectedBlue) in [(Int32(3), true), (Int32(52), false)] {
            let left = text.point(for: VT100GridCoordMake(first, body)).x
            let right = text.point(for: VT100GridCoordMake(first + 1, body)).x
            let pixel = try XCTUnwrap(background.colorAt(x: Int((left + right) / 2 * backgroundScale), y: 2)?.usingColorSpace(.sRGB))
            XCTAssertEqual(pixel.blueComponent > 0.6 && pixel.redComponent < 0.4, expectedBlue,
                           "the padding background paints its own band, not the neighboring cell")
        }
        feed("\u{1b}7\u{1b}[3;21H\u{1b}[1;38;2;255;0;0m─\u{1b}[0m\u{1b}8", to: session)
        _ = text.refresh()
        let image = try renderedBitmap(text, row: border, name: "responsive-table-interior-border-style")
        let scale = CGFloat(image.pixelsWide) / image.size.width
        func redPixels(between first: Int32, and end: Int32) -> Int {
            let left = text.point(for: VT100GridCoordMake(first, border)).x
            let right = text.point(for: VT100GridCoordMake(end, border)).x
            let x = Int((left + right) / 2 * scale)
            guard x >= 0 && x < image.pixelsWide else { return 0 }
            return (0..<image.pixelsHigh).filter { y in
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return color.redComponent > 0.6 && color.greenComponent < 0.4 && color.blueComponent < 0.4
            }.count
        }
        XCTAssertGreaterThan(redPixels(between: 20, and: 21), 0, "the interior dash keeps its own red foreground")
        XCTAssertEqual(redPixels(between: 18, and: 19), 0, "joint or neighboring dash color must not leak")
        XCTAssertEqual(session.screen.screenCharArray(forLine: border).stringValue, rows[2])
        let expectedBody = rows[3].replacingOccurrences(of: " 25–35%             ",
            with: " \u{00a0}" + String(repeating: " ", count: 18))
        XCTAssertEqual(session.screen.screenCharArray(forLine: body).stringValue, expectedBody)
        XCTAssertEqual(session.screen.screenCharArray(forLine: body).eol, Int32(EOL_HARD))
        let absolute = session.screen.totalScrollbackOverflow() + Int64(body)
        text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
            VT100GridAbsCoordRangeMake(0, absolute, 73, absolute), 0, 0), mode: .kiTermSelectionModeCharacter)
        XCTAssertEqual(text.selectedText, expectedBody)
        text.selection.clear()
        XCTAssertEqual(session.screen.cursorX(), styleCursor.0)
        XCTAssertEqual(session.screen.cursorY(), styleCursor.1)
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testNativePasteAndEditingRoundTripThroughBashReadline() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ITERM2_MALAYALAM_PASTE_LIVE"] == "1",
                          "Explicit opt-in real PTY paste and shell line-editor roundtrip")
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ml-paste-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        let defaults = iTermUserDefaults.userDefaults()
        let settings: [String: Any] = ["RunJobsInServers": false, "QuickPasteBytesPerCall": 8192,
            "AlwaysWarnBeforePastingOverSize": -1, "StripZeroWidthFormatCharactersOnPaste": false,
            "SavePasteHistory": false]
        let saved = Dictionary(uniqueKeysWithValues: settings.keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            try? FileManager.default.removeItem(at: root)
            for key in settings.keys {
                if let value = saved[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 100)
        session.forwardWritesToPTY = true
        defer {
            session.shell.delegate = nil
            session.shell.stop()
            let drained = expectation(description: "Readline task callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
        }
        var profile = try XCTUnwrap(session.profile)
        profile[KEY_CHARACTER_ENCODING] = String.Encoding.utf8.rawValue
        profile[KEY_ALLOW_PASTE_BRACKETING] = true
        session.profile = profile
        session.setPreferencesFromAddressBookEntry(profile)
        session.setSize(VT100GridSizeMake(110, 10))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: view.compactFrame().height),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.makeFirstResponder(text))
        func transcript() -> String {
            (0..<session.screen.numberOfLines()).map {
                session.screen.screenCharArray(forLine: $0).stringValue
            }.joined(separator: "\n")
        }
        func currentLine() -> String {
            let row = session.screen.numberOfScrollbackLines() + session.screen.cursorY() - 1
            return session.screen.screenCharArray(forLine: row).stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var diagnostics = [String]()
        defer {
            let attachment = XCTAttachment(string: diagnostics.joined(separator: "\n"))
            attachment.name = "Readline-source-cursor-and-bracket-mode"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func observed(_ label: String, _ predicate: @escaping () -> Bool) -> Bool {
            let ready = expectation(for: NSPredicate { _, _ in predicate() }, evaluatedWith: nil)
            wait(for: [ready], timeout: 10)
            let matched = predicate()
            diagnostics.append("\(label): source=\(currentLine().debugDescription), " +
                "cursor=(\(session.screen.cursorX()),\(session.screen.cursorY())), " +
                "DEC2004=\(session.screen.terminalBracketedPasteMode), matched=\(matched)")
            if !matched { diagnostics.append(transcript()) }
            XCTAssertTrue(matched, label)
            return matched
        }
        let environment = ["HOME": root.path, "ZDOTDIR": root.path, "INPUTRC": "/dev/null", "HISTFILE": "/dev/null",
            "HISTSIZE": "0", "HISTFILESIZE": "0", "BASH_SILENCE_DEPRECATION_WARNING": "1",
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "TERM": "xterm-256color",
            "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8"]
        // Both editors accept data, never evaluate it as a command; od reports accepted bytes independently.
        let program = #"""
        for ((i=0;i<9;i++)); do
            IFS= read -e -r -p "$(printf 'READ%02d> ' "$i")" reply || exit
            hex=$(printf '%s' "$reply" | /usr/bin/od -An -v -tx1 | /usr/bin/tr -d ' \n')
            printf '\r\nMLHEX%02d:%s:DONE%02d\r\n' "$i" "$hex" "$i"
        done
        exec /bin/zsh -f -i -c "$1"
        """#
        let zleProgram = #"""
        bindkey -e
        reply=""
        vared -p "ZLE-BRACKET> " reply || exit
        hex=$(printf '%s' "$reply" | /usr/bin/od -An -v -tx1 | /usr/bin/tr -d ' \n')
        printf '\r\nZLEHEX:%s:ZLEDONE\r\n' "$hex"
        exec /bin/cat
        """#
        let launched = expectation(description: "private Bash Readline PTY launched")
        session.shell.launch(withPath: "/usr/bin/env", arguments: ["-i"] +
            environment.sorted(by: { $0.key < $1.key }).map { $0.key + "=" + $0.value } +
            ["/bin/bash", "--noprofile", "--norc", "-i", "-c", program, "ml-paste", zleProgram], environment: environment,
            customShell: nil, gridSize: VT100GridSizeMake(110, 10), viewSize: view.frame.size,
            maybeScaleFactor: 1, isUTF8: true) { launched.fulfill() }
        wait(for: [launched], timeout: 10)
        let prefix = "മലയാളം ന്\u{200D} "
        var caseIndex = 0
        func key(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: modifiers, timestamp: Double(caseIndex), windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code))
            text.keyDown(with: event)
        }
        for first in 0..<3 {
            for second in 0..<3 {
                let prompt = String(format: "READ%02d> ", caseIndex)
                guard observed("real Readline prompt \(caseIndex)", {
                    currentLine() == prompt.trimmingCharacters(in: .whitespaces)
                }) else { return }
                XCTAssertTrue(session.textViewCanWriteToTTY())
                XCTAssertEqual(session.screen.terminalEncoding, String.Encoding.utf8.rawValue)
                // The child owns DEC2004 mode. Do not synthesize a mode unsupported by its Readline.
                session.paste(prefix + "AB", flags: [])
                guard observed("paste echoed by child", { currentLine().hasSuffix("AB") }) else { return }
                let startX = session.screen.cursorX() - 2
                var suffix = Array("AB"), cursor = 2
                for action in [first, second] {
                    switch action {
                    case 0: cursor = max(0, cursor - 1); try key("\u{f702}", code: 123, modifiers: .function)
                    case 1: cursor = min(suffix.count, cursor + 1); try key("\u{f703}", code: 124, modifiers: .function)
                    default:
                        if cursor > 0 { suffix.remove(at: cursor - 1); cursor -= 1 }
                        try key("\u{7f}", code: 51)
                    }
                    guard observed("native edit echoed by child", {
                        currentLine().hasSuffix(String(suffix)) &&
                            session.screen.cursorX() == startX + Int32(cursor)
                    }) else { return }
                }
                try key("\r", code: 36)
                let expectedHex = (prefix + String(suffix)).utf8.map { String(format: "%02x", $0) }.joined()
                let result = String(format: "MLHEX%02d:", caseIndex) + expectedHex + String(format: ":DONE%02d", caseIndex)
                guard observed("accepted UTF8 bytes \(caseIndex)", { transcript().contains(result) }) else { return }
                XCTAssertEqual(session.screen.width(), 110)
                XCTAssertEqual(session.screen.height(), 10)
                caseIndex += 1
            }
        }
        // ZLE advertises real DEC2004 support; never force the terminal mode from the test.
        guard observed("ZLE prompt with bracketed paste enabled", {
            currentLine().hasSuffix("ZLE-BRACKET>") && session.screen.terminalBracketedPasteMode
        }) else { return }
        let bracketPayload = "ക്ഷ ന്\u{200D}👩‍💻🙂\tEND"
        session.paste(bracketPayload, flags: [])
        XCTAssertFalse(session.isPasting())
        guard observed("ZLE bracketed payload echo", { currentLine().hasSuffix("END") }) else { return }
        try key("\r", code: 36)
        let bracketHex = bracketPayload.utf8.map { String(format: "%02x", $0) }.joined()
        let bracketResult = "ZLEHEX:" + bracketHex + ":ZLEDONE"
        XCTAssertLessThan(bracketResult.count, Int(session.screen.width()))
        guard observed("ZLE accepted exact UTF8 including literal tab", {
            transcript().contains(bracketResult)
        }) else { return }
        guard observed("ZLE disabled bracketed paste after acceptance", {
            !session.screen.terminalBracketedPasteMode
        }) else { return }
    }

    func testNativePastePreservesMalayalamAcrossBracketModeChanges() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings: [String: Any] = ["QuickPasteBytesPerCall": 8192,
            "AlwaysWarnBeforePastingOverSize": -1, "StripZeroWidthFormatCharactersOnPaste": false,
            "SavePasteHistory": false]
        let saved = Dictionary(uniqueKeysWithValues: settings.keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            let drained = expectation(description: "native paste callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
            for key in settings.keys {
                if let value = saved[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, _, _, _) = try fixture(initialText: "ചരിത്രം\r\nCLI ക്ഷ മലയാളം")
        var profile = try XCTUnwrap(session.profile)
        profile[KEY_CHARACTER_ENCODING] = String.Encoding.utf8.rawValue
        profile[KEY_ALLOW_PASTE_BRACKETING] = true
        session.setPreferencesFromAddressBookEntry(profile)
        XCTAssertEqual(session.screen.terminalEncoding, String.Encoding.utf8.rawValue)
        XCTAssertTrue(session.screen.terminalAllowPasteBracketing)
        let payload = "CLI ക്ഷ മലയാളം ന്\u{200D} end"
        let width = session.screen.width()
        let height = session.screen.height()
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let rows = (0..<session.screen.numberOfLines()).map { row -> (Data, Int32) in
            let source = session.screen.screenCharArray(forLine: row)
            return (Data(bytes: source.line, count: Int(width) * MemoryLayout<screen_char_t>.stride), source.eol)
        }
        // Covers each short mode transition, including repeated enable and repeated disable.
        for enabled in [false, false, true, true, false, true] {
            session.writes.removeAll()
            feed(enabled ? "\u{1b}[?2004h" : "\u{1b}[?2004l", to: session)
            XCTAssertEqual(session.screen.terminalBracketedPasteMode, enabled)
            XCTAssertTrue(session.writes.isEmpty, "changing paste mode must not send input")
            // Same post-clipboard entry used by normal Paste, with the real helper and zero flags.
            session.paste(payload, flags: [])
            let expected = enabled ? "\u{1b}[200~" + payload + "\u{1b}[201~" : payload
            XCTAssertEqual(session.writes.count, 1, "short paste must complete in one synchronous chunk")
            XCTAssertEqual(Data(session.writes.joined().utf8), Data(expected.utf8))
            XCTAssertFalse(session.isPasting())
            XCTAssertEqual(session.screen.cursorX(), cursor.0)
            XCTAssertEqual(session.screen.cursorY(), cursor.1)
            XCTAssertEqual(session.screen.width(), width)
            XCTAssertEqual(session.screen.height(), height)
            XCTAssertEqual(Int(session.screen.numberOfLines()), rows.count)
            for (row, original) in rows.enumerated() {
                let source = session.screen.screenCharArray(forLine: Int32(row))
                XCTAssertEqual(Data(bytes: source.line, count: Int(width) * MemoryLayout<screen_char_t>.stride), original.0)
                XCTAssertEqual(source.eol, original.1)
            }
        }
    }

    func testGridRowIdentityKeepsSemanticCellsAcrossShortEventSequences() throws {
        VT100LineInfoEnableGenerationTracking()
        enum Event: CaseIterable { case scroll, clean, redraw, copy, edit }
        for first in Event.allCases {
            for second in Event.allCases {
                for third in Event.allCases {
                    let trace = [first, second, third]
                    let source = try XCTUnwrap(VT100Grid(size: VT100GridSizeMake(5, 4), delegate: nil))
                    let destination = try XCTUnwrap(VT100Grid(size: VT100GridSizeMake(5, 4), delegate: nil))
                    let history = LineBuffer(blockSize: 1000)
                    var model = [[UInt16]]()
                    for row: Int32 in 0..<4 {
                        var cell = screen_char_t()
                        cell.code = UInt16(65 + row)
                        source.setCharsFrom(VT100GridCoordMake(0, row), to: VT100GridCoordMake(4, row),
                                            to: cell, externalAttributes: nil)
                        model.append(Array(repeating: cell.code, count: 5) + [UInt16(EOL_HARD)])
                    }
                    source.markAllCharsDirty(false, updateTimestamps: false)
                    source.isAllDirty = true
                    var semanticsByGeneration = [Int64: [UInt16]]()
                    var editCode: UInt16 = 88
                    func observe(_ grid: VT100Grid, stage: String) {
                        for row: Int32 in 0..<4 {
                            let cells = grid.screenChars(atLineNumber: row)!
                            // Read actual fields, not struct padding or a renderer-derived string.
                            let semantic = (0..<5).map { cells[$0].code } + [cells[5].code]
                            XCTAssertEqual(semantic, model[Int(row)], "\(trace), \(stage), row \(row): cells/EOL")
                            let generation = grid.generation(forLine: row)
                            if let previous = semanticsByGeneration[generation] {
                                XCTAssertEqual(semantic, previous,
                                    "\(trace), \(stage), row \(row): reused generation \(generation) changed semantic cells/EOL")
                            } else { semanticsByGeneration[generation] = semantic }
                        }
                    }
                    func frame(_ stage: String) {
                        observe(source, stage: stage + " source")
                        destination.copyDirty(from: source, didScroll: true)
                        observe(destination, stage: stage + " immutable copy")
                        for row: Int32 in 0..<4 {
                            XCTAssertEqual(destination.generation(forLine: row), source.generation(forLine: row))
                        }
                    }
                    frame("initial")
                    for event in trace {
                        switch event {
                        case .scroll:
                            _ = source.scrollWholeScreenUp(into: history, unlimitedScrollback: true)
                            model.removeFirst()
                            model.append(Array(repeating: UInt16(0), count: 5) + [UInt16(EOL_HARD)])
                        case .clean: source.markAllCharsDirty(false, updateTimestamps: false)
                        case .redraw: source.isAllDirty = true
                        case .copy: destination.copyDirty(from: source, didScroll: true)
                        case .edit:
                            var cell = screen_char_t()
                            cell.code = editCode
                            source.setCharsFrom(VT100GridCoordMake(2, 1), to: VT100GridCoordMake(2, 1),
                                                to: cell, externalAttributes: nil)
                            model[1][2] = editCode
                            editCode += 1
                        }
                        frame(String(describing: event))
                    }
                }
            }
        }
    }

    func testFindRevealsLaterVisualFragmentOfRetainedHardRow() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings = ["MalayalamVisualWrap": true, "MalayalamParagraphFlow": false, "CopySelection": false]
        let saved = Dictionary(uniqueKeysWithValues: settings.keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            let drained = expectation(description: "Find reveal callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
            for key in settings.keys {
                if let value = saved[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 12)
        session.setSize(VT100GridSizeMake(110, 6))
        let token = "FINDME"
        let sourceText = String(repeating: "മ", count: 90) + token
        feed(sourceText + "\u{1b}[6;1H" + String(repeating: "\r\n", count: 6) + "\u{1b}[?1049h", to: session)
        XCTAssertEqual(session.screen.numberOfScrollbackLines(), 6)
        let source = session.screen.screenCharArray(forLine: 0)
        XCTAssertEqual(source.eol, Int32(EOL_HARD))
        XCTAssertEqual(source.stringValue, sourceText)
        for (offset, scalar) in token.unicodeScalars.enumerated() {
            XCTAssertEqual(UInt32(source.line[90 + offset].code), scalar.value, "independent source-column oracle")
        }
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 180, height: view.compactFrame().height),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.makeFirstResponder(text))
        _ = text.refresh()
        let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
        scroller.userScroll = true
        view.scrollview.contentView.scroll(to: .zero)
        view.scrollview.reflectScrolledClipView(view.scrollview.contentView)
        _ = text.refresh()
        let capacity = floor((view.scrollview.contentSize.height -
            2 * CGFloat(iTermPreferences.topBottomMargins())) / text.lineHeight)
        XCTAssertEqual(capacity, 6, "legal clip must match the six-row PTY")
        let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
        XCTAssertGreaterThan(map.fragments(forSourceRow: 0).count, 6)
        func point(_ column: Int32) -> NSPoint {
            var result = text.point(for: VT100GridCoordMake(column, 0))
            result.y += text.lineHeight / 2
            return result
        }
        XCTAssertTrue(text.visibleRect.contains(point(0)), "first fragment must really be visible")
        XCTAssertFalse(text.visibleRect.contains(point(90)), "match must really be on an offscreen fragment")
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let originals = (0..<session.screen.numberOfLines()).map { row -> (Data, Int32) in
            let line = session.screen.screenCharArray(forLine: row)
            return (Data(bytes: line.line, count: 110 * MemoryLayout<screen_char_t>.stride), line.eol)
        }
        let find = try XCTUnwrap(text.findOnPageHelper.delegate)
        let range = VT100GridCoordRangeMake(90, 0, 96, 0)
        // Actual Find selection/reveal delegate boundary, not query-engine or physical keyboard coverage.
        find.find(onPageSelect: range, logicalWindow: VT100GridRangeMake(0, 0), wrapped: false)
        find.find(onPageRevealRange: range)
        _ = text.refresh()
        XCTAssertEqual(text.selectedText, token)
        XCTAssertEqual(text.selection.selectedIndexes(onAbsoluteLine: session.screen.totalScrollbackOverflow()),
                       IndexSet(integersIn: 90..<96))
        for column: Int32 in 90..<96 {
            XCTAssertTrue(text.visibleRect.contains(point(column)), "Find must reveal actual matched fragment, column \(column)")
        }
        XCTAssertEqual(session.screen.width(), 110)
        XCTAssertEqual(session.screen.height(), 6)
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertEqual(Int(session.screen.numberOfLines()), originals.count)
        for (row, original) in originals.enumerated() {
            let line = session.screen.screenCharArray(forLine: Int32(row))
            XCTAssertEqual(Data(bytes: line.line, count: 110 * MemoryLayout<screen_char_t>.stride), original.0)
            XCTAssertEqual(line.eol, original.1)
        }
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testMarginRefreshWithParagraphHistoryInSixRowClip() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings = ["MalayalamVisualWrap": true, "MalayalamParagraphFlow": true,
                        "ExtendBackgroundColorIntoMargins": true]
        let saved = Dictionary(uniqueKeysWithValues: settings.keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            let drained = expectation(description: "paragraph margin callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
            for key in settings.keys {
                if let value = saved[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 30)
        session.setSize(VT100GridSizeMake(110, 6))
        // Establish the real layout before enabling the ordinary margin refresh.
        text.marginColorAllowed = false
        let phrase = "കേരനിരകളാടും ഹരിത".replacingOccurrences(of: " ", with: "\u{1b}[1C")
        let rowText = Array(repeating: phrase, count: 9).joined(separator: "\u{1b}[1C")
        feed(String(repeating: "\u{1b}[3G" + rowText + "\r\n", count: 8) +
             String(repeating: "\r\n", count: 6) + "\u{1b}[?1049h", to: session)
        XCTAssertGreaterThanOrEqual(session.screen.numberOfScrollbackLines(), 8)
        for row in 0..<8 {
            XCTAssertEqual(session.screen.screenCharArray(forLine: Int32(row)).eol, Int32(EOL_HARD))
        }
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 800,
                                                height: view.compactFrame().height),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        view.layoutSubtreeIfNeeded()
        _ = text.refresh()
        let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
        scroller.userScroll = true
        view.scrollview.contentView.scroll(to: .zero)
        view.scrollview.reflectScrolledClipView(view.scrollview.contentView)
        _ = text.refresh()
        let capacity = floor((view.scrollview.contentSize.height -
            2 * CGFloat(iTermPreferences.topBottomMargins())) / text.lineHeight)
        XCTAssertEqual(capacity, 6, "the native clip must fit the actual six-row PTY")
        let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
        let paragraph = try XCTUnwrap(map.fragments(forSourceRow: 0).first?.paragraph)
        XCTAssertEqual(paragraph.rows.count, 8)
        XCTAssertTrue(map.fragments(forSourceRow: 7).first?.paragraph === paragraph)
        let clip = view.scrollview.contentView.bounds
        let first = text.drawingHelper.sourceRow(forDisplayRow: Int32(floor(clip.minY / text.lineHeight)))
        let last = map.lastSourceRow(atDisplayRow: Int(floor((clip.maxY - 0.001) / text.lineHeight)))
        XCTAssertGreaterThan(last - Int(first) + 1, 6, "six display lines cover more than six source rows")
        text.marginColorAllowed = true
        _ = text.refresh()
        _ = text.updateMarginColor()
        XCTAssertTrue(text.marginColor.enabled.boolValue, "uniform source backgrounds must extend into margins")
        XCTAssertEqual(session.screen.width(), 110)
        XCTAssertEqual(session.screen.height(), 6)
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testSelectedTextPreservesLiteralUTF8AcrossSoftAndHardHistoryRows() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings: [String: Any] = ["MalayalamVisualWrap": true, "MalayalamParagraphFlow": false,
            "CopySelection": false, "CopyLastNewline": false, "TrimWhitespaceOnCopy": false]
        let saved = Dictionary(uniqueKeysWithValues: settings.keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            let drained = expectation(description: "literal extraction callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
            for key in settings.keys {
                if let value = saved[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        XCTAssertFalse(iTermAdvancedSettingsModel.trimWhitespaceOnCopy())
        XCTAssertFalse(iTermPreferences.bool(forKey: kPreferenceKeyCopyLastNewline))
        let pasteboard = NSPasteboard(name: .init("MalayalamLiteralCopy-\(UUID().uuidString)"))
        defer {
            pasteboard.clearContents()
            pasteboard.releaseGlobally()
        }
        let longSuffix = String(repeating: "x", count: 110) + "  tail  "
        // Both original literal payloads retain the same extraction contract under natural wrapping.
        let variants = [
            ("  മലയാളം ന്\u{200D} 👩\u{200D}💻  " + longSuffix, "  രണ്ടാം 🙂 END  "),
            ("  മലയാളം ന്\u{200D}  " + longSuffix, "  👩\u{200D}💻 🙂 END  ")
        ]
        for (a, b) in variants {
            let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 24)
            session.setSize(VT100GridSizeMake(110, 6))
            // Independent input oracle, never reconstructed from source cells or presentation text.
            let expected = Data((a + "\n" + b).utf8)
            XCTAssertLessThanOrEqual(expected.count, Int(iTermAdvancedSettingsModel.maximumBytesToProvideToServices()))
            feed(a, to: session)
            let hardRow = session.screen.cursorY() - 1
            XCTAssertGreaterThan(hardRow, 0, "A must really cross a PTY soft boundary")
            feed("\r\n" + b, to: session)
            let end = VT100GridCoordMake(session.screen.cursorX() - 1, session.screen.cursorY() - 1)
            XCTAssertEqual(end.y, hardRow + 1)
            XCTAssertLessThan(end.y, 5, "the complete input must fit before history retention")
            let originals = (0...end.y).map { row -> (Data, Int32) in
                let source = session.screen.screenCharArray(forLine: row)
                return (Data(bytes: source.line, count: 110 * MemoryLayout<screen_char_t>.stride), source.eol)
            }
            for row in 0..<hardRow { XCTAssertEqual(originals[Int(row)].1, Int32(EOL_SOFT)) }
            XCTAssertEqual(originals[Int(hardRow)].1, Int32(EOL_HARD))
            XCTAssertEqual(originals[Int(end.y)].1, Int32(EOL_HARD))
            feed("\u{1b}[6;1H" + String(repeating: "\r\n", count: 6) + "\u{1b}[?1049h", to: session)
            XCTAssertEqual(session.screen.numberOfScrollbackLines(), 6)
            XCTAssertGreaterThan(session.screen.numberOfScrollbackLines(), end.y)
            let cursor = (session.screen.cursorX(), session.screen.cursorY())
            let height = view.compactFrame().height
            let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 800, height: height),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            windows.append(window)
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            _ = text.refresh()
            let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
            scroller.userScroll = true
            view.scrollview.contentView.scroll(to: .zero)
            view.scrollview.reflectScrolledClipView(view.scrollview.contentView)
            _ = text.refresh()
            let overflow = session.screen.totalScrollbackOverflow()
            text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                VT100GridAbsCoordRangeMake(0, overflow, end.x, overflow + Int64(end.y)), 0, 0),
                mode: .kiTermSelectionModeCharacter)
            // Resize only the presentation. Keep the same source selection through both reflows.
            for width: CGFloat in [800, 260, 800] {
                view.setFrameSize(NSSize(width: width, height: height))
                _ = text.refresh()
                let capacity = floor((view.scrollview.contentSize.height -
                    2 * CGFloat(iTermPreferences.topBottomMargins())) / text.lineHeight)
                XCTAssertEqual(capacity, 6)
                let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
                if width == 260 { XCTAssertGreaterThan(map.fragments(forSourceRow: 0).count, 1) }
                let copied = try XCTUnwrap(text.selectedText)
                XCTAssertEqual(Data(copied.utf8), expected, "literal bytes, including explicit spaces, width \(width)")
                XCTAssertNotEqual(Data(copied.utf8), Data((a + b).utf8), "negative oracle: omitting the HARD newline changes the contract")
                // Production Services export, not Command-C routing or the user's general clipboard.
                let wrote = (text as AnyObject).writeSelection?(to: pasteboard, types: [NSPasteboard.PasteboardType.string])
                XCTAssertEqual(wrote, true)
                XCTAssertEqual(try XCTUnwrap(pasteboard.data(forType: .string)), expected)
                XCTAssertEqual(session.screen.width(), 110)
                XCTAssertEqual(session.screen.height(), 6)
                XCTAssertEqual(session.screen.cursorX(), cursor.0)
                XCTAssertEqual(session.screen.cursorY(), cursor.1)
                for (row, original) in originals.enumerated() {
                    let source = session.screen.screenCharArray(forLine: Int32(row))
                    XCTAssertEqual(Data(bytes: source.line, count: 110 * MemoryLayout<screen_char_t>.stride), original.0)
                    XCTAssertEqual(source.eol, original.1)
                }
                XCTAssertTrue(session.writes.isEmpty)
            }
        }
    }

    // Natural text, anchored columns: every row built from up to four pieces of a small alphabet.
    private func anchoredRowFailures(_ row: String, layout: iTermMalayalamRowLayout, helper: iTermTextDrawingHelper,
                                     line: Int32, columns: Int) -> [String] {
        let width = helper.cellSize.width
        let margin = CGFloat(iTermPreferences.sideMargins())
        let tolerance: CGFloat = 0.000001
        let text = layout.attributedString.string as NSString
        let bounds = layout.cellUTF16Boundaries.map(\.intValue)
        let count = bounds.count - 1
        let anchors = (0..<count).filter { text.substring(with: NSRange(location: bounds[$0], length: bounds[$0 + 1] - bounds[$0])) == "│" }
        func x(_ column: Int) -> CGFloat? { layout.projection(atColumn: column)?.nativeEdge?.x }
        func sameCluster(_ a: Int, _ b: Int) -> Bool {
            a == b || layout.projection(atColumn: a)?.anchorUTF16Index == layout.projection(atColumn: b)?.anchorUTF16Index
        }
        var failures: [String] = []
        if anchors.isEmpty {
            let legacy = iTermMalayalamRowLayout(attributedString: layout.attributedString, cellUTF16Boundaries: layout.cellUTF16Boundaries)
            if layout.anchoredGeometry != nil || legacy?.hasEquivalentGeometry(to: layout) != true ||
                legacy?.naturalWidth != layout.naturalWidth {
                failures.append("(vi) row without an anchor changed geometry")
            }
            return failures.map { "\(row): \($0)" }
        }
        for column in anchors {
            if let actual = x(column), abs(actual - CGFloat(column) * width) > tolerance {
                failures.append("(i) anchor \(column) at \(actual), want \(CGFloat(column) * width)")
            } else if x(column) == nil { failures.append("(i) anchor \(column) has no edge") }
            if let after = x(column + 1), after < CGFloat(column + 1) * width - tolerance {
                failures.append("(ii) column \(column + 1) at \(after) before \(CGFloat(column + 1) * width)")
            }
            if let reported = helper.malayalamX(forColumn: Int32(column), line: line)?.doubleValue,
               abs(CGFloat(reported) - (margin + CGFloat(column) * width)) > 0.0001 {
                failures.append("helper x for anchor \(column) is \(reported)")
            }
        }
        var previous: CGFloat = -.infinity
        for column in 0...count {
            guard let value = x(column) else { continue }
            if value < previous - tolerance { failures.append("(iii) column \(column) at \(value) after \(previous)") }
            previous = value
            guard let hit = layout.hitTest(nativeX: value),
                  hit.logicalColumns.contains(where: { sameCluster($0.intValue, column) }) else {
                failures.append("(v) hit at column \(column) x \(value) left its cluster"); continue
            }
            if let reported = helper.malayalamX(forColumn: Int32(column), line: line)?.doubleValue,
               abs(CGFloat(reported) - (margin + value)) > 0.0001 {
                failures.append("helper x for column \(column) is \(reported), want \(margin + value)")
            }
            if let hitColumn = helper.malayalamColumnFor(x: margin + value, line: line)?.intValue,
               !sameCluster(hitColumn, column) {
                failures.append("helper hit at column \(column) chose \(hitColumn)")
            }
        }
        guard let geometry = layout.anchoredGeometry else { return failures.map { "\(row): \($0)" } + ["\(row): anchored row has no geometry"] }
        if layout.naturalWidth < CGFloat(anchors.last! + 1) * width - tolerance ||
            layout.naturalWidth > CGFloat(columns) * width + tolerance {
            failures.append("row width \(layout.naturalWidth) outside the anchored cells")
        }
        let glyphs: [(index: Int, right: CGFloat)] = (CTLineGetGlyphRuns(layout.line) as! [CTRun]).flatMap { run -> [(Int, CGFloat)] in
            let n = CTRunGetGlyphCount(run)
            var indices = [CFIndex](repeating: 0, count: n), positions = [CGPoint](repeating: .zero, count: n)
            var advances = [CGSize](repeating: .zero, count: n)
            CTRunGetStringIndices(run, CFRange(), &indices)
            CTRunGetPositions(run, CFRange(), &positions)
            CTRunGetAdvances(run, CFRange(), &advances)
            return (0..<n).map { (indices[$0], positions[$0].x + advances[$0].width) }
        }
        for segment in geometry.segments where !segment.isAnchor {
            let limit = anchors.map { CGFloat($0) * width }.first { $0 >= segment.origin + tolerance } ?? CGFloat(columns) * width
            if segment.scale > 1 { failures.append("(iv) text segment stretched by \(segment.scale)") }
            if segment.drawnEnd > limit + tolerance { failures.append("(iv) segment ends at \(segment.drawnEnd) past \(limit)") }
            for glyph in glyphs where NSLocationInRange(glyph.index, segment.utf16Range) {
                if segment.x(forRaw: glyph.right) > limit + 0.001 { failures.append("(iv) glyph at \(segment.x(forRaw: glyph.right)) past \(limit)") }
            }
        }
        return failures.map { "\(row): \($0)" }
    }

    // The row-geometry test rewrites the row without refreshing, so it must not see a display map (the primary
    // screen has one when wrapping is on). The alternate-screen test below needs wrapping.
    private func anchoredRowFixture(visualWrap: Bool = true) throws -> (FooterWriteCapturingSession, PTYTextView, iTermTextDrawingHelper, Int32) {
        let defaults = iTermUserDefaults.userDefaults()
        let saved = ["HindiNaturalRows", "MalayalamVisualWrap", "MalayalamParagraphFlow"].map { ($0, defaults.object(forKey: $0)) }
        addTeardownBlock {
            for (key, value) in saved { if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) } }
        }
        defaults.set(true, forKey: "HindiNaturalRows")
        defaults.set(visualWrap, forKey: "MalayalamVisualWrap")
        defaults.set(false, forKey: "MalayalamParagraphFlow")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, _, text, _) = try fixture(initialText: "")
        session.setSize(VT100GridSizeMake(80, 6))
        _ = text.refresh()
        return (session, text, try XCTUnwrap(text.drawingHelper), session.screen.numberOfScrollbackLines())
    }

    func testAnchoredColumnPredicateCoversExactlyTheStructuralBoxCharacters() {
        let horizontalWords: Set<Substring> = ["LIGHT", "HEAVY", "DOUBLE", "TRIPLE", "QUADRUPLE", "DASH", "HORIZONTAL", "LEFT", "RIGHT", "AND"]
        for value in UInt32(0x24ff)...0x2580 {
            let scalar = Unicode.Scalar(value)!
            let name = scalar.properties.name ?? ""
            let box = (0x2500...0x257f).contains(value)
            let pureHorizontal = box && Set(name.dropFirst("BOX DRAWINGS ".count).split(separator: " ")).isSubset(of: horizontalWords)
            XCTAssertEqual(iTermMalayalamAnchoredGeometry.isAnchor(cell: String(scalar)), box && !pureHorizontal,
                           "U+\(String(value, radix: 16)) \(name)")
        }
        XCTAssertFalse(iTermMalayalamAnchoredGeometry.isAnchor(cell: "│ "))
        XCTAssertFalse(iTermMalayalamAnchoredGeometry.isAnchor(cell: "a│"))
        XCTAssertFalse(iTermMalayalamAnchoredGeometry.isAnchor(cell: ""))
    }

    func testAnchoredColumnsHoldForEveryShortRow() throws {
        let (session, _, helper, first) = try anchoredRowFixture(visualWrap: false)
        let pieces = ["word", "അവൻ", "സ്വാതന്ത്ര്യം", "स्वतंत्रता", " ", "│"]
        var rows: [String] = []
        var level: [[String]] = [[]]
        for _ in 1...4 {
            level = level.flatMap { prefix in pieces.map { prefix + [$0] } }
            rows += level.map { $0.joined() }
        }
        var failures: [String] = [], notAdmitted: [String] = [], natural = 0, anchored = 0
        for row in rows {
            feed("\u{1b}[H\u{1b}[2K" + row, to: session)
            XCTAssertEqual(session.screen.cursorY(), 1, "\(row) must stay on one source row")
            guard let layout = helper.malayalamLayout(atLine: first) else {
                if row.unicodeScalars.contains(where: { (0x0900...0x0dff).contains($0.value) }) { notAdmitted.append(row) }
                continue
            }
            natural += 1
            if layout.anchoredGeometry != nil { anchored += 1 }
            failures += anchoredRowFailures(row, layout: layout, helper: helper, line: first, columns: 80)
        }
        XCTAssertTrue(notAdmitted.isEmpty, "\(notAdmitted.count) rows with script were not admitted, first: \(notAdmitted.prefix(6))")
        XCTAssertGreaterThan(natural, 1000)
        XCTAssertGreaterThan(anchored, 500)
        XCTAssertTrue(failures.isEmpty, "\(failures.count) failures, first: \(failures.prefix(12).joined(separator: "\n"))")
    }

    // Letters and marks of other left-to-right scripts beside Malayalam are natural rows too.
    private static let mixedScriptSamples: [(name: String, sample: String)] = [
        ("cjk", "日本語"), ("kana", "テスト"), ("hiragana", "ひらがな"), ("hangul", "한국어"), ("cyrillic", "Привет"),
        ("greek", "Ελληνικά"), ("thai", "สวัสดีครับ"), ("tamil", "தமிழ்"), ("latin marks", "naïve cafe\u{301}"),
    ]

    func testNaturalRowsAdmitLeftToRightScriptsNextToMalayalam() throws {
        let (session, text, helper, first) = try anchoredRowFixture(visualWrap: false)
        _ = text
        let width = Int(session.screen.width())
        var failures: [String] = []
        for (name, sample) in Self.mixedScriptSamples {
            for row in ["\(name): \(sample) മലയാളം", "മലയാളം \(sample)", "\(sample)മലയാളം\(sample)"] {
                feed("\u{1b}[H\u{1b}[2K" + row, to: session)
                guard let layout = helper.malayalamLayout(atLine: first) else {
                    failures.append("\(row): refused, reason \(helper.malayalamLastRefusalReason ?? "none")")
                    continue
                }
                let bounds = layout.cellUTF16Boundaries.map(\.intValue)
                let length = (layout.attributedString.string as NSString).length
                if bounds.count != width + 1 { failures.append("\(row): \(bounds.count) boundaries for \(width) cells") }
                if bounds.first != 0 || bounds.last != length { failures.append("\(row): boundaries do not span the text") }
                if zip(bounds, bounds.dropFirst()).contains(where: { $0 > $1 }) { failures.append("\(row): boundaries decrease") }
                // A wide character keeps its two cells: its right half is an empty slice, nothing else is.
                let source = session.screen.screenCharArray(forLine: first)
                var contentEnd = Int(source.length)
                while contentEnd > 0 && source.line[contentEnd - 1].complexChar == 0 && source.line[contentEnd - 1].code == 0 { contentEnd -= 1 }
                let spacers = (0..<contentEnd).filter { ScreenCharIsDWC_RIGHT(source.line[$0]) }
                let empty = (0..<contentEnd).filter { bounds[$0] == bounds[$0 + 1] }
                if spacers != empty { failures.append("\(row): empty cells \(empty) differ from wide spacers \(spacers)") }
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) failures: \(failures.prefix(8).joined(separator: "\n"))")
        // Anchored box borders stay on their own column beside every script.
        for (name, sample) in Self.mixedScriptSamples {
            for row in ["│\(sample)│മലയാളം│", "│ മലയാളം │\(sample)│", "\(sample)│മലയാളം│\(sample)"] {
                feed("\u{1b}[H\u{1b}[2K" + row, to: session)
                guard let layout = helper.malayalamLayout(atLine: first) else {
                    failures.append("\(name) \(row): anchored row refused, reason \(helper.malayalamLastRefusalReason ?? "none")")
                    continue
                }
                failures += anchoredRowFailures(row, layout: layout, helper: helper, line: first, columns: width)
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) failures: \(failures.prefix(8).joined(separator: "\n"))")
    }

    func testRightToLeftScriptsAndBidiControlsStayRefusedNextToMalayalam() throws {
        let (session, _, helper, first) = try anchoredRowFixture(visualWrap: false)
        let refused: [(String, String)] = [
            ("hebrew", "שלום"), ("arabic", "مرحبا"), ("syriac", "ܫܠܡܐ"), ("thaana", "ހަބަރު"), ("nko", "ߒߞߏ"),
            ("samaritan", "ࠀࠁ"), ("hebrew mark", "\u{5b0}"), ("arabic mark", "\u{64b}"),
            ("rlm", "\u{200f}"), ("lrm", "\u{200e}"), ("rlo", "\u{202e}"), ("rli", "\u{2067}"),
            ("adlam", "\u{1e900}\u{1e901}"), ("phoenician", "\u{10900}\u{10901}"),
        ]
        var failures: [String] = []
        var reasons = Set<String>()
        for (name, sample) in refused {
            for row in ["\(name): \(sample) മലയാളം", "മലയാളം \(sample)"] {
                feed("\u{1b}[H\u{1b}[2K" + row, to: session)
                if helper.malayalamLayout(atLine: first) != nil { failures.append("\(row): admitted") }
                if let reason = helper.malayalamLastRefusalReason { reasons.insert(reason) }
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) failures: \(failures.prefix(8).joined(separator: "\n"))")
        // Where the builder itself refuses (the terminal marks some RTL rows before the builder sees them), the reason is unchanged.
        XCTAssertTrue(reasons.isSubset(of: ["unsupported-script-or-control"]), "reasons: \(reasons)")
        // The builder's own predicate, which the terminal's right-to-left marking can shadow in the rows above.
        for (name, sample) in refused {
            for scalar in sample.unicodeScalars {
                XCTAssertTrue(iTermIsRightToLeftOrBidiControlCodePoint(scalar.value), "\(name) U+\(String(scalar.value, radix: 16))")
                XCTAssertFalse(iTermIsLeftToRightLetterOrMarkCodePoint(scalar.value), "\(name) U+\(String(scalar.value, radix: 16))")
            }
        }
        for (name, sample) in Self.mixedScriptSamples {
            for scalar in sample.unicodeScalars where scalar != " " {
                XCTAssertFalse(iTermIsRightToLeftOrBidiControlCodePoint(scalar.value), "\(name) U+\(String(scalar.value, radix: 16))")
                XCTAssertTrue(iTermIsLeftToRightLetterOrMarkCodePoint(scalar.value), "\(name) U+\(String(scalar.value, radix: 16))")
            }
        }
        for control in [0x07, 0x1b, 0x7f, 0x85, 0x2028, 0x200b] as [UInt32] {
            XCTAssertFalse(iTermIsLeftToRightLetterOrMarkCodePoint(control), "control or format U+\(String(control, radix: 16))")
        }
    }

    func testAnchoredBorderIsDrawnAtItsColumnAndTheAlternateScreenKeepsItOnOneRow() throws {
        let (session, text, helper, first) = try anchoredRowFixture()
        let width = helper.cellSize.width
        func barCenter(_ row: String) throws -> (column: Int, x: CGFloat) {
            feed("\u{1b}[H\u{1b}[2K" + row, to: session)
            _ = text.refresh()
            let layout = helper.malayalamLayout(atLine: first)
            let bounds = (layout?.cellUTF16Boundaries ?? Array((0...row.count).map { NSNumber(value: $0) })).map(\.intValue)
            let string = (layout?.attributedString.string ?? row) as NSString
            let column = try XCTUnwrap((0..<bounds.count - 1).first {
                string.substring(with: NSRange(location: bounds[$0], length: bounds[$0 + 1] - bounds[$0])) == "│" })
            let bitmap = try renderedBitmap(text, row: first, name: "anchored-border")
            let scale = CGFloat(bitmap.pixelsWide) / bitmap.size.width
            let left = Int((CGFloat(iTermPreferences.sideMargins()) + CGFloat(column) * width) * scale)
            let right = Int((CGFloat(iTermPreferences.sideMargins()) + CGFloat(column + 1) * width) * scale)
            var ink = [CGFloat]()
            for pixel in left..<right {
                let color = bitmap.colorAt(x: pixel, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB)
                if (color?.redComponent ?? 0) > 0.3 { ink.append((CGFloat(pixel) + 0.5) / scale) }
            }
            XCTAssertFalse(ink.isEmpty, "\(row) has no border ink in its cell")
            return (column, ink.reduce(0, +) / CGFloat(max(1, ink.count)))
        }
        let control = try barCenter(String(repeating: " ", count: 11) + "│")
        for row in ["അവൻ അവൻ word │", "സ്വാതന്ത്ര്യം സ്വാതന്ത്ര്യം │", "स्वतंत्रता स्वतंत्रता │"] {
            let natural = try barCenter(row)
            let delta = natural.x - CGFloat(natural.column - control.column) * width - control.x
            XCTAssertEqual(delta, 0, accuracy: 1.5, "\(row) draws its border off its column")
        }
        feed("\u{1b}[?1049h\u{1b}[H" + "അവൻ " + String(repeating: "സ്വാതന്ത്ര്യം ", count: 3) + "│ " +
             String(repeating: "स्वतंत्रता ", count: 4) + "│", to: session)
        _ = text.refresh()
        let map = try XCTUnwrap(helper.malayalamDisplayMap)
        let layout = try XCTUnwrap(helper.malayalamLayout(atLine: first))
        let pieces = map.fragments(forSourceRow: Int(first))
        XCTAssertEqual(pieces.count, 1, "an anchored row never wraps")
        XCTAssertEqual(pieces.first?.originX, 0)
        XCTAssertTrue(pieces.first?.layout === layout)
        let bounds = layout.cellUTF16Boundaries.map(\.intValue)
        let string = layout.attributedString.string as NSString
        let borders = (0..<bounds.count - 1).filter {
            string.substring(with: NSRange(location: bounds[$0], length: bounds[$0 + 1] - bounds[$0])) == "│" }
        XCTAssertEqual(borders.count, 2)
        for column in borders {
            let reported = try XCTUnwrap(helper.malayalamX(forColumn: Int32(column), line: first)).doubleValue
            XCTAssertEqual(CGFloat(reported), CGFloat(iTermPreferences.sideMargins()) + CGFloat(column) * width, accuracy: 0.0001)
        }
    }

    func testMixedMalayalamEmojiKeepsNaturalHistoryGeometryAndSourceCells() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings: [String: Any] = ["MalayalamVisualWrap": true, "MalayalamParagraphFlow": false,
            "CopySelection": false, "CopyLastNewline": false, "TrimWhitespaceOnCopy": false]
        let saved = Dictionary(uniqueKeysWithValues: settings.keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            let drained = expectation(description: "mixed emoji geometry callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
            for key in settings.keys {
                if let value = saved[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 12)
        session.setSize(VT100GridSizeMake(110, 6))
        let literal = "മലയാളം 👩🏽\u{200D}💻🙂 🌶\u{FE0F} 🌶\u{FE0E} 🇮🇳 1\u{FE0F}\u{20E3} END " + String(repeating: "മ", count: 24)
        feed(literal, to: session)
        XCTAssertEqual(session.screen.cursorY(), 1, "mixed input must fit one real source row")
        let endColumn = session.screen.cursorX() - 1
        let original = session.screen.screenCharArray(forLine: 0)
        let bytes = Data(bytes: original.line, count: 110 * MemoryLayout<screen_char_t>.stride)
        XCTAssertEqual(original.eol, Int32(EOL_HARD))
        let rightHalves = (0..<Int(endColumn)).filter { ScreenCharIsDWC_RIGHT(original.line[$0]) }
        XCTAssertGreaterThanOrEqual(rightHalves.count, 2, "real terminal wide-cell aliases must be present")
        feed("\u{1b}[6;1H" + String(repeating: "\r\n", count: 6) + "\u{1b}[?1049h", to: session)
        XCTAssertEqual(session.screen.numberOfScrollbackLines(), 6)
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let height = view.compactFrame().height
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 800, height: height),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        _ = text.refresh()
        let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
        scroller.userScroll = true
        view.scrollview.contentView.scroll(to: .zero)
        view.scrollview.reflectScrolledClipView(view.scrollview.contentView)
        _ = text.refresh()
        for width: CGFloat in [800, 260] {
            view.setFrameSize(NSSize(width: width, height: height))
            _ = text.refresh()
            // Desired mixed-row support: current source rejects supplementary emoji before this point.
            let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            let layout = try XCTUnwrap(map.sourceLayout(forRow: 0))
            XCTAssertEqual(Data(layout.attributedString.string.utf8), Data(literal.utf8))
            XCTAssertEqual(layout.cellUTF16Boundaries.count, 111)
            let utf16 = layout.attributedString.string as NSString
            for value in layout.cellUTF16Boundaries {
                let offset = value.intValue
                if offset > 0 && offset < utf16.length {
                    XCTAssertFalse(CFStringIsSurrogateHighCharacter(utf16.character(at: offset - 1)) &&
                        CFStringIsSurrogateLowCharacter(utf16.character(at: offset)), "no cell boundary splits a surrogate pair")
                }
            }
            for column in rightHalves {
                XCTAssertEqual(layout.cellUTF16Boundaries[column], layout.cellUTF16Boundaries[column + 1],
                    "DWC_RIGHT remains an empty source alias, not a manufactured half-width")
            }
            let pieces = map.fragments(forSourceRow: 0)
            if width == 260 { XCTAssertGreaterThan(pieces.count, 1) }
            let independent = CTLineCreateWithAttributedString(layout.attributedString)
            for emoji in ["👩🏽\u{200D}💻", "🙂", "🌶\u{FE0F}", "🌶\u{FE0E}", "🇮🇳", "1\u{FE0F}\u{20E3}"] {
                let range = (literal as NSString).range(of: emoji)
                let first = try XCTUnwrap(layout.cellUTF16Boundaries.firstIndex(of: NSNumber(value: range.location)))
                let last = try XCTUnwrap(layout.cellUTF16Boundaries.lastIndex(of: NSNumber(value: NSMaxRange(range))))
                for (column, offset) in [(first, range.location), (last, NSMaxRange(range))] {
                    let projection = try XCTUnwrap(layout.projection(atColumn: column))
                    XCTAssertEqual(projection.kind, .nativeEdge, "only actual emoji cluster endpoints require carets")
                    let edge = try XCTUnwrap(projection.nativeEdge)
                    var secondary: CGFloat = 0
                    let primary = CTLineGetOffsetForStringIndex(independent, offset, &secondary)
                    XCTAssertTrue(abs(edge.x - primary) < 0.001 || abs(edge.x - secondary) < 0.001)
                    let hit = try XCTUnwrap(layout.hitTest(nativeX: edge.x))
                    XCTAssertTrue(hit.logicalColumns.contains(NSNumber(value: column)))
                }
                for piece in pieces {
                    let overlap = NSIntersectionRange(piece.sourceRange, range)
                    XCTAssertTrue(overlap.length == 0 || overlap == range, "visual wrap must not split an emoji cluster")
                }
            }
            let overflow = session.screen.totalScrollbackOverflow()
            text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                VT100GridAbsCoordRangeMake(0, overflow, endColumn, overflow), 0, 0), mode: .kiTermSelectionModeCharacter)
            XCTAssertEqual(Data(try XCTUnwrap(text.selectedText).utf8), Data(literal.utf8))
            text.selection.clear()
            _ = try renderedBitmap(text, row: 0, name: "mixed-emoji-native-history-\(Int(width))")
            let current = session.screen.screenCharArray(forLine: 0)
            XCTAssertEqual(Data(bytes: current.line, count: 110 * MemoryLayout<screen_char_t>.stride), bytes)
            XCTAssertEqual(current.eol, Int32(EOL_HARD))
            XCTAssertEqual(session.screen.cursorX(), cursor.0)
            XCTAssertEqual(session.screen.cursorY(), cursor.1)
            XCTAssertEqual(session.screen.width(), 110)
            XCTAssertEqual(session.screen.height(), 6)
            let capacity = floor((view.scrollview.contentSize.height -
                2 * CGFloat(iTermPreferences.topBottomMargins())) / text.lineHeight)
            XCTAssertEqual(capacity, 6)
            XCTAssertTrue(session.writes.isEmpty)
        }
        // A supplementary letter of a left-to-right script is admitted, and a format control is still refused.
        feed("\u{1b}[Hമലയാളം \u{10400}", to: session)
        _ = text.refresh()
        XCTAssertNotNil(text.drawingHelper.malayalamDisplayMap)
        XCTAssertNotNil(text.drawingHelper.malayalamLayout(atLine: session.screen.numberOfScrollbackLines()))
        feed("\u{1b}[Hമലയാളം \u{e000}", to: session) // private use: no script, so still refused
        _ = text.refresh()
        XCTAssertNotNil(text.drawingHelper.malayalamDisplayMap, "unsupported text is local to its grid row")
        XCTAssertNil(text.drawingHelper.malayalamLayout(atLine: session.screen.numberOfScrollbackLines()))
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testFailedBoxedHistoryRowDoesNotDisableOtherNaturalRows() throws {
        try withVisualWrap {
            let defaults = iTermUserDefaults.userDefaults()
            let copyKeys = ["CopySelection", "CopyLastNewline"]
            let savedCopy = copyKeys.map { defaults.object(forKey: $0) }
            for key in copyKeys { defaults.set(false, forKey: key) }
            defer {
                for (key, value) in zip(copyKeys, savedCopy) {
                    if let value { defaults.set(value, forKey: key) }
                    else { defaults.removeObject(forKey: key) }
                }
                settleRefreshCallbacks()
            }
            let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 2000)
            let bad = "│ മലയാളം \u{e000} │"
            let natural = String(repeating: "കേ", count: 39)
            feed(bad + "\r\n" + natural + "\r\n", to: session)
            let originalBad = session.screen.screenCharArray(forLine: 0).data
            let originalNatural = session.screen.screenCharArray(forLine: 1).data
            let helper = try XCTUnwrap(text.drawingHelper)
            for appended in [false, true] {
                if appended {
                    feed(String(repeating: "newer output\r\n", count: 350) + natural + "\r\n", to: session)
                }
                let cursor = (session.screen.cursorX(), session.screen.cursorY())
                _ = text.refresh()
                let prepared = helper.malayalamRowLayoutPreparationCount
                for cached in [false, true] {
                    if cached { _ = text.refresh() }
                    let map = try XCTUnwrap(helper.malayalamDisplayMap,
                        "failed table must stay local, appended=\(appended), cached=\(cached)")
                    let plain = try XCTUnwrap(map.fragments(forSourceRow: 0).first)
                    XCTAssertEqual(map.fragments(forSourceRow: 0).count, 1)
                    XCTAssertNil(plain.layout)
                    XCTAssertNil(plain.tableRow)
                    XCTAssertNil(plain.paragraph)
                    XCTAssertEqual(plain.firstColumn, 0)
                    XCTAssertEqual(plain.endColumn, Int(session.screen.width()))
                    XCTAssertGreaterThan(map.fragments(forSourceRow: 1).count, 1)
                    if appended {
                        XCTAssertGreaterThan(map.sourceRowCount, 350)
                        let newest = Int(session.screen.numberOfScrollbackLines() + session.screen.cursorY() - 2)
                        XCTAssertGreaterThan(map.fragments(forSourceRow: newest).count, 1)
                    }
                    XCTAssertEqual(helper.malayalamRowLayoutPreparationCount, prepared,
                                   "unchanged refresh must retain the negative prepared-row cache too")
                }
                XCTAssertEqual(session.screen.totalScrollbackOverflow(), 0)
                XCTAssertEqual(session.screen.screenCharArray(forLine: 0).data, originalBad)
                XCTAssertEqual(session.screen.screenCharArray(forLine: 1).data, originalNatural)
                XCTAssertEqual(session.screen.cursorX(), cursor.0)
                XCTAssertEqual(session.screen.cursorY(), cursor.1)
            }
            // Read the failed row using the real view's grid fallback, not a natural-layout hit oracle.
            (view.scrollview.verticalScroller as? PTYScroller)?.userScroll = true
            view.scrollview.contentView.scroll(to: .zero)
            view.scrollview.reflectScrolledClipView(view.scrollview.contentView)
            _ = text.refresh()
            var point = text.point(for: VT100GridCoordMake(0, 0))
            point.x += text.charWidth * 0.1
            point.y += text.lineHeight * 0.5
            let hit = text.coord(for: point, allowRightMarginOverflow: false)
            XCTAssertEqual(hit.x, 0)
            XCTAssertEqual(hit.y, 0)
            for (end, expected) in [(Int32(1), "│"), (session.screen.width(), bad)] {
                text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                    VT100GridAbsCoordRangeMake(0, 0, end, 0), 0, 0), mode: .kiTermSelectionModeCharacter)
                XCTAssertEqual(text.selectedText, expected)
                text.selection.clear()
            }
            session.clearScrollbackBuffer()
            _ = text.refresh()
            XCTAssertEqual(session.screen.numberOfScrollbackLines(), 0)
            let recovered = try XCTUnwrap(helper.malayalamDisplayMap)
            let liveNatural = Int(session.screen.cursorY()) - 2
            XCTAssertEqual(session.screen.screenCharArray(forLine: Int32(liveNatural)).stringValue, natural)
            XCTAssertGreaterThan(recovered.fragments(forSourceRow: liveNatural).count, 1)
            XCTAssertTrue(session.writes.isEmpty)
        }
    }

    func testUnsupportedRowsKeepNeighboringMalayalamWrapped() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["MalayalamVisualWrap", "MalayalamParagraphFlow", "CopySelection", "CopyLastNewline"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            let drained = expectation(description: "row-local callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        defaults.set(true, forKey: keys[0])
        defaults.set(false, forKey: keys[2])
        defaults.set(false, forKey: keys[3])
        let prose = String(repeating: "മ", count: 90)
        for paragraph in [false, true] {
            defaults.set(paragraph, forKey: keys[1])
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            let (session, view, text, _) = try fixture(initialText: "")
            var profile = try XCTUnwrap(session.profile)
            profile[KEY_SCROLLBACK_IN_ALTERNATE_SCREEN] = false
            session.setPreferencesFromAddressBookEntry(profile)
            session.setSize(VT100GridSizeMake(110, 6))
            let height = view.compactFrame().height
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: height),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            windows.append(window)
            feed("\u{1b}[?1049h", to: session)
            let helper = try XCTUnwrap(text.drawingHelper)
            try prefixes([], depth: 3, eventCount: 3) { events in
                var kind = 0
                var narrow = true
                var scrolled = false
                for event in [-1] + events {
                    if event == 0 { kind = (kind + 1) % 3 }
                    if event == 1 { narrow.toggle() }
                    if event == 2 { scrolled.toggle() }
                    view.setFrameSize(NSSize(width: narrow ? 260 : 400, height: height))
                    let middle = "ROW മലയാളം" + (kind == 2 ? " \u{e000}" : "")
                    feed("\u{1b}[0m\u{1b}[H\u{1b}[2J" + prose + "\u{1b}[2;1H" +
                         (kind == 1 ? "\u{1b}[5m" : "") + middle + "\u{1b}[0m\u{1b}[3;1H" + prose + "\u{1b}[6;1H", to: session)
                    let base = session.screen.numberOfScrollbackLines()
                    XCTAssertEqual(session.screen.width(), 110)
                    let source = (0..<session.screen.numberOfLines()).map { session.screen.screenCharArray(forLine: $0).data }
                    let cursor = (session.screen.cursorX(), session.screen.cursorY())
                    _ = text.refresh()
                    let map = try XCTUnwrap(helper.malayalamDisplayMap, "paragraph=\(paragraph), events=\(events), kind=\(kind)")
                    XCTAssertGreaterThan(map.fragments(forSourceRow: Int(base)).count, 1)
                    XCTAssertGreaterThan(map.fragments(forSourceRow: Int(base + 2)).count, 1)
                    let pieces = map.fragments(forSourceRow: Int(base + 1))
                    if kind != 0 { XCTAssertEqual(pieces.count, 1) }
                    XCTAssertEqual(pieces[0].layout == nil, kind != 0)
                    let clip = view.scrollview.contentView
                    (view.scrollview.verticalScroller as? PTYScroller)?.userScroll = true
                    clip.scroll(to: NSPoint(x: 0, y: scrolled ? text.lineHeight : 0))
                    view.scrollview.reflectScrolledClipView(clip)
                    let cold = try XCTUnwrap(text.perform(NSSelectorFromString("newDrawingHelperForOffscreenRendering"))?
                        .takeRetainedValue() as? iTermTextDrawingHelper)
                    cold.didFinishSetup()
                    for row: Int32 in [base, base + 1, base + 2] {
                        let actual = helper.malayalamLayout(atLine: row)
                        let expected = cold.malayalamLayout(atLine: row)
                        XCTAssertEqual(actual?.attributedString, expected?.attributedString)
                        XCTAssertEqual(actual?.cellUTF16Boundaries, expected?.cellUTF16Boundaries)
                    }
                    let builds = helper.malayalamRowLayoutBuildCount
                    _ = text.refresh()
                    XCTAssertEqual(helper.malayalamRowLayoutBuildCount, builds)
                    let absolute = Int64(base) + session.screen.totalScrollbackOverflow()
                    text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                        VT100GridAbsCoordRangeMake(0, absolute, 90, absolute + 2), 0, 0), mode: .kiTermSelectionModeCharacter)
                    XCTAssertEqual(text.selectedText, prose + "\n" + middle + "\n" + prose)
                    text.selection.clear()
                    XCTAssertEqual((0..<session.screen.numberOfLines()).map { session.screen.screenCharArray(forLine: $0).data }, source)
                    XCTAssertEqual(session.screen.cursorX(), cursor.0)
                    XCTAssertEqual(session.screen.cursorY(), cursor.1)
                    XCTAssertTrue(session.writes.isEmpty)
                }
            }
            // Invalid selector contexts stay unsupported, but cannot disable their neighbors.
            for invalid in ["A\u{FE0F}", "\u{FE0E}", "A\u{20E3}"] {
                feed("\u{1b}[2;1H\u{1b}[2Kമലയാളം " + invalid, to: session)
                _ = text.refresh()
                XCTAssertNil(helper.malayalamLayout(atLine: session.screen.numberOfScrollbackLines() + 1))
                XCTAssertNotNil(helper.malayalamDisplayMap)
            }
            feed("\u{1b}[2;1H\u{1b}[2K│ മലയാളം \u{e000} │", to: session)
            _ = text.refresh()
            let badRow = session.screen.numberOfScrollbackLines() + 1
            XCTAssertNil(helper.malayalamLayout(atLine: badRow), "unsupported boxed text still refuses natural layout")
            let map = try XCTUnwrap(helper.malayalamDisplayMap, "failed boxed rows must not disable their neighbors")
            let pieces = map.fragments(forSourceRow: Int(badRow))
            XCTAssertEqual(pieces.count, 1)
            XCTAssertNil(pieces.first?.layout)
            XCTAssertNil(pieces.first?.tableRow)
            XCTAssertNil(pieces.first?.paragraph)
        }
    }

    func testTextDragCopiesOriginalParagraphHistoryAcrossUpdates() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings: [String: Any] = ["MalayalamVisualWrap": true, "MalayalamParagraphFlow": true,
                                       "CopySelection": false]
        let saved = Dictionary(uniqueKeysWithValues: settings.keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            let drained = expectation(description: "history drag callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
            for key in settings.keys {
                if let value = saved[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, view, text, _) = try fixture(initialText: "", scrollbackLines: 12)
        session.setSize(VT100GridSizeMake(110, 6))
        let phrase = "കേരനിരകളാടും ഹരിത".replacingOccurrences(of: " ", with: "\u{1b}[1C")
        let first = Array(repeating: phrase, count: 9).joined(separator: "\u{1b}[1C")
        let second = Array(repeating: phrase, count: 7).joined(separator: "\u{1b}[1C")
        feed("\u{1b}[1;3H" + first + "\u{1b}[2;3H" + second + "\u{1b}[6;1H" +
             String(repeating: "\r\n", count: 6) + "\u{1b}[?1049h", to: session)
        XCTAssertEqual(session.screen.numberOfScrollbackLines(), 6, "the paragraph must really reside in retained history")
        let original = (0..<2).map { session.screen.screenCharArray(forLine: Int32($0)) }
        XCTAssertEqual(original.map { $0.eol }, [Int32(EOL_HARD), Int32(EOL_HARD)])
        let bytes = original.map { Data(bytes: $0.line, count: 110 * MemoryLayout<screen_char_t>.stride) }
        // Stop inside the second source row so both drag endpoints fit the six-line clip.
        let endColumn = 3
        func sourceSlice(_ row: Int, _ range: Range<Int>) -> String {
            range.map { column in
                let cell = original[row].line.advanced(by: column)
                return cell.pointee.code == 0 ? " " : (ScreenCharToStr(cell) ?? "")
            }.joined()
        }
        // Independent original HARD-row/cell oracle, not the joined paragraph display string.
        let expected = sourceSlice(0, 3..<110).trimmingCharacters(in: .whitespaces) + "\n" +
                       sourceSlice(1, 0..<endColumn)
        let frameHeight = view.compactFrame().height
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 800, height: frameHeight),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.makeFirstResponder(text))
        var eventNumber = 100
        var dragContext = ""
        func mouse(_ kind: NSEvent.EventType, column: Int32, row: Int32) throws {
            _ = text.refresh()
            var point = text.point(for: VT100GridCoordMake(column, row))
            point.y += text.lineHeight / 2
            let clip = view.scrollview.contentView.bounds
            let piece = text.drawingHelper.malayalamDisplayMap?.fragment(forColumn: Int(column), sourceRow: Int(row))
            let firstVisible = text.drawingHelper.sourceRow(forDisplayRow: Int32(floor(clip.minY / text.lineHeight)))
            XCTAssertTrue(text.visibleRect.contains(point),
                "\(dragContext) stage=\(kind) source=(\(column),\(row)) point=\(point) visible=\(text.visibleRect) " +
                "clip=\(clip) fragment=\(String(describing: piece?.displayRow)) firstVisibleSource=\(firstVisible)")
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: text.convert(point, to: nil),
                modifierFlags: [], timestamp: Double(eventNumber), windowNumber: window.windowNumber,
                context: nil, eventNumber: eventNumber, clickCount: 1, pressure: 1))
            eventNumber += 1
            switch kind {
            case .leftMouseDown: text.mouseDown(with: event)
            case .leftMouseDragged: text.mouseDragged(with: event)
            default: text.mouseUp(with: event)
            }
        }
        // All short pairs of viewport reflow and addressed output, in both drag directions.
        for before in 0..<2 {
            for during in 0..<2 {
                for reverse in [false, true] {
                    dragContext = "before=\(before) during=\(during) reverse=\(reverse)"
                    text.selection.clear()
                    var narrow = false
                    view.setFrameSize(NSSize(width: 800, height: frameHeight))
                    _ = text.refresh()
                    let scroller = try XCTUnwrap(view.scrollview.verticalScroller as? PTYScroller)
                    scroller.userScroll = true
                    view.scrollview.contentView.scroll(to: .zero)
                    view.scrollview.reflectScrolledClipView(view.scrollview.contentView)
                    func update(_ event: Int) {
                        if event == 0 {
                            narrow.toggle()
                            view.setFrameSize(NSSize(width: narrow ? 560 : 800, height: frameHeight))
                        } else { feed("\u{1b}[4;1HSTATUS\u{1b}[6;1H", to: session) }
                        _ = text.refresh()
                        let capacity = floor((view.scrollview.contentSize.height -
                            2 * CGFloat(iTermPreferences.topBottomMargins())) / text.lineHeight)
                        XCTAssertEqual(capacity, 6, "native clip must match the six-row PTY, including footer reservation")
                    }
                    update(before)
                    let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
                    let group = try XCTUnwrap(map.fragments(forSourceRow: 0).first?.paragraph)
                    XCTAssertTrue(map.fragments(forSourceRow: 1).first?.paragraph === group)
                    // Column three is a visible cluster edge, not the collapsed indent aliases at zero through two.
                    let start: (Int32, Int32) = reverse ? (Int32(endColumn), 1) : (3, 0)
                    let end: (Int32, Int32) = reverse ? (3, 0) : (Int32(endColumn), 1)
                    try mouse(.leftMouseDown, column: start.0, row: start.1)
                    XCTAssertTrue(text.selection.live, "test must enter the production text-drag path")
                    update(during)
                    try mouse(.leftMouseDragged, column: end.0, row: end.1)
                    try mouse(.leftMouseUp, column: end.0, row: end.1)
                    XCTAssertFalse(text.selection.live)
                    XCTAssertEqual(text.selectedText, expected, "before=\(before), during=\(during), reverse=\(reverse)")
                    for row in 0..<2 {
                        let current = session.screen.screenCharArray(forLine: Int32(row))
                        XCTAssertEqual(Data(bytes: current.line, count: 110 * MemoryLayout<screen_char_t>.stride), bytes[row])
                        XCTAssertEqual(current.eol, Int32(EOL_HARD))
                    }
                    XCTAssertEqual(session.screen.width(), 110)
                    XCTAssertEqual(session.screen.height(), 6)
                    XCTAssertTrue(session.writes.isEmpty, "ordinary local copy must not send terminal input")
                }
            }
        }
    }

    func testUnderlinedMalayalamHeadingKeepsNaturalGeometryAndDecoration() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let saved = defaults.object(forKey: "MalayalamVisualWrap")
        defer {
            if let saved { defaults.set(saved, forKey: "MalayalamVisualWrap") }
            else { defaults.removeObject(forKey: "MalayalamVisualWrap") }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        defer {
            // Match the visual-wrap fixture: drain queued margin updates before session teardown.
            let drained = expectation(description: "fixture refresh callbacks drained")
            DispatchQueue.main.async { DispatchQueue.main.async { drained.fulfill() } }
            wait(for: [drained], timeout: 5)
        }
        defaults.set(true, forKey: "MalayalamVisualWrap")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        func check(_ events: [Int]) throws {
            let (session, view, text, _) = try fixture(initialText: "")
            // Synthetic sessions need each used palette entry before any indexed text can draw.
            let helper = try XCTUnwrap(text.drawingHelper)
            let colors = try XCTUnwrap(helper.colorMap as? iTermColorMap)
            colors.setColor(.white, forKey: Int32(kColorMapForeground))
            colors.setColor(.black, forKey: Int32(kColorMapBackground))
            colors.setColor(.white, forKey: Int32(kColorMapBold))
            colors.setColor(.black, forKey: Int32(kColorMapSelection))
            colors.setColor(.white, forKey: Int32(kColorMapSelectedText))
            colors.setColor(.white, forKey: Int32(kColorMap8bitBase + 231))
            colors.setColor(.green, forKey: Int32(kColorMap8bitBase + 2))
            colors.setColor(.green, forKey: Int32(kColorMap8bitBase + 10))
            colors.setColor(.red, forKey: Int32(kColorMapUnderline))
            feed(String(repeating: "HISTORY\r\n", count: 7) + "\u{1b}[?1049h\u{1b}[2J", to: session)
            let row = session.screen.numberOfScrollbackLines()
            XCTAssertGreaterThan(row, 0, "heading must keep full-document mapping with retained history")
            var underlined = true
            var styled = true
            var narrow = false
            var selection = 0
            var colored = false
            for (index, event) in ([-1] + events).enumerated() {
                switch event {
                case 0: underlined.toggle()
                case 1: styled.toggle()
                case 2:
                    narrow.toggle()
                    view.setFrameSize(NSSize(width: narrow ? 130 : 640, height: view.frame.height))
                case 3: selection = (selection + 1) % 3
                case 4: colored.toggle()
                default: break
                }
                let style = "\u{1b}[0m" + (styled ? "\u{1b}[1;3m" : "") + (underlined ? "\u{1b}[4m" : "")
                let title = colored ? "കേരളപ്\u{1b}[32mപിറവി\u{1b}[39m" : "കേരളപ്പിറവി"
                feed("\u{1b}[1;1H\u{1b}[2K\u{1b}[38;5;231m⏺\u{1b}[0m\u{1b}[1;3H" + style +
                     title + "\u{1b}[0m\u{1b}[2;1HASCII\u{1b}[6;1H", to: session)
                let source = session.screen.screenCharArray(forLine: row)
                XCTAssertEqual(source.stringValueIncludingEmbeddedNulls, "⏺\0കേരളപ്പിറവി")
                XCTAssertEqual(source.line[1].code, 0, "captured spacer stays an actual NUL cell")
                for column in 2..<9 {
                    XCTAssertEqual(source.line[column].bold, styled ? 1 : 0)
                    XCTAssertEqual(source.line[column].italic, styled ? 1 : 0)
                    XCTAssertEqual(source.line[column].underline, underlined ? 1 : 0)
                }
                let originalCells = source.data
                if selection > 0 {
                    let absolute = Int64(row) + session.screen.totalScrollbackOverflow()
                    let first: Int32 = selection == 1 ? 2 : 5
                    let end: Int32 = selection == 1 ? 9 : 6
                    text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                        VT100GridAbsCoordRangeMake(first, absolute, end, absolute), 0, 0), mode: .kiTermSelectionModeCharacter)
                    XCTAssertEqual(text.selectedText, selection == 1 ? "കേരളപ്പിറവി" : "പ്")
                } else { text.selection.clear() }
                _ = text.refresh()
                let layout = try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: row), "single underline must not force grid fallback")
                let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap, "one heading must not disable the full document map")
                let pieces = map.fragments(forSourceRow: Int(row))
                XCTAssertFalse(pieces.isEmpty)
                let recovered = pieces.map { layout.attributedString.attributedSubstring(from: $0.sourceRange).string }.joined()
                XCTAssertEqual(recovered, "⏺ കേരളപ്പിറവി")
                let left = try XCTUnwrap(layout.projection(atColumn: 2)?.nativeEdge)
                let right = try XCTUnwrap(layout.projection(atColumn: 9)?.nativeEdge)
                // Paint representative endpoint states; every prefix still checks source and geometry.
                if index == events.count && (events.isEmpty || events == [0] || events == [2] || events == [3, 3, 4]) {
                    let bitmap = try renderedBitmap(text, row: row, includeSelection: selection > 0, name: "heading-\(events)-\(event)")
                    var redXs = [Int]()
                    var bands = 0
                    var previousRed = false
                    for y in 0..<bitmap.pixelsHigh {
                        var rowRed = false
                        for x in 0..<bitmap.pixelsWide {
                            let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                            if color.redComponent > 0.5 && color.greenComponent < 0.2 && color.blueComponent < 0.2 {
                                rowRed = true
                                redXs.append(x)
                            }
                        }
                        if rowRed && !previousRed { bands += 1 }
                        previousRed = rowRed
                    }
                    if underlined {
                        let titleRange = NSRange(location: 2, length: "കേരളപ്പിറവി".utf16.count)
                        let decoratedPieces = pieces.filter { NSIntersectionRange($0.sourceRange, titleRange).length > 0 }.count
                        XCTAssertGreaterThanOrEqual(bands, decoratedPieces, "every decorated natural fragment must paint its underline")
                        if pieces.count == 1 {
                            let scale = CGFloat(bitmap.pixelsWide) / text.frame.width
                            let origin = CGFloat(iTermPreferences.sideMargins()) + pieces[0].originX
                            XCTAssertEqual(CGFloat(try XCTUnwrap(redXs.min())) / scale, origin + left.x, accuracy: 2)
                            XCTAssertEqual(CGFloat(try XCTUnwrap(redXs.max())) / scale, origin + right.x, accuracy: 2)
                        }
                    } else { XCTAssertTrue(redXs.isEmpty, "removing underline must remove its pixels") }
                }
                XCTAssertEqual(session.screen.screenCharArray(forLine: row).data, originalCells,
                               "drawing and selection must preserve heading source/style cells")
                XCTAssertTrue(session.writes.isEmpty)
            }
            // Unsupported variants remain explicit fallback, then ordinary single underline recovers.
            feed("\u{1b}[1;3H\u{1b}[4:3mകേരളപ്പിറവി\u{1b}[0m", to: session)
            _ = text.refresh()
            XCTAssertNil(text.drawingHelper.malayalamLayout(atLine: row))
            XCTAssertNotNil(text.drawingHelper.malayalamDisplayMap, "curly underline stays local")
            feed("\u{1b}[1;3H\u{1b}[4mകേരളപ്പിറവി\u{1b}[0m", to: session)
            _ = text.refresh()
            XCTAssertNotNil(text.drawingHelper.malayalamDisplayMap)
        }
        try prefixes([], depth: 2, eventCount: 5, check: check)
        try check([3, 3, 4])
    }

    func testInactiveFooterSelectionRevealsOverflowAcrossStateChanges() throws {
        let (session, view, text, footer) = try fixture(initialText: String(repeating: "മ", count: 18) + "Z\r\n")
        let row = session.screen.numberOfScrollbackLines()
        let absolute = Int64(row) + session.screen.totalScrollbackOverflow()
        let original = try XCTUnwrap(session.screen.screenCharArray(forLine: row)).stringValue
        let margin = CGFloat(iTermPreferences.sideMargins())
        let initialLayout = try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: row))
        let nativeLine = CTLineCreateWithAttributedString(initialLayout.attributedString)
        let nativeLeft = CTLineGetOffsetForStringIndex(nativeLine, 18, nil)
        let nativeRight = CTLineGetOffsetForStringIndex(nativeLine, 19, nil)
        let narrow = max(80, nativeRight / 2)
        XCTAssertGreaterThan(nativeLeft, narrow, "fixture must really overflow before selecting")

        // All short prefixes of selection, clear, viewport resize, mode and cursor changes.
        func check(_ events: [Int]) throws {
            var columns = IndexSet()
            var inspected = false
            var enabled = true
            var active = false
            var width = narrow
            session.setSize(VT100GridSizeMake(40, 6))
            text.selection.clear()
            iTermUserDefaults.userDefaults().set(true, forKey: "MalayalamNaturalRows")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            feed("\u{1b}[2;1H", to: session)
            func projectedLeft() throws -> CGFloat {
                let helper = try XCTUnwrap(text.drawingHelper)
                let frame = NSRect(x: 0, y: 0, width: width, height: 200)
                helper.configureForOffscreenRendering(withFrame: frame, visibleRect: frame,
                    renderedRows: NSRange(location: Int(row), length: 1))
                return CGFloat(try XCTUnwrap(helper.malayalamX(forColumn: 18, line: row)).doubleValue)
            }
            for event in events {
                switch event {
                case 0:
                    if enabled {
                        // Choose the output row, then dispatch through the existing real footer.
                        text.selectMalayalamColumn(0, absoluteRow: absolute)
                        drawNotification(text)
                        let cursor = (session.screen.cursorX(), session.screen.cursorY())
                        try click(footer, column: 18)
                        columns = IndexSet(integer: 18)
                        inspected = true
                        XCTAssertEqual(session.screen.cursorX(), cursor.0)
                        XCTAssertEqual(session.screen.cursorY(), cursor.1)
                    }
                case 1: text.selection.clear(); columns = IndexSet(); inspected = false
                case 2: width = width == narrow ? nativeRight + 2 * margin + 20 : narrow
                case 3: enabled.toggle(); if !enabled { inspected = false }
                case 4: active.toggle(); feed(active ? "\u{1b}[1;20H" : "\u{1b}[2;1H", to: session)
                case 5:
                    let range = VT100GridAbsWindowedRangeMake(
                        VT100GridAbsCoordRangeMake(18, absolute, 19, absolute), 0, 0)
                    text.selection.setSelectedLogicalRange(range, mode: .kiTermSelectionModeCharacter)
                    columns = IndexSet(integer: 18); inspected = false
                case 6:
                    session.setSize(VT100GridSizeMake(session.screen.width() == 40 ? 39 : 40, 6))
                    inspected = false
                case 7:
                    // Dragging must not follow its changing first selected column.
                    if enabled {
                        let before = try projectedLeft()
                        text.selection.begin(at: VT100GridAbsCoordMake(18, absolute),
                            mode: .kiTermSelectionModeCharacter, resume: false, append: false)
                        _ = text.selection.moveEndpoint(to: VT100GridAbsCoordMake(0, absolute))
                        XCTAssertEqual(try projectedLeft(), before, accuracy: 0.001,
                            "live drag must retain the pre-drag projection")
                        text.selection.endLive()
                        columns = IndexSet(integersIn: 0..<18); inspected = false
                    }
                default: XCTFail("unknown event")
                }
                iTermUserDefaults.userDefaults().set(enabled, forKey: "MalayalamNaturalRows")
                iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                let helper = try XCTUnwrap(text.drawingHelper)
                let frame = NSRect(x: 0, y: 0, width: width, height: 200)
                helper.configureForOffscreenRendering(withFrame: frame, visibleRect: frame,
                    renderedRows: NSRange(location: Int(row), length: 1))
                if enabled {
                    let left = try XCTUnwrap(helper.malayalamX(forColumn: 18, line: row)).doubleValue
                    let right = try XCTUnwrap(helper.malayalamX(forColumn: 19, line: row)).doubleValue
                    if inspected || active {
                        XCTAssertGreaterThanOrEqual(left, margin, "selected glyph start must remain visible: \(events)")
                        XCTAssertLessThanOrEqual(right, width - margin - 2 + 0.001,
                            "footer selection must reveal inactive overflow: \(events)")
                    } else {
                        XCTAssertEqual(left, margin + nativeLeft, accuracy: 0.001,
                            "clearing selection must remove inactive pan")
                    }
                    XCTAssertEqual(right - left, nativeRight - nativeLeft, accuracy: 0.001,
                        "panning must not squeeze the selected glyph")
                    let hit = try XCTUnwrap(helper.malayalamColumnFor(x: left + (right - left) * 0.1, line: row))
                    XCTAssertEqual(hit.intValue, 18, "text hits must use the same projection as drawing")
                } else {
                    XCTAssertNil(helper.malayalamLayout(atLine: row), "mode off keeps the ordinary renderer")
                }
                XCTAssertEqual(text.selection.selectedIndexes(onAbsoluteLine: absolute), columns)
                if !columns.isEmpty {
                    XCTAssertEqual(text.selectedText, columns.contains(18) ? "Z" : String(repeating: "മ", count: 18))
                }
                drawNotification(text)
                XCTAssertEqual(footer.columnCount, enabled ? Int(session.screen.width()) : 0)
                XCTAssertEqual(footer.selectedColumns, enabled ? columns : IndexSet())
                XCTAssertLessThanOrEqual(footer.frame.maxY, view.scrollview.frame.minY)
                XCTAssertEqual(try XCTUnwrap(session.screen.screenCharArray(forLine: row)).stringValue, original)
                XCTAssertTrue(session.writes.isEmpty, "footer pan never writes client input")
            }
        }
        func prefixes(_ prefix: [Int], depth: Int) throws {
            try check(prefix)
            if depth > 0 { for event in 0..<8 { try prefixes(prefix + [event], depth: depth - 1) } }
        }
        try prefixes([], depth: 2)
        try check([0, 3, 3]) // Re-enabling the mode must not resurrect footer inspection.
    }

    // Parser-owned columns, including empty wide-cell aliases; omit only trailing grid padding.
    private func hindiSourceCells(_ row: ScreenCharArray) -> [String] {
        let end = (0..<Int(row.length)).reversed().first { column in
            let cell = row.line[column]
            return cell.complexChar != 0 || cell.code != 0
        }.map { $0 + 1 } ?? 0
        return (0..<end).map { column in
            let cell = row.line[column]
            if ScreenCharIsDWC_RIGHT(cell) || ScreenCharIsDWL_SPACER(cell) { return "" }
            if cell.complexChar == 0 && cell.code == 0 { return " " }
            return ScreenCharToStr(row.line.advanced(by: column)) ?? ""
        }
    }

    // Lab-only: bypass admission, but take cell ownership from the real terminal parser.
    private func hindiLayout(_ source: String) throws -> (layout: iTermMalayalamRowLayout, cells: [String]) {
        let (session, _, _, _) = try fixture(initialText: source)
        let row = try XCTUnwrap(session.screen.screenCharArray(forLine: session.screen.numberOfScrollbackLines()))
        let cells = hindiSourceCells(row)
        XCTAssertEqual(Array(cells.joined().utf8), Array(source.utf8))
        let font = try XCTUnwrap(NSFont(name: "DevanagariSangamMN", size: 20))
        let text = NSMutableAttributedString()
        var boundaries: [NSNumber] = [0]
        for cell in cells {
            text.append(NSAttributedString(string: cell, attributes: [.font: font]))
            boundaries.append(NSNumber(value: text.length))
        }
        return (try XCTUnwrap(iTermMalayalamRowLayout(attributedString: text,
            cellUTF16Boundaries: boundaries)), cells)
    }

    func testHindiSourceCellsAndProductionAdmission() throws {
        let conjunct = "क्ष"
        XCTAssertEqual(conjunct.unicodeScalars.map { $0.value }, [0x0915, 0x094D, 0x0937],
                       "conjunct is KA + VIRAMA + SSA")
        let cases: [(String, String, Int)] = [
            ("prebase-i", "कि", 2), ("conjunct", conjunct, 2), ("reph", "कर्म", 3),
            ("spacing-marks", "काँ", 2), ("mixed-emoji", "abc 123 कि 🙂", 12),
        ]
        for (label, source, knownCells) in cases {
            let (session, _, text, _) = try fixture(initialText: source)
            let rowIndex = session.screen.numberOfScrollbackLines()
            let row = try XCTUnwrap(session.screen.screenCharArray(forLine: rowIndex))
            let cells = hindiSourceCells(row)
            let bytesBefore = cells.map { Array($0.utf8) }
            XCTAssertEqual(cells.filter { !$0.isEmpty }.count, knownCells, label)
            XCTAssertEqual(Array(cells.joined().utf8), Array(source.utf8), label)
            let cursor = (session.screen.cursorX(), session.screen.cursorY())
            XCTAssertEqual(cursor.0, Int32(cells.count + 1), "cursor counts aliases too")

            let helper = try XCTUnwrap(text.drawingHelper)
            XCTAssertNil(helper.malayalamLayout(atLine: rowIndex), "Hindi admission stays disabled")
            XCTAssertNil(helper.malayalamDisplayMap)
            XCTAssertTrue(session.writes.isEmpty)
            XCTAssertEqual(hindiSourceCells(row).map { Array($0.utf8) }, bytesBefore, label)
            XCTAssertEqual(session.screen.cursorX(), cursor.0)
            XCTAssertEqual(session.screen.cursorY(), cursor.1)
        }
    }

    func testHindiLayoutRepresentsRealSourceCells() throws {
        let source = "abc 123 कि 🙂 कर्म"
        XCTAssertEqual(source.unicodeScalars.map { $0.value },
                       [0x61, 0x62, 0x63, 0x20, 0x31, 0x32, 0x33, 0x20, 0x0915, 0x093F, 0x20,
                        0x1F642, 0x20, 0x0915, 0x0930, 0x094D, 0x092E])
        let (layout, cells) = try hindiLayout(source)
        XCTAssertTrue(cells.contains(""), "emoji must exercise a wide-cell alias")
        // Expected spans come from parser strings, never from returned selection ranges.
        var boundaries = [0]
        for cell in cells { boundaries.append(boundaries.last! + cell.utf16.count) }
        XCTAssertEqual(boundaries.last, source.utf16.count)
        XCTAssertEqual(layout.cellUTF16Boundaries.map { $0.intValue }, boundaries)
        XCTAssertEqual(Array(layout.attributedString.string.utf8), Array(source.utf8))
        XCTAssertEqual(layout.naturalWidth, CTLineGetTypographicBounds(layout.line, nil, nil, nil), accuracy: 0.001)
        var kinds: [iTermMalayalamCaretKind: Int] = [:]
        for column in cells.indices {
            let projection = try XCTUnwrap(layout.projection(atColumn: column))
            XCTAssertEqual(projection.logicalColumn, column)
            XCTAssertEqual(projection.utf16Index, boundaries[column])
            kinds[projection.kind, default: 0] += 1
            let columns = NSRange(location: column, length: 1)
            let selection = try XCTUnwrap(layout.selection(forColumns: columns))
            XCTAssertEqual(selection.utf16Range, NSRange(location: boundaries[column], length: cells[column].utf16.count))
            XCTAssertEqual(Array(selection.sourceText.utf8), Array(cells[column].utf8))
            XCTAssertEqual(selection.logicalColumns, columns)
        }
        XCTAssertEqual(kinds.values.reduce(0, +), cells.count)
        let whole = try XCTUnwrap(layout.selection(forColumns: NSRange(location: 0, length: cells.count)))
        XCTAssertEqual(whole.sourceText, source)
        let edges = layout.nativeEdges.map { $0.utf16Index }
        XCTAssertEqual(edges, edges.sorted())
        XCTAssertFalse(edges.isEmpty)
    }

    // A native caret span can contain several Swift graphemes without merging terminal cells.
    func testHindiRephNativeSpanIsRedCase() throws {
        let source = "कर्म"
        XCTAssertEqual(source.unicodeScalars.map { $0.value }, [0x0915, 0x0930, 0x094D, 0x092E])
        let (layout, cells) = try hindiLayout(source)
        XCTAssertEqual(cells, ["क", "र्", "म"])
        let leading = layout.nativeEdges.filter { $0.leading && $0.utf16Index == 0 }
        let trailing = layout.nativeEdges.filter { !$0.leading && $0.utf16Index == 3 }
        XCTAssertEqual(leading.count, 1)
        XCTAssertEqual(trailing.count, 1)
        let anchor = try XCTUnwrap(leading.first)
        XCTAssertEqual(anchor.x, 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(trailing.first).x, 26.806640625, accuracy: 0.001)
        XCTAssertFalse(layout.nativeEdges.contains { $0.leading && [1, 3].contains($0.utf16Index) })

        let start = try XCTUnwrap(layout.projection(atColumn: 0))
        XCTAssertEqual(start.kind, .nativeEdge)
        XCTAssertEqual(start.anchorUTF16Index, 0)
        for column in 1...2 {
            let projection = try XCTUnwrap(layout.projection(atColumn: column))
            XCTAssertEqual(projection.kind, .provisionalClusterStart)
            XCTAssertEqual(projection.anchorUTF16Index, 0)
            let edge = try XCTUnwrap(projection.nativeEdge)
            XCTAssertEqual(edge.x, anchor.x, accuracy: 0.001)
            XCTAssertEqual(edge.utf16Index, 0)
            XCTAssertEqual(edge.leading, anchor.leading)
            XCTAssertTrue(edge === anchor, "interiors share the real anchor, not an invented stop")
        }
        let end = try XCTUnwrap(layout.projection(atColumn: 3))
        XCTAssertEqual(end.kind, .nativeEdge)
        XCTAssertEqual(end.anchorUTF16Index, 4)
        XCTAssertEqual(end.utf16Index, 4, "row endpoint is past the last character")

        for first in cells.indices {
            for length in 1...(cells.count - first) {
                let columns = NSRange(location: first, length: length)
                let selection = try XCTUnwrap(layout.selection(forColumns: columns))
                let expected = cells[first..<(first + length)].joined()
                let offset = cells.prefix(first).joined().utf16.count
                XCTAssertEqual(selection.utf16Range, NSRange(location: offset, length: expected.utf16.count))
                XCTAssertEqual(Array(selection.sourceText.utf8), Array(expected.utf8))
                XCTAssertEqual(selection.logicalColumns, columns)
                XCTAssertEqual(selection.startsInsideCluster, first > 0)
                XCTAssertEqual(selection.endsInsideCluster, first + length < cells.count)
            }
        }
        let empty = try XCTUnwrap(layout.selection(forColumns: NSRange(location: 0, length: 0)))
        XCTAssertEqual(empty.sourceText, "")
        XCTAssertEqual(empty.logicalColumns, NSRange(location: 0, length: 0))
    }

    func testHindiRephFilledSelectionSpansNativeCluster() throws {
        let (layout, cells) = try hindiLayout("कर्म")
        XCTAssertEqual(cells, ["क", "र्", "म"])
        for columns in [IndexSet(integer: 0), IndexSet(integer: 1), IndexSet(integer: 2),
                        IndexSet(integersIn: 0..<2), IndexSet()] {
            XCTAssertEqual(layout.wholeSelectedColumns(columns), IndexSet(),
                           "partial native spans are outline-only, never expanded filled text")
        }
        let all = IndexSet(integersIn: 0..<3)
        XCTAssertEqual(layout.wholeSelectedColumns(all), all)
    }

    func testHindiRephDisplayEnclosureAndHitTest() throws {
        let (layout, cells) = try hindiLayout("कर्म")
        XCTAssertEqual(cells, ["क", "र्", "म"])
        let nativeSpan = NSRange(location: 0, length: 4)
        for first in cells.indices {
            for length in 1...(cells.count - first) {
                let columns = NSRange(location: first, length: length)
                let selection = try XCTUnwrap(layout.selection(forColumns: columns))
                let expected = cells[first..<(first + length)].joined()
                let sourceRange = NSRange(location: cells.prefix(first).joined().utf16.count,
                                          length: expected.utf16.count)
                XCTAssertEqual(selection.utf16Range, sourceRange)
                XCTAssertEqual(layout.displayEnclosure(forUTF16Range: sourceRange), nativeSpan)
                XCTAssertEqual(Array(selection.sourceText.utf8), Array(expected.utf8))
                XCTAssertEqual(selection.logicalColumns, columns)
            }
        }
        for index in [0, 4] {
            let empty = NSRange(location: index, length: 0)
            XCTAssertEqual(layout.displayEnclosure(forUTF16Range: empty), empty)
        }
        let hitXs: [CGFloat] = [-1, 0, 1, 5, 13, 26.806640625, 27]
        for x in hitXs {
            let hit = try XCTUnwrap(layout.hitTest(nativeX: x))
            XCTAssertTrue([0, 4].contains(hit.utf16Index), "only the outer source boundaries are native stops")
            XCTAssertTrue(layout.nativeEdges.contains { $0 === hit.nativeEdge })
            XCTAssertFalse([1, 2].contains(hit.nativeEdge.utf16Index))
        }
    }

    func testHindiRephGeometryEquivalence() throws {
        let (plain, cells) = try hindiLayout("कर्म x")
        XCTAssertEqual(cells, ["क", "र्", "म", " ", "x"])
        let text = NSMutableAttributedString(attributedString: plain.attributedString)
        let whole = NSRange(location: 0, length: text.length)
        // Recolor a whole native span, leaving adjacent text to exercise a real run split.
        text.addAttribute(.foregroundColor, value: NSColor.systemRed, range: NSRange(location: 0, length: 4))
        let colored = try XCTUnwrap(iTermMalayalamRowLayout(attributedString: text,
            cellUTF16Boundaries: plain.cellUTF16Boundaries))
        XCTAssertGreaterThan((CTLineGetGlyphRuns(colored.line) as NSArray).count,
                             (CTLineGetGlyphRuns(plain.line) as NSArray).count)
        XCTAssertTrue(plain.hasEquivalentGeometry(to: colored))
        XCTAssertTrue(colored.hasEquivalentGeometry(to: plain), "equivalence is symmetric")

        text.removeAttribute(.foregroundColor, range: whole)
        text.addAttribute(.font, value: try XCTUnwrap(NSFont(name: "DevanagariSangamMN", size: 32)), range: whole)
        let bigger = try XCTUnwrap(iTermMalayalamRowLayout(attributedString: text,
            cellUTF16Boundaries: plain.cellUTF16Boundaries))
        XCTAssertFalse(plain.hasEquivalentGeometry(to: bigger))
    }

    func testHindiRephSpanSurvivesNarrowWrap() throws {
        let (layout, cells) = try hindiLayout("कर्म कर्म")
        XCTAssertEqual(cells, ["क", "र्", "म", " ", "क", "र्", "म"])
        let map = try XCTUnwrap(iTermMalayalamDisplayMap(rows: [NSNumber(value: 0): layout],
            rowCount: 1, columns: cells.count, width: 10))
        XCTAssertGreaterThan(map.fragments.count, 1, "narrow viewport must fragment the row")
        for fragment in map.fragments {
            XCTAssertFalse([1, 2, 5, 6].contains(fragment.firstColumn), "do not split either native span")
            XCTAssertFalse([1, 2, 5, 6].contains(fragment.endColumn), "do not split either native span")
        }
    }

    func testNaturalRowsDefaultOnAndPreserveParserCells() async throws {
        var declaredDefaults = [String: NSNumber]()
        iTermAdvancedSettingsModel.enumerateDictionaries { setting in
            if let identifier = setting?[kAdvancedSettingIdentifier] as? String,
               ["MalayalamNaturalRows", "HindiNaturalRows", "MalayalamVisualWrap", "MalayalamParagraphFlow",
                "NaturalRowsStandardColumns"].contains(identifier) {
                declaredDefaults[identifier] = setting?[kAdvancedSettingDefaultValue] as? NSNumber
            }
        }
        XCTAssertTrue(try XCTUnwrap(declaredDefaults["MalayalamNaturalRows"], "Malayalam needs a registered setting").boolValue)
        XCTAssertTrue(try XCTUnwrap(declaredDefaults["HindiNaturalRows"], "Hindi needs its own registered setting").boolValue)
        // Natural rows are wider than their cells: without visual wrapping a long row is cut at the window edge.
        XCTAssertTrue(try XCTUnwrap(declaredDefaults["MalayalamVisualWrap"], "visual wrapping needs a registered setting").boolValue)
        XCTAssertTrue(try XCTUnwrap(declaredDefaults["MalayalamParagraphFlow"], "paragraph flow needs a registered setting").boolValue)
        // Clients such as Claude Code place words by column: the terminal has to count columns as they do.
        XCTAssertTrue(try XCTUnwrap(declaredDefaults["NaturalRowsStandardColumns"], "column counting needs a registered setting").boolValue)
        let source = "कि क्ष कर्म काँ കേ"
        for malayalam in [false, true] {
            for hindi in [false, true] {
                let defaults = iTermUserDefaults.userDefaults()
                defaults.set(true, forKey: "MalayalamNaturalRows")
                iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                let (session, _, text, _) = try fixture(initialText: "")
                session.screen.performBlock(joinedThreads: { _, state, _ in
                    state.terminalEnabled = true
                    state.terminal?.encoding = String.Encoding.utf8.rawValue
                })
                defaults.set(malayalam, forKey: "MalayalamNaturalRows")
                defaults.set(hindi, forKey: "HindiNaturalRows")
                iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                let expected = (hindi ? ["कि", " ", "क्", "ष", " ", "क", "र्", "म", " ", "काँ"] :
                    ["क", "ि", " ", "क्", "ष", " ", "क", "र्", "म", " ", "क", "ाँ"]) +
                    [" "] + (malayalam ? ["കേ"] : ["ക", "േ"])
                // Each scalar boundary, including between a base and its spacing mark.
                for split in Array(source.unicodeScalars.indices) + [source.endIndex] {
                    for chunk in ["\u{1b}[H\u{1b}[2K" + String(source[..<split]), String(source[split...])] where !chunk.isEmpty {
                        let bytes = Array(chunk.utf8)
                        await feedBytes(bytes, to: session, expectingExecutedBytes: session.executedBytes + bytes.count)
                    }
                    let row = try XCTUnwrap(session.screen.screenCharArray(forLine: 0))
                    XCTAssertEqual(hindiSourceCells(row).map { Array($0.utf8) }, expected.map { Array($0.utf8) },
                                   "only enabled-script attached marks share the base cell")
                    XCTAssertEqual(session.screen.cursorX(), Int32(expected.count + 1))
                    XCTAssertEqual(session.screen.cursorY(), 1)
                    // With one switch off, that script's letters ride along like any other script's,
                    // so the enabled script on the same row is still drawn naturally.
                    XCTAssertEqual(text.drawingHelper.malayalamLayout(atLine: 0) != nil, hindi || malayalam,
                                   "the mixed row needs one script switch")
                }
                let standalone = Array("\u{1b}[H\u{1b}[2Kि".utf8)
                await feedBytes(standalone, to: session, expectingExecutedBytes: session.executedBytes + standalone.count)
                XCTAssertEqual(hindiSourceCells(session.screen.screenCharArray(forLine: 0)), hindi ? [" ि"] : ["ि"],
                               "a standalone mark owns one cell; enabled marks use the existing synthetic base")
                XCTAssertEqual(session.screen.cursorX(), 2)
                let otherScript = Array("\u{1b}[H\u{1b}[2Kকা".utf8)
                await feedBytes(otherScript, to: session, expectingExecutedBytes: session.executedBytes + otherScript.count)
                XCTAssertEqual(hindiSourceCells(session.screen.screenCharArray(forLine: 0)), ["ক", "া"],
                               "other scripts retain their existing cell policy")
                XCTAssertTrue(session.writes.isEmpty)
            }
        }
    }

    func testStandardColumnsGiveEachSpacingVowelSignItsOwnColumn() async throws {
        // A client such as Claude Code jumps to the column where it counted the next word to start, with one
        // column for each spacing vowel sign. Counting fewer here leaves a gap after every such word.
        let defaults = iTermUserDefaults.userDefaults()
        defaults.set(true, forKey: "HindiNaturalRows")
        for standard in [false, true] {
            defaults.set(standard, forKey: "NaturalRowsStandardColumns")
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
            let (session, _, text, _) = try fixture(initialText: "")
            session.screen.performBlock(joinedThreads: { _, state, _ in
                state.terminalEnabled = true
                state.terminal?.encoding = String.Encoding.utf8.rawValue
            })
            for (word, standardCells, sharedCells) in [("കൊതി", ["ക", "ൊ", "ത", "ി"], ["കൊ", "തി"]),
                                                       ("का", ["क", "ा"], ["का"])] {
                let bytes = Array(("\u{1b}[H\u{1b}[2K" + word).utf8)
                await feedBytes(bytes, to: session, expectingExecutedBytes: session.executedBytes + bytes.count)
                let expected = standard ? standardCells : sharedCells
                XCTAssertEqual(hindiSourceCells(session.screen.screenCharArray(forLine: 0)), expected,
                               "standard=\(standard) \(word)")
                XCTAssertEqual(session.screen.cursorX(), Int32(expected.count + 1), "standard=\(standard) \(word)")
                XCTAssertNotNil(text.drawingHelper.malayalamLayout(atLine: 0),
                                "the row is still drawn naturally, standard=\(standard) \(word)")
            }
            // The client's own layout: a word, then a jump to the column it counted for the next word.
            let line = Array("\u{1b}[H\u{1b}[2Kകൊതി\u{1b}[6Gകി".utf8)
            await feedBytes(line, to: session, expectingExecutedBytes: session.executedBytes + line.count)
            let cells = (0..<8).map { session.screen.screenCharArray(forLine: 0).line[$0] }
            let blanksBetween = cells.prefix(5).filter { $0.complexChar == 0 && ($0.code == 0 || $0.code == 32) }.count
            XCTAssertEqual(blanksBetween, standard ? 1 : 3, "blank cells before the second word, standard=\(standard)")
        }
    }

    func testRowWithHyperlinkIsDrawnNaturallyAndTheLinkStaysClickable() async throws {
        // Claude Code writes a web address as an OSC 8 hyperlink. A row holding one used to fall back to the
        // grid renderer, which drew its Malayalam cell by cell.
        let (session, _, text, _) = try fixture(initialText: "")
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.terminal?.encoding = String.Encoding.utf8.rawValue
        })
        let link = "\u{1b}]8;;https://example.com/\u{1b}\\link\u{1b}]8;;\u{1b}\\"
        let underlineKey = NSAttributedString.Key("iTermMalayalamUnderlineAttribute")
        let linkKey = NSAttributedString.Key("iTermMalayalamLinkUnderlineAttribute")
        for (name, body, dashed) in [("link", "മലയാളം " + link + " കവതലമ", true),
                                     ("link with its own underline", "മലയാളം \u{1b}[4m" + link + "\u{1b}[24m കവതലമ", false)] {
            let bytes = Array(("\u{1b}[H\u{1b}[2K" + body).utf8)
            await feedBytes(bytes, to: session, expectingExecutedBytes: session.executedBytes + bytes.count)
            _ = text.refresh()
            let helper = try XCTUnwrap(text.drawingHelper)
            let layout = try XCTUnwrap(helper.malayalamLayout(atLine: 0),
                                       "\(name): refused, reason \(helper.malayalamLastRefusalReason ?? "none")")
            let string = layout.attributedString
            let linkRange = (string.string as NSString).range(of: "link")
            XCTAssertEqual(linkRange.length, 4, name)
            for index in 0..<string.length {
                let attributes = string.attributes(at: index, effectiveRange: nil)
                let inLink = NSLocationInRange(index, linkRange)
                XCTAssertEqual((attributes[underlineKey] as? NSNumber)?.boolValue ?? false, inLink,
                               "\(name): underline at \(index)")
                XCTAssertEqual((attributes[linkKey] as? NSNumber)?.boolValue ?? false, inLink && dashed,
                               "\(name): dashed link underline at \(index)")
            }
            // A click anywhere on the row lands on a cell; every link cell can be reached and only those open the link.
            let cells = session.screen.screenCharArray(forLine: 0)
            let linkLetters = Set("link".unicodeScalars.map { UInt32($0.value) })
            let linkColumns = Set((0..<Int(session.screen.width())).filter { column in
                cells.line[column].complexChar == 0 && linkLetters.contains(UInt32(cells.line[column].code))
            })
            XCTAssertEqual(linkColumns.count, 4, name)
            let extractor = iTermTextExtractor(dataSource: session.screen)
            let y = text.point(for: VT100GridCoordMake(0, 0)).y + text.lineHeight * 0.5
            var reached = Set<Int>()
            var x = CGFloat(iTermPreferences.sideMargins()) + 0.5
            while x < text.frame.width {
                let hit = text.coord(for: NSPoint(x: x, y: y), allowRightMarginOverflow: false)
                let url = extractor.urlOfHypertextLink(at: hit, urlId: nil, target: nil)
                if linkColumns.contains(Int(hit.x)) {
                    reached.insert(Int(hit.x))
                    XCTAssertEqual(url?.absoluteString, "https://example.com/", "\(name): click at x=\(x)")
                } else {
                    XCTAssertNil(url, "\(name): click at x=\(x) lands on column \(hit.x), outside the link")
                }
                x += 1
            }
            XCTAssertEqual(reached, linkColumns, "\(name): every link cell can be clicked")
        }
    }

    func testHindiNaturalRowsModeTransitionsInvalidateAdmission() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["MalayalamVisualWrap", "MalayalamParagraphFlow"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        defaults.set(true, forKey: keys[0])
        defaults.set(true, forKey: keys[1])
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let (session, _, text, _) = try fixture(initialText: "")
        feed("\u{1b}[?1049hകേ\r\nकि क्ष कर्म काँ\r\nകേ कि", to: session)
        let originals = (0..<3).map { session.screen.screenCharArray(forLine: Int32($0)).data }
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        // Scripts on each row: Malayalam, Hindi, both. One enabled script on a row admits it.
        let rowScripts = [1, 2, 3]
        let helper = try XCTUnwrap(text.drawingHelper)

        // Every pair of setting events, including repeat, disable and re-enable, with unchanged rows.
        for first in 0..<4 {
            for second in 0..<4 {
                for mode in [0, first, second] {
                    defaults.set(mode & 1 != 0, forKey: "MalayalamNaturalRows")
                    defaults.set(mode & 2 != 0, forKey: "HindiNaturalRows")
                    iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                    // Hit the warmed row entry before setup/refresh can hide stale admission.
                    for (row, scripts) in rowScripts.enumerated() {
                        XCTAssertEqual(helper.malayalamLayout(atLine: Int32(row)) != nil, mode & scripts != 0,
                                       "direct cached entry, mode \(mode), row \(row)")
                    }
                    _ = text.refresh()
                    XCTAssertEqual(helper.malayalamDisplayMap != nil, mode != 0)
                    for (row, scripts) in rowScripts.enumerated() {
                        let expected = mode & scripts != 0
                        XCTAssertEqual(helper.malayalamLayout(atLine: Int32(row)) != nil, expected,
                                       "mode \(mode), row \(row), events \([first, second])")
                        if let map = helper.malayalamDisplayMap {
                            XCTAssertEqual(map.sourceLayout(forRow: row) != nil, expected)
                        }
                        XCTAssertEqual(session.screen.screenCharArray(forLine: Int32(row)).data, originals[row])
                    }
                    let prepared = helper.malayalamRowLayoutPreparationCount
                    _ = text.refresh()
                    XCTAssertEqual(helper.malayalamRowLayoutPreparationCount, prepared,
                                   "unchanged mode and rows retain the unselected cache fast path")
                    XCTAssertEqual(session.screen.cursorX(), cursor.0)
                    XCTAssertEqual(session.screen.cursorY(), cursor.1)
                    XCTAssertTrue(session.writes.isEmpty)
                }
            }
        }
    }

    func testHindiNaturalRowsOptInUsesIntegratedWrapAndCopy() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings: [String: Any] = ["MalayalamVisualWrap": true, "MalayalamParagraphFlow": false,
            "CopySelection": false, "CopyLastNewline": false, "TrimWhitespaceOnCopy": false]
        let saved = Dictionary(uniqueKeysWithValues: settings.keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            for key in settings.keys {
                if let value = saved[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let (session, view, text, _) = try fixture(initialText: "")
        for (key, value) in settings { defaults.set(value, forKey: key) }
        defaults.set(false, forKey: "MalayalamNaturalRows")
        defaults.set(true, forKey: "HindiNaturalRows")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        session.setSize(VT100GridSizeMake(110, 6))
        let source = "कि क्ष कर्म काँ 🙂 " + String(repeating: "कर्म ", count: 12)
        feed("\u{1b}[?1049h" + source, to: session)
        let original = try XCTUnwrap(session.screen.screenCharArray(forLine: 0))
        let cells = original.data
        let endColumn = session.screen.cursorX() - 1
        XCTAssertEqual(session.screen.cursorY(), 1, "fixture must fit one logical source row")
        XCTAssertEqual(Array(hindiSourceCells(original).joined().utf8), Array(source.utf8))
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        view.setFrameSize(NSSize(width: 260, height: view.compactFrame().height))
        _ = text.refresh()

        // This must come through real admission and map construction, not the direct-layout lab helper.
        let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap, "Hindi-only mode must build the map")
        let layout = try XCTUnwrap(map.sourceLayout(forRow: 0), "Hindi-only mode must admit the real row")
        XCTAssertEqual(Array(layout.attributedString.string.utf8), Array(source.utf8))
        XCTAssertGreaterThan(map.fragments(forSourceRow: 0).count, 1, "natural text must really wrap")
        let utf16 = source as NSString
        for token in ["कि", "क्ष", "कर्म", "काँ", "🙂"] {
            let tokenRange = utf16.range(of: token)
            for piece in map.fragments(forSourceRow: 0) {
                let overlap = NSIntersectionRange(tokenRange, piece.sourceRange)
                XCTAssertTrue(overlap.length == 0 || overlap == tokenRange, "wrap must not split \(token)")
            }
        }
        let absolute = session.screen.totalScrollbackOverflow()
        text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
            VT100GridAbsCoordRangeMake(0, absolute, endColumn, absolute), 0, 0), mode: .kiTermSelectionModeCharacter)
        XCTAssertEqual(Array(try XCTUnwrap(text.selectedText).utf8), Array(source.utf8))
        text.selection.clear()
        XCTAssertEqual(session.screen.screenCharArray(forLine: 0).data, cells)
        XCTAssertEqual(session.screen.cursorX(), cursor.0)
        XCTAssertEqual(session.screen.cursorY(), cursor.1)
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testHindiOffscreenMapTransferAndGetterModeFence() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["MalayalamVisualWrap", "MalayalamParagraphFlow"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let (session, view, text, _) = try fixture(initialText: "")
        defaults.set(true, forKey: keys[0]); defaults.set(false, forKey: keys[1])
        defaults.set(false, forKey: "MalayalamNaturalRows")
        defaults.set(true, forKey: "HindiNaturalRows")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        feed("\u{1b}[?1049h" + String(repeating: "कर्म ", count: 8), to: session)
        view.setFrameSize(NSSize(width: 260, height: view.compactFrame().height))
        _ = text.refresh()
        let helper = try XCTUnwrap(text.drawingHelper)
        let map = try XCTUnwrap(helper.malayalamDisplayMap)
        XCTAssertGreaterThan(map.fragments(forSourceRow: 0).count, 1)
        let prepared = helper.malayalamRowLayoutPreparationCount
        let built = helper.malayalamRowLayoutBuildCount
        let cold = try XCTUnwrap(text.perform(NSSelectorFromString("newDrawingHelperForOffscreenRendering"))?
            .takeRetainedValue() as? iTermTextDrawingHelper)
        XCTAssertTrue(cold.malayalamDisplayMap === map, "fresh helper inherits current geometry")
        let frame = NSRect(x: 0, y: 0, width: text.frame.width,
                           height: CGFloat(map.firstDisplayRow(forSourceRow: 1)) * text.lineHeight)
        cold.configureForOffscreenRendering(withFrame: frame, visibleRect: frame,
                                           renderedRows: NSRange(location: 0, length: 1))
        XCTAssertTrue(cold.malayalamDisplayMap === map, "setup must not erase a valid transferred map")
        let image = try XCTUnwrap(text.renderLines(toImage: NSRange(location: 0, length: 1)))
        XCTAssertEqual(image.size.height, frame.height)
        _ = text.refresh()
        XCTAssertTrue(helper.malayalamDisplayMap === map)
        XCTAssertEqual(helper.malayalamRowLayoutPreparationCount, prepared)
        XCTAssertEqual(helper.malayalamRowLayoutBuildCount, built)

        defaults.set(false, forKey: "HindiNaturalRows")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        // These getters are the first cache access after the mode change, before row lookup or setup.
        XCTAssertNil(helper.malayalamDisplayMap)
        XCTAssertNil(cold.malayalamDisplayMap)
        _ = text.refresh()
        XCTAssertNil(helper.malayalamLayout(atLine: 0))
        defaults.set(true, forKey: "HindiNaturalRows")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        XCTAssertNil(helper.malayalamDisplayMap)
        _ = text.refresh()
        XCTAssertNotNil(try XCTUnwrap(helper.malayalamDisplayMap).sourceLayout(forRow: 0))
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testHindiProseTableSelectionPaintAndFallbackFonts() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings = ["MalayalamVisualWrap": true, "MalayalamParagraphFlow": true,
                        "CopySelection": false, "CopyLastNewline": false, "TrimWhitespaceOnCopy": false]
        let saved = Dictionary(uniqueKeysWithValues: settings.keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            for key in settings.keys {
                if let value = saved[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let suppliedOutput = ProcessInfo.processInfo.environment["ITERM2_HINDI_REPLAY_OUT"]
        let output = suppliedOutput.map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("iterm2-hindi-replay-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        defer {
            if suppliedOutput == nil { try? FileManager.default.removeItem(at: output) }
        }
        let (session, view, text, _) = try fixture(initialText: "")
        for (key, value) in settings { defaults.set(value, forKey: key) }
        defaults.set(false, forKey: "MalayalamNaturalRows"); defaults.set(true, forKey: "HindiNaturalRows")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        var profile = try XCTUnwrap(session.profile)
        profile[KEY_USE_SELECTED_TEXT_COLOR] = true
        profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = false
        session.profile = profile
        session.setPreferencesFromAddressBookEntry(profile)
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.mutateColorMap { colors in
                colors.setColor(.white, forKey: Int32(kColorMapForeground))
                colors.setColor(.black, forKey: Int32(kColorMapBackground))
                colors.setColor(.blue, forKey: Int32(kColorMapSelection))
                colors.setColor(.red, forKey: Int32(kColorMapSelectedText))
                colors.minimumContrast = 0
            }
        })
        session.sync()
        session.setSize(VT100GridSizeMake(40, 8))
        let rows = ["  कर्म करते रहना ही जीवन की सही दिशा है। यह सच है", "  कर्म से सीखो और आगे बढ़ो।", "",
                    "  ┌" + String(repeating: "─", count: 18) + "┬──────┐",
                    "  │ कर्म" + String(repeating: " ", count: 14) + "│ 42   │",
                    "  └" + String(repeating: "─", count: 18) + "┴──────┘"]
        feed("\u{1b}[?1049h" + rows.joined(separator: "\r\n"), to: session)
        XCTAssertEqual(hindiSourceCells(session.screen.screenCharArray(forLine: 0)).count, 38,
                       "next three-cell word cannot fit in the remaining two columns")
        let original = rows.indices.map { session.screen.screenCharArray(forLine: Int32($0)).data }
        let cursor = (session.screen.cursorX(), session.screen.cursorY())
        let helper = try XCTUnwrap(text.drawingHelper)
        var fonts = Set<String>()
        func paint(_ row: Int32, _ name: String) throws -> Data {
            let bitmap = try renderedBitmap(text, row: row, includeSelection: true, name: name)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: output.appendingPathComponent(name + ".png"))
            return png
        }
        for width: CGFloat in [260, 800] {
            view.setFrameSize(NSSize(width: width, height: view.compactFrame().height))
            _ = text.refresh()
            let image = try XCTUnwrap(text.renderImage(withLines: NSRange(location: 0, length: rows.count),
                includeMargins: false, backgroundColor: .black, showCursor: false, includeSelection: true))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: output.appendingPathComponent("hindi-\(Int(width))-overview.png"))
            let map = try XCTUnwrap(helper.malayalamDisplayMap)
            let paragraph = try XCTUnwrap(map.fragments(forSourceRow: 0).first?.paragraph)
            XCTAssertEqual(paragraph.rows.first?.usedColumns, 38)
            XCTAssertEqual(paragraph.rows.count, 2, "the hard-ended Hindi continuation must really join")
            XCTAssertTrue(map.fragments(forSourceRow: 1).first?.paragraph === paragraph)
            XCTAssertNotNil(map.tableRow(forSourceRow: 4), "boxed Hindi must use responsive table geometry")
            for (row, column) in [(0, 2), (4, 4)] {
                let before = try XCTUnwrap(helper.malayalamLayout(atLine: Int32(row)))
                for run in CTLineGetGlyphRuns(before.line) as! [CTRun] {
                    let attributes = CTRunGetAttributes(run) as NSDictionary
                    let font = try XCTUnwrap(attributes[kCTFontAttributeName]) as! CTFont
                    fonts.insert(CTFontCopyPostScriptName(font) as String)
                    var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
                    CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                    XCTAssertFalse(glyphs.contains(0), "actual fallback run must not contain missing glyphs")
                }
                let prefix = "hindi-\(Int(width))-row\(row)"
                let clean = try paint(Int32(row), prefix + "-clean")
                for partial in [true, false] {
                    let columns = NSRange(location: column + (partial ? 1 : 0), length: partial ? 1 : 3)
                    let absolute = session.screen.totalScrollbackOverflow() + Int64(row)
                    text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                        VT100GridAbsCoordRangeMake(Int32(columns.location), absolute, Int32(NSMaxRange(columns)), absolute),
                        0, 0), mode: .kiTermSelectionModeCharacter)
                    _ = text.refresh()
                    XCTAssertEqual(text.selectedText, partial ? "र्" : "कर्म", "copy keeps exact parser cells")
                    let selected = try XCTUnwrap(helper.malayalamLayout(atLine: Int32(row)))
                    XCTAssertTrue(selected.hasEquivalentGeometry(to: before))
                    XCTAssertEqual(selected.wholeSelectedColumns(IndexSet(integersIn: columns.location..<NSMaxRange(columns))),
                                   partial ? IndexSet() : IndexSet(integersIn: columns.location..<NSMaxRange(columns)))
                    var outline: ObjCBool = false
                    let rects = try XCTUnwrap(helper.malayalamSelectionRects(columns, layout: selected,
                        line: Int32(row), partial: &outline))
                    XCTAssertEqual(outline.boolValue, partial)
                    XCTAssertFalse(rects.isEmpty)
                    XCTAssertTrue(rects.allSatisfy { $0.rectValue.width > 0 })
                    let start = selected.cellUTF16Boundaries[column].intValue
                    let color = try foregroundColor(selected, at: start)
                    XCTAssertEqual(color.redComponent, 1, accuracy: 0.001)
                    XCTAssertEqual(color.greenComponent, partial ? 1 : 0, accuracy: 0.001)
                    XCTAssertEqual(color.blueComponent, partial ? 1 : 0, accuracy: 0.001)
                    XCTAssertNotEqual(try paint(Int32(row), prefix + (partial ? "-partial" : "-whole")), clean)
                    text.selection.clear()
                    _ = text.refresh()
                    XCTAssertEqual(try paint(Int32(row), prefix + "-cleared"), clean)
                }
            }
            for row in rows.indices {
                XCTAssertEqual(session.screen.screenCharArray(forLine: Int32(row)).data, original[row])
                XCTAssertEqual(hindiSourceCells(session.screen.screenCharArray(forLine: Int32(row))).joined(), rows[row])
            }
            XCTAssertEqual(session.screen.cursorX(), cursor.0); XCTAssertEqual(session.screen.cursorY(), cursor.1)
        }
        XCTAssertFalse(fonts.isEmpty)
        try (fonts.sorted().joined(separator: "\n") + "\n").write(to: output.appendingPathComponent("actual-run-fonts.txt"),
                                                               atomically: true, encoding: .utf8)
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testHindiPositionedClientWritesPreserveSourceAndCopy() async throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings: [String: Any] = ["HindiNaturalRows": true, "MalayalamNaturalRows": false,
            "MalayalamVisualWrap": true, "MalayalamParagraphFlow": false,
            "CopySelection": false, "CopyLastNewline": false, "TrimWhitespaceOnCopy": false]
        let saved = settings.keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in saved {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let (session, view, text, _) = try fixture(initialText: "")
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        var profile = try XCTUnwrap(session.profile)
        profile[KEY_NORMAL_FONT] = "Monaco 18"
        profile[KEY_NON_ASCII_FONT] = "NotoSansMalayalam-Regular 18"
        profile["ASCII Anti Aliased"] = false
        profile["Non-ASCII Anti Aliased"] = false
        session.profile = profile
        session.setPreferencesFromAddressBookEntry(profile)
        session.setSize(VT100GridSizeMake(173, 43))
        // Exact row payload captured from a real Claude reply; CSI G addresses logical columns.
        let payload = "हमारा\u{1b}[7Gभारत\u{1b}[11Gमहान\u{1b}[15Gहै।\u{1b}[18Gबारिश\u{1b}[22Gके\u{1b}[24Gबाद\u{1b}[27Gआशीर्वाद\u{1b}[33Gमिला,\u{1b}[38G  \u{1b}[37Gस्त्री\u{1b}[41Gऔर\u{1b}[44Gक्षत्रिय\u{1b}[50Gदोनों\u{1b}[53Gआए।"
        let expected = "  हमारा भारत महान है। बारिश के बाद आशीर्वाद मिला, स्त्री और क्षत्रिय दोनों आए।"
        feed("\u{1b}[?1049h\u{1b}[1;3H" + payload, to: session)
        let row = try XCTUnwrap(session.screen.screenCharArray(forLine: 0))
        XCTAssertEqual(Array(hindiSourceCells(row).joined().utf8), Array(expected.utf8))
        XCTAssertEqual(session.screen.cursorX(), 56)
        XCTAssertEqual(session.screen.cursorY(), 1)
        for width: CGFloat in [1600, 260] {
            view.setFrameSize(NSSize(width: width, height: 560))
            _ = text.refresh()
            let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            let layout = try XCTUnwrap(map.sourceLayout(forRow: 0))
            XCTAssertEqual(Array(layout.attributedString.string.utf8), Array(expected.utf8))
            if width == 260 { XCTAssertGreaterThan(map.fragments(forSourceRow: 0).count, 1) }
            for (first, end, copied) in [(3, 4, "मा"), (0, 55, expected)] {
                let absolute = session.screen.totalScrollbackOverflow()
                text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                    VT100GridAbsCoordRangeMake(Int32(first), absolute, Int32(end), absolute), 0, 0),
                    mode: .kiTermSelectionModeCharacter)
                _ = text.refresh()
                XCTAssertEqual(Array(try XCTUnwrap(text.selectedText).utf8), Array(copied.utf8))
                let selected = try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: 0))
                XCTAssertTrue(selected.hasEquivalentGeometry(to: layout))
                XCTAssertNotNil(text.renderImage(withLines: NSRange(location: 0, length: 1),
                    includeMargins: false, backgroundColor: .black, showCursor: false, includeSelection: true))
                text.selection.clear()
                _ = text.refresh()
            }
            XCTAssertEqual(session.screen.screenCharArray(forLine: 0).data, row.data)
            XCTAssertEqual(session.screen.cursorX(), 56)
            XCTAssertEqual(session.screen.cursorY(), 1)
        }
        // Literal rows cover every reported anthem/mixed line; the CSI-G row above exercises client positioning.
        defaults.set(true, forKey: "MalayalamNaturalRows")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let anthem = ["जन-गण-मन अधिनायक जय हे", "भारत-भाग्य-विधाता।", "पंजाब-सिंधु-गुजरात-मराठा",
            "द्राविड़-उत्कल-बंग", "विंध्य-हिमाचल-यमुना-गंगा", "उच्छल-जलधि-तरंग", "तव शुभ नामे जागे,",
            "तव शुभ आशिष मांगे,", "गाहे तव जय-गाथा।", "जन-गण-मंगलदायक जय हे",
            "हमारा भारत महान है। बारिश के बाद आशीर्वाद मिला, स्त्री और क्षत्रिय दोनों आए।",
            "ഇമ്മടെ കേരളം, हमारा भारत: രണ്ടും ഒരേ വരീല്.", "ഇനിമ്മള് പൊളിക്കും ട്ടാ, अब हम धमाल करेंगे।"]
        for line in anthem {
            let bytes = Array(("\u{1b}[H\u{1b}[2K" + line).utf8)
            await feedBytes(bytes, to: session, expectingExecutedBytes: session.executedBytes + bytes.count)
            _ = text.refresh()
            XCTAssertEqual(hindiSourceCells(session.screen.screenCharArray(forLine: 0)).joined(), line)
            let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap)
            XCTAssertEqual(try XCTUnwrap(map.sourceLayout(forRow: 0)).attributedString.string, line)
        }
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testHindiFontDefaultUsesNativeTraitsAndPreservesOtherScripts() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let key = "HindiNaturalRowsFont"
        let saved = defaults.object(forKey: key)
        defer {
            if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        defaults.removeObject(forKey: key)
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        var declared: String?
        iTermAdvancedSettingsModel.enumerateDictionaries { setting in
            if setting?[kAdvancedSettingIdentifier] as? String == key {
                declared = setting?[kAdvancedSettingDefaultValue] as? String
            }
        }
        XCTAssertEqual(declared, "DevanagariSangamMN")
        let (session, _, text, _) = try fixture(initialText: "")
        defaults.set(true, forKey: "HindiNaturalRows")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let source = "कि कर्म काँ A കേ"
        feed("\u{1b}[?1049h" + ["0", "1", "3", "1;3"].map {
            "\u{1b}[\($0)m" + source + "\u{1b}[0m"
        }.joined(separator: "\r\n"), to: session)
        _ = text.refresh()
        for row in 0..<4 {
            let layout = try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: Int32(row)))
            XCTAssertEqual(layout.attributedString.string, source)
            XCTAssertEqual(hindiSourceCells(session.screen.screenCharArray(forLine: Int32(row))).joined(), source)
            for run in CTLineGetGlyphRuns(layout.line) as! [CTRun] {
                let range = CTRunGetStringRange(run)
                let font = try XCTUnwrap((CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName]) as! CTFont
                let name = CTFontCopyPostScriptName(font) as String
                let runText = (source as NSString).substring(with: NSRange(location: range.location, length: range.length))
                if runText.unicodeScalars.contains(where: { (0x0900...0x097f).contains($0.value) }) {
                    XCTAssertTrue(name.hasPrefix("DevanagariSangamMN"), name)
                    XCTAssertEqual(CTFontGetSymbolicTraits(font).contains(.traitBold), row == 1 || row == 3)
                    XCTAssertEqual(layout.attributedString.attribute(NSAttributedString.Key("iTermFakeBoldAttribute"),
                        at: range.location, effectiveRange: nil) as? Bool, false, "native bold must not be struck twice")
                    if row >= 2 {
                        XCTAssertTrue(CTFontGetSymbolicTraits(font).contains(.traitItalic) ||
                                      abs(CTFontGetMatrix(font).c - 0.2) < 0.001)
                    }
                    var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
                    CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                    XCTAssertFalse(glyphs.contains(0), "Hindi must not lose glyphs")
                } else {
                    XCTAssertFalse(name.hasPrefix("DevanagariSangamMN"), "ASCII and Malayalam keep their provider")
                }
            }
        }
        // An explicitly italic face must not receive the synthetic shear a second time.
        let italic = try XCTUnwrap(NSFont(name: "Helvetica-Oblique", size: 20))
        defaults.set(italic.fontName, forKey: key)
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        for row in [2, 3] {
            let layout = try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: Int32(row)))
            let font = try XCTUnwrap(layout.attributedString.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            XCTAssertTrue(CTFontGetSymbolicTraits(font).contains(.traitItalic))
            XCTAssertEqual(CTFontGetMatrix(font).c, CTFontGetMatrix(italic).c, accuracy: 0.001)
        }
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testHindiFontChangesInvalidateWarmRowsAndMap() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["HindiNaturalRowsFont", "MalayalamVisualWrap", "MalayalamParagraphFlow"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let (session, _, text, _) = try fixture(initialText: "")
        defaults.set(true, forKey: "HindiNaturalRows")
        defaults.set(true, forKey: "MalayalamVisualWrap")
        defaults.set(false, forKey: "MalayalamParagraphFlow")
        defaults.set("", forKey: keys[0])
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        feed("\u{1b}[?1049hकि कर्म काँ", to: session)
        _ = text.refresh()
        let helper = try XCTUnwrap(text.drawingHelper)
        let original = session.screen.screenCharArray(forLine: 0).data
        let cursor = session.screen.cursorX()
        let automatic = try XCTUnwrap(helper.malayalamLayout(atLine: 0)).attributedString
        let names = ["", "DevanagariSangamMN", "NoSuchHindiFont-Regression"]
        var previous = ""
        for first in names {
            for second in names {
                for name in [first, second] {
                    defaults.set(name, forKey: keys[0])
                    iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                    if name != previous {
                        XCTAssertNil(helper.malayalamDisplayMap, "getter must fence stale font geometry before setup")
                    }
                    // Direct warm-row lookup must also observe the setting before refresh/setup.
                    let layout = try XCTUnwrap(helper.malayalamLayout(atLine: 0))
                    let font = try XCTUnwrap(layout.attributedString.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
                    if name == "DevanagariSangamMN" {
                        XCTAssertEqual(font.fontName, name)
                    } else {
                        XCTAssertEqual(layout.attributedString, automatic, "empty or missing font uses the original provider")
                    }
                    _ = text.refresh()
                    XCTAssertNotNil(helper.malayalamDisplayMap)
                    let count = helper.malayalamRowLayoutPreparationCount
                    _ = text.refresh()
                    XCTAssertEqual(helper.malayalamRowLayoutPreparationCount, count)
                    XCTAssertEqual(session.screen.screenCharArray(forLine: 0).data, original)
                    XCTAssertEqual(session.screen.cursorX(), cursor)
                    previous = name
                }
            }
        }
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testAccentedLatinKeepsReportedIndicRowsNatural() async throws {
        let defaults = iTermUserDefaults.userDefaults()
        let settings: [String: Any] = ["HindiNaturalRows": true, "MalayalamNaturalRows": true,
            "MalayalamVisualWrap": true, "MalayalamParagraphFlow": false,
            "CopySelection": false, "CopyLastNewline": false, "TrimWhitespaceOnCopy": false]
        let saved = settings.keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in saved {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let (session, view, text, _) = try fixture(initialText: "")
        for (key, value) in settings { defaults.set(value, forKey: key) }
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        var profile = try XCTUnwrap(session.profile)
        profile[KEY_NORMAL_FONT] = "Monaco 18"
        profile[KEY_NON_ASCII_FONT] = "NotoSansMalayalam-Regular 18"
        session.profile = profile
        session.setPreferencesFromAddressBookEntry(profile)
        session.setSize(VT100GridSizeMake(300, 43))
        let rows = [
            "മലയാളം (nāma), labels ṅ and ḥ on the library shelf.",
            "- The shelf label: the red card shows a sample title, and the green card lists its code: उत्पादः (nāma ḥ).",
            "- The display: beside the label कर्म, a red ः marks the sample card, and उत्पादः names another card. The final अः is printed on a separate red label.",
            "- The catalogue: each small card has a number and a colour. The printed title is कर्म, the next card reads उत्पादः, and the last one shows nāma with ṅ and ḥ beside a library shelf.",
            "- Green label: कर्म (nāma ṅa ḥ), three samples.",
            "कर्म (a\u{0304}\u{0301}), stacked Latin accents."
        ]
        feed("\u{1b}[?1049h", to: session)
        for (index, row) in rows.enumerated() {
            for source in [row, row.decomposedStringWithCanonicalMapping] {
                let bytes = Array(("\u{1b}[H\u{1b}[2K" + source).utf8)
                await feedBytes(bytes, to: session, expectingExecutedBytes: session.executedBytes + bytes.count)
                let original = try XCTUnwrap(session.screen.screenCharArray(forLine: 0))
                XCTAssertEqual(Array(hindiSourceCells(original).joined().utf8), Array(source.utf8))
                let end = session.screen.cursorX() - 1
                XCTAssertEqual(session.screen.cursorY(), 1)
                for width: CGFloat in [1800, 300] {
                    view.setFrameSize(NSSize(width: width, height: 700))
                    _ = text.refresh()
                    let map = try XCTUnwrap(text.drawingHelper.malayalamDisplayMap, "reported row \(index) needs natural admission")
                    let layout = try XCTUnwrap(map.sourceLayout(forRow: 0))
                    XCTAssertEqual(Array(layout.attributedString.string.utf8), Array(source.utf8))
                    if width == 300 { XCTAssertGreaterThan(map.fragments(forSourceRow: 0).count, 1) }
                    let absolute = session.screen.totalScrollbackOverflow()
                    text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
                        VT100GridAbsCoordRangeMake(0, absolute, end, absolute), 0, 0), mode: .kiTermSelectionModeCharacter)
                    _ = text.refresh()
                    XCTAssertEqual(Array(try XCTUnwrap(text.selectedText).utf8), Array(source.utf8))
                    XCTAssertTrue(try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: 0)).hasEquivalentGeometry(to: layout))
                    _ = try renderedBitmap(text, row: 0, includeSelection: true, name: "latin-row\(index)-\(Int(width))")
                    text.selection.clear()
                    XCTAssertEqual(session.screen.screenCharArray(forLine: 0).data, original.data)
                    XCTAssertEqual(session.screen.cursorX(), end + 1)
                }
            }
        }
        // Letters of other left-to-right scripts are admitted beside an enabled script; lone marks, invalid
        // selectors and Latin-only rows are not.
        for source in ["कर्म ά", "കേ а"] {
            let bytes = Array(("\u{1b}[H\u{1b}[2K" + source).utf8)
            await feedBytes(bytes, to: session, expectingExecutedBytes: session.executedBytes + bytes.count)
            XCTAssertNotNil(text.drawingHelper.malayalamLayout(atLine: 0), "admit another script's letters beside an enabled one: \(source)")
        }
        for source in ["कर्म \u{0301}", "कर्म a\u{fe0f}", "कर्म a\u{034f}", "nāmaḥ"] {
            let bytes = Array(("\u{1b}[H\u{1b}[2K" + source).utf8)
            await feedBytes(bytes, to: session, expectingExecutedBytes: session.executedBytes + bytes.count)
            XCTAssertNil(text.drawingHelper.malayalamLayout(atLine: 0), "do not admit lone marks, invalid selectors or Latin-only rows")
        }
        defaults.set(false, forKey: "HindiNaturalRows")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let disabled = Array("\u{1b}[H\u{1b}[2Kकर्म ā".utf8)
        await feedBytes(disabled, to: session, expectingExecutedBytes: session.executedBytes + disabled.count)
        XCTAssertNil(text.drawingHelper.malayalamLayout(atLine: 0), "Latin does not enable a disabled Indic script")
        XCTAssertTrue(session.writes.isEmpty)
    }

    func testHindiAndMalayalamVisargaSourceAndNaturalLayout() async throws {
        let defaults = iTermUserDefaults.userDefaults()
        let (session, _, text, _) = try fixture(initialText: "")
        defaults.set(true, forKey: "HindiNaturalRows")
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        session.setSize(VT100GridSizeMake(300, 43))
        feed("\u{1b}[?1049h", to: session)
        let cases: [(String, [String])] = [
            ("ः", ["ः"]), ("अः", ["अ", "ः"]), ("उत्पादः", ["उ", "त्", "पा", "द", "ः"]),
            ("ഃ", [" ഃ"]), ("അഃ", ["അഃ"]), ("ഉത്പാദഃ", ["ഉ", "ത്", "പാ", "ദഃ"]),
            ("x \u{1b}[31mः\u{1b}[0m y \u{1b}[34mअः\u{1b}[0m.", ["x", " ", "ः", " ", "y", " ", "अ", "ः", "."])
        ]
        for (wire, expectedCells) in cases {
            let bytes = Array(("\u{1b}[H\u{1b}[2K" + wire).utf8)
            await feedBytes(bytes, to: session, expectingExecutedBytes: session.executedBytes + bytes.count)
            let row = try XCTUnwrap(session.screen.screenCharArray(forLine: 0))
            XCTAssertEqual(hindiSourceCells(row), expectedCells)
            XCTAssertEqual(session.screen.cursorX(), Int32(expectedCells.count + 1))
            let layout = try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: 0))
            XCTAssertEqual(Array(layout.attributedString.string.utf8), Array(expectedCells.joined().utf8))
            _ = try renderedBitmap(text, row: 0, name: "visarga-\(expectedCells.joined())")
        }
        let source = "- The display: beside the label कर्म, a red ः marks the sample card, and उत्पादः names another card. The final अः is printed on a separate red label."
        let bytes = Array(("\u{1b}[H\u{1b}[2K" + source).utf8)
        await feedBytes(bytes, to: session, expectingExecutedBytes: session.executedBytes + bytes.count)
        XCTAssertEqual(Array(hindiSourceCells(session.screen.screenCharArray(forLine: 0)).joined().utf8), Array(source.utf8))
        let layout = try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: 0))
        XCTAssertEqual(Array(layout.attributedString.string.utf8), Array(source.utf8))
        _ = try renderedBitmap(text, row: 0, name: "reported-visarga-row3")
        // A shorter client repaint must erase the previous ASCII tail, not retain a cached row.
        let shorter = "ഉത്പാദഃ അക്ഷരം മാറും ഇനി."
        for (wire, expected) in [("\u{1b}[H\u{1b}[2K" + shorter + "s", shorter + "s"),
                                 ("\r" + shorter + "\u{1b}[K", shorter)] {
            let bytes = Array(wire.utf8)
            await feedBytes(bytes, to: session, expectingExecutedBytes: session.executedBytes + bytes.count)
            _ = text.refresh()
            XCTAssertEqual(hindiSourceCells(session.screen.screenCharArray(forLine: 0)).joined(), expected)
            XCTAssertEqual(try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: 0)).attributedString.string, expected)
        }
        let repainted = try renderedBitmap(text, row: 0, name: "visarga-shorter-repaint").representation(using: .png, properties: [:])
        let clean = Array(("\u{1b}[H\u{1b}[2K" + shorter).utf8)
        await feedBytes(clean, to: session, expectingExecutedBytes: session.executedBytes + clean.count)
        _ = text.refresh()
        XCTAssertEqual(try renderedBitmap(text, row: 0, name: "visarga-shorter-cold").representation(using: .png, properties: [:]), repainted)
        // Actual client CSI-G positions: final visarga must replace the old cell, not leave its glyph.
        let positioned = "\u{1b}[H\u{1b}[2K\u{1b}[47Gg\u{1b}[41Gfinal ः\u{1b}[49Gfalls\u{1b}[55Gaway,"
        feed(positioned, to: session)
        let expected = String(repeating: " ", count: 40) + "final ः falls away,"
        XCTAssertEqual(hindiSourceCells(session.screen.screenCharArray(forLine: 0)).joined(), expected)
        XCTAssertEqual(session.screen.cursorX(), 60)
        XCTAssertEqual(try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: 0)).attributedString.string, expected)
        let beforeSelection = try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: 0))
        let absolute = session.screen.totalScrollbackOverflow()
        text.selection.setSelectedLogicalRange(VT100GridAbsWindowedRangeMake(
            VT100GridAbsCoordRangeMake(46, absolute, 47, absolute), 0, 0), mode: .kiTermSelectionModeCharacter)
        _ = text.refresh()
        XCTAssertEqual(text.selectedText, "ः", "the independent visarga cell is copied without its preceding space")
        XCTAssertTrue(try XCTUnwrap(text.drawingHelper.malayalamLayout(atLine: 0)).hasEquivalentGeometry(to: beforeSelection))
        _ = try renderedBitmap(text, row: 0, includeSelection: true, name: "visarga-cell-selection")
        text.selection.clear()
        let mixed = "अः कि അഃ"
        for malayalam in [false, true] {
            for hindi in [false, true] {
                defaults.set(malayalam, forKey: "MalayalamNaturalRows")
                defaults.set(hindi, forKey: "HindiNaturalRows")
                iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
                let cells = ["अ", "ः", " "] + (hindi ? ["कि"] : ["क", "ि"]) +
                    [" "] + (malayalam ? ["അഃ"] : ["അ", "ഃ"])
                for split in Array(mixed.unicodeScalars.indices) + [mixed.endIndex] {
                    for chunk in ["\u{1b}[H\u{1b}[2K" + String(mixed[..<split]), String(mixed[split...])] where !chunk.isEmpty {
                        let bytes = Array(chunk.utf8)
                        await feedBytes(bytes, to: session, expectingExecutedBytes: session.executedBytes + bytes.count)
                    }
                    XCTAssertEqual(hindiSourceCells(session.screen.screenCharArray(forLine: 0)), cells)
                    XCTAssertEqual(session.screen.cursorX(), Int32(cells.count + 1))
                }
            }
        }
        XCTAssertTrue(session.writes.isEmpty)
    }

}
