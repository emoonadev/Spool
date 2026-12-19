import SwiftUI

/// A page model that loads once and can say its load failed, for `View.loadingPageModel`.
@MainActor
protocol PageModelLoading: AnyObject {
    /// The page could not be loaded: Retry starts over with a new model.
    var hasFailed: Bool { get }
    /// Loads the page; returns at once when it is loaded and waits for a load already under way.
    func load() async
}

extension View {
    /// Keeps `model` across the view reappearing (iOS runs `.task` again on Back) and creates a new one only when there is
    /// none or the last load failed; a Retry bumps `attempt` to start over.
    func loadingPageModel<Model: PageModelLoading>(
        _ model: Binding<Model?>, attempt: Int, make: @escaping @MainActor () -> Model
    ) -> some View {
        // Keyed on an explicit token: keying on the model itself cancelled the load the moment
        // the model was set.
        self.task(id: attempt) {
            if model.wrappedValue == nil || model.wrappedValue?.hasFailed == true {
                model.wrappedValue = make()
            }
            await model.wrappedValue?.load()
        }
    }
}
