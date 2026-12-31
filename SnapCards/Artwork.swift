import SwiftUI
import UIKit

@MainActor
final class Artwork: ObservableObject {
    static let shared = Artwork()
    @Published private(set) var ready = false
    private(set) var images: [ArtAsset: UIImage] = [:]
    private var started = false

    func preload() async {
        guard !started else { return }
        started = true
        images = await Task.detached(priority: .userInitiated) {
            var loaded: [ArtAsset: UIImage] = [:]
            for asset in ArtAsset.allCases where !asset.isThumbnail {
                autoreleasepool {
                    if let image = UIImage(named: asset.rawValue) {
                        loaded[asset] = image.preparingForDisplay() ?? image
                    }
                }
            }
            return loaded
        }.value
        ready = true
    }
}

@MainActor
struct ArtImage: View {
    @ObservedObject private var artwork = Artwork.shared
    private let asset: ArtAsset

    init(_ asset: ArtAsset) { self.asset = asset }

    var body: some View {
        Group {
            if let image = artwork.images[asset] {
                Image(uiImage: image).renderingMode(.original).resizable()
            } else {
                Color.clear
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
