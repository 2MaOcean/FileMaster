import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            NavigationView { FileListView() }
                .tabItem { Label("文件", systemImage: "folder") }
            NavigationView { FavoritesView() }
                .tabItem { Label("收藏", systemImage: "star") }
            NavigationView { SettingsView() }
                .tabItem { Label("设置", systemImage: "gearshape") }
            NavigationView { ToolsView() }
                .tabItem { Label("工具", systemImage: "wrench.and.screwdriver") }
        }
        .navigationViewStyle(.stack)
    }
}
