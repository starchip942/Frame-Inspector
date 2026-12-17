import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Shown when you tap "Frame Stepper" in the share menu of Photos or Files.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let loader = SharedVideoLoader()

    // Open full screen like an editor, not as a small pop-up sheet.
    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        modalPresentationStyle = .fullScreen
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        isModalInPresentation = true   // don't close by accident while panning

        let root = ShareRootView(loader: loader) { [weak self] in self?.finish() }
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .black
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        loader.load(from: extensionContext)
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}

@MainActor
final class SharedVideoLoader: ObservableObject {
    enum State {
        case loading
        case ready(VideoSource)
        case failed(String)
    }

    @Published var state: State = .loading

    func load(from context: NSExtensionContext?) {
        TempStore.removeAll()
        let items = (context?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.movie.identifier) }) else {
            state = .failed("No video was shared.")
            return
        }
        let type = provider.registeredTypeIdentifiers.first {
            UTType($0)?.conforms(to: .movie) == true
        } ?? UTType.movie.identifier

        _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
            // This temporary file disappears when this block ends, so keep our own link/copy now.
            let result: Result<VideoSource, Error>
            if let url {
                do {
                    var date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
                    // A date from the last few minutes is just when it was shared, not when it was filmed.
                    if let d = date, d.timeIntervalSinceNow > -300 { date = nil }
                    let local = try TempStore.importFile(at: url)
                    result = .success(VideoSource(url: local, fileDate: date, ownsFile: true, securityScoped: false))
                } catch {
                    result = .failure(error)
                }
            } else {
                result = .failure(error ?? CocoaError(.fileReadUnknown))
            }
            Task { @MainActor in
                switch result {
                case .success(let source): self.state = .ready(source)
                case .failure(let error): self.state = .failed("Couldn't open this video. \(error.localizedDescription)")
                }
            }
        }
    }
}

struct ShareRootView: View {
    @ObservedObject var loader: SharedVideoLoader
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch loader.state {
            case .loading:
                VStack(spacing: 16) {
                    ProgressView().tint(.white)
                    Text("Opening video…").foregroundStyle(.secondary)
                    Button("Cancel", action: onClose)
                }
            case .failed(let message):
                VStack(spacing: 16) {
                    Text(message)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                    Button("Close", action: onClose)
                }
                .padding()
            case .ready(let source):
                ViewerView(source: source, onClose: onClose)
            }
        }
        .preferredColorScheme(.dark)
    }
}
