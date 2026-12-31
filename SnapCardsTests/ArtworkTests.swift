import UIKit
import XCTest
@testable import SnapCards

final class ArtworkTests: XCTestCase {
    func testEveryArtRenditionLoadsFromAppBundle() throws {
        for asset in ArtAsset.allCases {
            let image = try XCTUnwrap(UIImage(named: asset.rawValue, in: .main, compatibleWith: nil),
                                      "Missing imageset: \(asset.rawValue)")
            let cg = try XCTUnwrap(image.cgImage, asset.rawValue)
            XCTAssertGreaterThan(min(cg.width, cg.height), 0, asset.rawValue)
            if asset.isThumbnail {
                XCTAssertLessThanOrEqual(max(cg.width, cg.height), asset == .widgetCards ? 128 : 480, asset.rawValue)
            }
        }
    }
}
