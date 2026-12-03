import SwiftUI

struct HomeView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var model: BrowsePageModel?
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: self.$path) {
            Group {
                if let model {
                    BrowsePageView(model: model, emptyMessage: "No recommendations yet.", onRefresh: self.refreshMixes) {
                        MixesShelf()
                        NewReleasesShelf()
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Home")
            .entityNavigation(path: self.$path)
            .toolbar {
                SourceToolbarItem()
                SettingsToolbarButton()
            }
        }
        .onChange(of: NotificationRouter.shared.pendingEntity, initial: true) { _, entity in
            guard let entity else { return }
            NotificationRouter.shared.pendingEntity = nil
            if entity.isPlayableItem {
                self.environment.playEntity(entity)
                self.environment.isNowPlayingPresented = true
            } else {
                self.path = NavigationPath([entity])
            }
        }
        .task(id: self.environment.contentScope) {
            let model = self.model ?? BrowsePageModel(type: .home, client: self.environment.client)
            self.model = model
            await model.load(scope: self.environment.contentScope)
        }
    }

    private func refreshMixes() async {
        guard self.environment.auth.state == .signedIn else { return }
        self.environment.mixes.expireRefresh()
        await self.environment.mixes.refreshIfNeeded(client: self.environment.client, scope: self.environment.libraryScope)
    }
}
