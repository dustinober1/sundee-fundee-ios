#if canImport(UIKit)
import UIKit
#endif
import SwiftUI

// MARK: - KeyboardDoneToolbar
//
// `.numberPad` / `.decimalPad` have no Return key, so without this the keyboard
// can't be dismissed. Adds a "Done" button above the keyboard, plus optional
// previous/next buttons for moving between fields (e.g. weight → reps).

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
extension View {
    /// Adds a keyboard accessory with Done and optional Previous/Next buttons.
    /// Attach once per screen (or form), not once per field.
    public func keyboardDoneToolbar(
        onPrevious: (() -> Void)? = nil,
        onNext: (() -> Void)? = nil,
        onDone: @escaping () -> Void
    ) -> some View {
        #if os(watchOS)
        // watchOS has no software keyboard accessory.
        self
        #else
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if let onPrevious {
                    Button(action: onPrevious) {
                        Image(systemName: "chevron.up")
                    }
                    .accessibilityLabel("Previous field")
                }
                if let onNext {
                    Button(action: onNext) {
                        Image(systemName: "chevron.down")
                    }
                    .accessibilityLabel("Next field")
                }
                Spacer()
                Button("Done", action: onDone)
                    .fontWeight(.semibold)
            }
        }
        #endif
    }
}

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
extension View {
    /// Done-only keyboard accessory that resigns whatever field is first responder.
    /// Use on forms with a few independent numeric fields.
    public func keyboardDoneToolbar() -> some View {
        keyboardDoneToolbar(onDone: {
            #if canImport(UIKit) && os(iOS)
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder),
                to: nil, from: nil, for: nil
            )
            #endif
        })
    }
}
