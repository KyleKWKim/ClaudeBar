import SwiftUI

// SwiftUI glass styles crash this panel. Buttons use the plain AppKit styles.

struct ProminentButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.buttonStyle(.borderedProminent)
    }
}

struct BorderedButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.buttonStyle(.bordered)
    }
}
