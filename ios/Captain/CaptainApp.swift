import SwiftUI

@main
struct CaptainApp: App {
    @StateObject private var store = NoteStore()
    @State private var path: [String] = []

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path) {
                HomeView(path: $path)
                    .navigationDestination(for: String.self) { id in
                        NoteView(noteID: id)
                    }
            }
            .environmentObject(store)
            .tint(Theme.ink)
            // A recording shared to Captain from Notes, Voice Memos or Files.
            .onOpenURL { url in
                if let id = store.importRecording(from: url) {
                    path = [id]
                }
            }
        }
    }
}
