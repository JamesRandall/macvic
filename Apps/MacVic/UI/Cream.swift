import SwiftUI

/// The colours of the Vic's case, its keys and its stripes, and of its screen.
enum Cream {
    static let ivory = Color(red: 0.93, green: 0.9, blue: 0.82)
    static let shade = Color(red: 0.6, green: 0.53, blue: 0.43)
    static let dark = Color(red: 0.23, green: 0.17, blue: 0.13)
    static let key = Color(red: 0.31, green: 0.2, blue: 0.14)
    static let orange = Color(red: 0.89, green: 0.5, blue: 0.16)
    static let cyan = Color(red: 0.41, green: 0.84, blue: 0.88)
    static let ink = Color(red: 0.18, green: 0.23, blue: 0.73)
    static let stripes = [Color(red: 0.78, green: 0.2, blue: 0.18), orange, Color(red: 0.93, green: 0.78, blue: 0.25), Color(red: 0.32, green: 0.62, blue: 0.3), Color(red: 0.2, green: 0.45, blue: 0.75)]
}

/// The stripes, from top to bottom.
struct Stripes: View {
    var body: some View { VStack(spacing: 0) { ForEach(0..<5) { Cream.stripes[$0] } }.accessibilityHidden(true) }
}
