import SwiftUI

/// Where the app can navigate to.
enum Route: Hashable {
    case note(String)
    case recording(String)
}

@main
struct CaptainApp: App {
    @StateObject private var store = NoteStore()
    @State private var path: [Route] = []

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path) {
                HomeView(path: $path)
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .note(let id):
                            NoteView(noteID: id)
                        case .recording(let id):
                            RecordingView(
                                noteID: id,
                                audioURL: store.recordings.appendingPathComponent(store.note(id)?.audioFile ?? "\(id).m4a")
                            ) { finished in
                                // Swap the live screen for the finished note.
                                path = [.note(finished)]
                            }
                        }
                    }
            }
            .environmentObject(store)
            .tint(Theme.ink)
            // A recording shared to Captain from Notes, Voice Memos or Files.
            .onOpenURL { url in
                if let id = store.importRecording(from: url) {
                    path = [.note(id)]
                }
            }
        }
    }
}
