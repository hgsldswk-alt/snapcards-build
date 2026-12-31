import XCTest
@testable import SnapCards

final class PhotoMaskTests: XCTestCase {
    private let page = CGSize(width: 300, height: 400)
    private func region(_ x: CGFloat) throws -> PhotoMask {
        try XCTUnwrap(PhotoMask(from: CGPoint(x: x, y: 40), to: CGPoint(x: x + 60, y: 80), in: page))
    }

    func testReverseDragClampsToImageAndSurvivesRotation() throws {
        let box = try XCTUnwrap(PhotoMask(from: CGPoint(x: 330, y: 300), to: CGPoint(x: 75, y: -12), in: page))
        let fitted = PhotoMask.fitted(page, in: CGSize(width: 900, height: 200))
        XCTAssertEqual(fitted, CGSize(width: 150, height: 200))
        XCTAssertEqual(box.frame(in: fitted), CGRect(x: 37.5, y: 0, width: 112.5, height: 150))
        XCTAssertNil(PhotoMask(from: .zero, to: CGPoint(x: 5, y: 80), in: page))
        XCTAssertNil(PhotoMask(from: .zero, to: CGPoint(x: 99, y: 80), in: .zero))
        XCTAssertNil(PhotoMask(from: .zero, to: CGPoint(x: CGFloat.nan, y: 60), in: page))
    }

    func testRevealsAreTemporaryAndUndoRestoresEachStep() throws {
        let a = try region(10), b = try region(120)
        var session = MaskSession([a, b])
        for action in [MaskSession.Action.toggle(a.id), .toggle(b.id), .toggle(a.id), .hideAll, .undo] {
            try session.perform(action) { _, _ in XCTFail("Reveal must not write") }
        }
        XCTAssertEqual(session.open, Set([b.id]))
        XCTAssertTrue(MaskSession(session.regions).open.isEmpty)
        try session.perform(.remove(b.id)) { updated, old in
            XCTAssertEqual(updated, [a]); XCTAssertEqual(old, [a, b])
        }
        XCTAssertTrue(session.open.isEmpty)
        try session.perform(.undo) { _, _ in }
        XCTAssertEqual(session.regions, [a, b])
        XCTAssertEqual(session.open, Set([b.id]))
    }

    func testFailedSaveAndFailedUndoAreAtomic() throws {
        let box = try region(20)
        var session = MaskSession()
        XCTAssertThrowsError(try session.perform(.add(box)) { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        XCTAssertFalse(session.canUndo)
        XCTAssertTrue(session.regions.isEmpty)
        try session.perform(.add(box)) { _, _ in }
        XCTAssertThrowsError(try session.perform(.undo) { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        XCTAssertTrue(session.canUndo)
        XCTAssertEqual(session.regions, [box])
        try session.perform(.undo) { _, _ in }
        XCTAssertTrue(session.regions.isEmpty)
    }

    func testReopenByPhotoIDRejectStaleWriterAndClear() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), other = UUID(), a = try region(10), b = try region(90)
        let vault = PhotoMaskVault(root: root)
        try vault.save([a, b], replacing: [], for: id)
        let reopened = PhotoMaskVault(root: root)
        XCTAssertEqual(try reopened.read(id), [a, b])
        XCTAssertTrue(try reopened.read(other).isEmpty)
        XCTAssertThrowsError(try vault.save([a], replacing: [], for: id))
        let data = try Data(contentsOf: root.appendingPathComponent(id.uuidString + ".json"))
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(Set(parsed[0].keys), Set(["id", "left", "right", "top", "bottom"]))
        try reopened.save([], replacing: [a, b], for: id)
        XCTAssertTrue(try vault.read(id).isEmpty)
    }

    func testCorruptSidecarDoesNotBecomeWritableEmptyHistory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = PhotoMaskVault(root: root), id = UUID(), box = try region(10)
        try vault.save([box], replacing: [], for: id)
        let url = root.appendingPathComponent(id.uuidString + ".json")
        let bad = try JSONEncoder().encode([box, box])
        try bad.write(to: url)
        XCTAssertThrowsError(try vault.read(id))
        XCTAssertThrowsError(try vault.save([], replacing: [], for: id))
        XCTAssertEqual(try Data(contentsOf: url), bad)
    }
}
