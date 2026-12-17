import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A video picked from Photos, copied into our own folder untouched (no re-encoding).
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            PickedMovie(url: try TempStore.importFile(at: received.file))
        }
    }
}

struct ContentView: View {
    @State private var source: VideoSource?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var showSettings = false
    @State private var isImporting = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if let source {
                ViewerView(source: source) { self.source = nil }
                    .id(source.id)
            } else {
                home
            }
        }
        .onOpenURL { url in openFile(url) }
    }

    private var home: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Spacer()
                Image(systemName: "film.stack")
                    .font(.system(size: 64, weight: .light))
                    .foregroundStyle(.white)
                VStack(spacing: 8) {
                    Text("Frame Stepper")
                        .font(.largeTitle.bold())
                    Text("Share a video from Photos or Files and pick Frame Stepper, or open one here.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                }

                VStack(spacing: 12) {
                    PhotosPicker(selection: $pickerItem,
                                 matching: .videos,
                                 preferredItemEncoding: .current) {
                        Label("Choose from Photos", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: 320)
                            .frame(height: 50)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(.black)
                            .font(.headline)
                    }
                    Button { showFileImporter = true } label: {
                        Label("Choose from Files", systemImage: "folder")
                            .frame(maxWidth: 320)
                            .frame(height: 50)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(.white)
                            .font(.headline)
                    }
                }
                .disabled(isImporting)

                if isImporting {
                    ProgressView("Opening video…")
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
                Spacer()
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.movie]) { result in
            switch result {
            case .success(let url): openFile(url)
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await openPicked(item) }
        }
    }

    private func openPicked(_ item: PhotosPickerItem) async {
        isImporting = true
        errorMessage = nil
        defer {
            isImporting = false
            pickerItem = nil
        }
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                errorMessage = "Couldn't open that video."
                return
            }
            source = VideoSource(url: movie.url, fileDate: nil, ownsFile: true, securityScoped: false)
        } catch {
            errorMessage = "Couldn't open that video. \(error.localizedDescription)"
        }
    }

    /// Opens a file in place (no copy), so even very large videos open instantly.
    private func openFile(_ url: URL) {
        errorMessage = nil
        let scoped = url.startAccessingSecurityScopedResource()
        let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        source = VideoSource(url: url, fileDate: date, ownsFile: false, securityScoped: scoped)
    }
}
