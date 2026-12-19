import SwiftUI

extension View {
    /// A Done button above the keyboard, for the session screens' number
    /// pads (which have no Return key). `done` clears the focus.
    func keyboardDoneButton(_ done: @escaping () -> Void) -> some View {
        modifier(KeyboardDoneButton(done: done))
    }
}

/// On iOS 27 a flexible space in the keyboard toolbar (a `Spacer` in a
/// group) is laid out with a non-finite width, so from iOS 26 the button
/// stands alone and the system places it (as Onboarding does).
private struct KeyboardDoneButton: ViewModifier {
    let done: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.toolbar {
                ToolbarItem(placement: .keyboard) {
                    Button("Done", action: done)
                }
            }
        } else {
            content.toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done", action: done)
                }
            }
        }
    }
}
