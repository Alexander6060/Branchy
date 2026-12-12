import SwiftUI

extension Color {
    private static func adaptive(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            })
    }

    static let branchyAccent = adaptive(
        NSColor(srgbRed: 0, green: 0.43, blue: 0.36, alpha: 1),
        NSColor(srgbRed: 0.26, green: 0.84, blue: 0.70, alpha: 1))
    static let branchyDetail = adaptive(
        NSColor(srgbRed: 0.30, green: 0.34, blue: 0.36, alpha: 1),
        NSColor(srgbRed: 0.72, green: 0.76, blue: 0.78, alpha: 1))
    static let branchyIndigo = adaptive(
        NSColor(srgbRed: 0.23, green: 0.24, blue: 0.61, alpha: 1),
        NSColor(srgbRed: 0.61, green: 0.66, blue: 1, alpha: 1))
    static let branchyInk = Color(red: 0.05, green: 0.15, blue: 0.15)
    static let branchyMint = Color(red: 0.33, green: 0.92, blue: 0.73)
    static let branchyPanel = adaptive(
        NSColor(srgbRed: 0.955, green: 0.968, blue: 0.964, alpha: 1),
        NSColor(srgbRed: 0.112, green: 0.139, blue: 0.143, alpha: 1))
    static let branchyCanvas = adaptive(
        .white, NSColor(srgbRed: 0.085, green: 0.103, blue: 0.11, alpha: 1))
    static let branchyLine = adaptive(
        NSColor(srgbRed: 0.06, green: 0.18, blue: 0.17, alpha: 0.15),
        NSColor(white: 1, alpha: 0.16))
}

extension Color {
    static let branchyDanger = adaptive(
        NSColor(srgbRed: 0.71, green: 0.14, blue: 0.18, alpha: 1),
        NSColor(srgbRed: 1, green: 0.56, blue: 0.54, alpha: 1))
}
