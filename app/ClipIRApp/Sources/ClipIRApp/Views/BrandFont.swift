import SwiftUI
import AppKit

/// ClipIR display typeface: **Google Sans**.
///
/// Google Sans is Google's proprietary brand font and is *not* licensed for
/// redistribution, so — unlike an OFL font — it cannot be bundled with the app.
/// We therefore reference it by name and use the installed copy (Google Sans, or
/// its predecessor Product Sans) when present; otherwise SwiftUI substitutes the
/// system font. Nothing is bundled or downloaded.
enum BrandFont {
    /// First available family among the preferred names, else "Google Sans"
    /// (which simply falls back to the system font if not installed).
    static let family: String = {
        let installed = Set(NSFontManager.shared.availableFontFamilies)
        for name in ["Google Sans", "Google Sans Text", "Product Sans"] where installed.contains(name) {
            return name
        }
        return "Google Sans"
    }()

    /// No bundled fonts to register (Google Sans can't be redistributed).
    static func registerBundledFonts() {}

    static func title(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .custom(family, size: size).weight(weight)
    }

    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(family, size: size).weight(weight)
    }
}
