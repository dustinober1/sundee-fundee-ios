import SwiftUI

// MARK: - ReducedMotion
//
// Looping decorative animations (shimmers, pulses) must stop when the user
// enables Reduce Motion. `Animation.respectingReduceMotion(_:)` returns nil in
// that case, which makes `withAnimation`/`.animation` apply the change instantly.

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
extension Animation {
    /// Returns `self`, or `nil` when Reduce Motion is on.
    public func respectingReduceMotion(_ reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : self
    }
}
