import SwiftUI

// MARK: - ErrorAlert
//
// Shared alert for view-model `errorMessage` strings. Replaces the per-screen
// `.alert("Error", isPresented: Binding(...))` boilerplate and lets each screen
// say what actually failed in the title ("Couldn't save workout").
// Messages must already be user-facing copy — never pass `error.localizedDescription`.

@available(iOS 18.0, macOS 15.0, watchOS 11.0, *)
extension View {
    /// Presents an alert whenever `message` is non-nil and clears it on dismiss.
    /// - Parameters:
    ///   - title: Screen-specific headline, e.g. "Couldn't load maxes".
    ///   - message: Binding to the view model's optional error copy.
    ///   - retry: Optional action. When provided, a "Try Again" button is shown.
    public func errorAlert(
        _ title: String,
        message: Binding<String?>,
        retry: (@MainActor () -> Void)? = nil
    ) -> some View {
        alert(
            title,
            isPresented: Binding(
                get: { message.wrappedValue != nil },
                set: { if !$0 { message.wrappedValue = nil } }
            )
        ) {
            if let retry {
                Button("Try Again") {
                    message.wrappedValue = nil
                    retry()
                }
                Button("Dismiss", role: .cancel) { message.wrappedValue = nil }
            } else {
                Button("OK") { message.wrappedValue = nil }
            }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
