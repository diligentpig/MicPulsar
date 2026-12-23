import SwiftUI

// Use the very same multi-resolution icon as Finder. Loading by file path
// avoids Launch Services returning cached artwork from a previous build.
struct AppArt: View {
    var side: CGFloat = 256
    private static let image: NSImage = {
        guard let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
              let image = NSImage(contentsOf: url) else {
            return NSImage(named: NSImage.applicationIconName) ?? NSImage()
        }
        return image
    }()
    var body: some View {
        Image(nsImage: Self.image).resizable().interpolation(.high)
            .frame(width: side, height: side)
    }
}
