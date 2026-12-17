import SwiftUI

struct ViewerView: View {
    @StateObject private var model: VideoModel
    private let onClose: () -> Void

    @State private var showSettings = false
    @State private var showCloseConfirm = false
    @State private var fitRequest = 0
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(source: VideoSource, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: VideoModel(source: source))
        self.onClose = onClose
    }

    private var compact: Bool { horizontalSizeClass == .compact }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                Color.black
                switch model.state {
                case .loading:
                    ProgressView().tint(.white)
                case .failed(let message):
                    Text(message)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding()
                case .ready:
                    ZoomablePlayerView(
                        player: model.player,
                        videoSize: model.displaySize,
                        keyboardActive: !showSettings && !showCloseConfirm,
                        fitRequest: fitRequest,
                        rotationDegrees: model.rotationDegrees,
                        onRotate: { model.rotate(by: $0) },
                        onStep: { model.step($0) },
                        onTogglePlay: { model.togglePlay() },
                        onSave: { model.saveCurrentFrame() }
                    )
                }
            }
            .clipped()
            .overlay(alignment: .top) { toastView }
            .overlay(alignment: .topTrailing) { rotationBadge }

            if model.state == .ready { controls }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) {
            SettingsView().presentationDetents([.medium, .large])
        }
        .confirmationDialog("Close this video?", isPresented: $showCloseConfirm, titleVisibility: .visible) {
            Button("Close Video", role: .destructive) {
                model.close()
                onClose()
            }
            Button("Keep Editing", role: .cancel) {}
        }
        .task(id: model.toast?.id) {
            guard model.toast != nil else { return }
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation { model.toast = nil }
        }
        .onDisappear { model.close() }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                if model.state == .ready { showCloseConfirm = true } else { model.close(); onClose() }
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("Close")

            Spacer(minLength: 0)
            Text(model.source.displayName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)

            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("Settings")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: Bottom controls

    private var controls: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Frame \(model.currentFrame + 1) of \(model.totalFrames)")
                Spacer()
                Text(formatTimecode(Double(model.currentFrame) / model.frameRate))
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)

            TimelineView(
                asset: model.asset,
                totalFrames: model.totalFrames,
                frameRate: model.frameRate,
                aspect: model.displaySize.height > 0 ? model.displaySize.width / model.displaySize.height : 16 / 9,
                currentFrame: model.currentFrame,
                onScrub: { model.seek(toFrame: $0) },
                onScrubStart: { model.pause() }
            )
            .frame(height: 84)

            Group {
                if compact {
                    VStack(spacing: 6) {
                        HStack(spacing: 6) { navButtons }
                        HStack(spacing: 6) {
                            toolButtons
                            Spacer(minLength: 4)
                            saveButton
                        }
                    }
                } else {
                    HStack(spacing: 14) {
                        navButtons
                        Spacer(minLength: 4)
                        toolButtons
                        saveButton
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(Color(white: 0.09))
    }

    @ViewBuilder
    private var navButtons: some View {
        controlButton("chevron.left.2", label: "Back 10 frames") { model.step(-10) }
        controlButton("chevron.left", label: "Previous frame", big: true) { model.step(-1) }
        controlButton(model.isPlaying ? "pause.fill" : "play.fill", label: "Play or pause") { model.togglePlay() }
        controlButton("chevron.right", label: "Next frame", big: true) { model.step(1) }
        controlButton("chevron.right.2", label: "Forward 10 frames") { model.step(10) }
    }

    @ViewBuilder
    private var toolButtons: some View {
        controlButton("rotate.left", label: "Rotate left 15 degrees") { model.rotate(by: -15) }
        controlButton("rotate.right", label: "Rotate right 15 degrees") { model.rotate(by: 15) }
        controlButton("arrow.down.right.and.arrow.up.left", label: "Fit to screen") { fitRequest += 1 }
    }

    private var saveButton: some View {
        Button { model.saveCurrentFrame() } label: {
            HStack(spacing: 6) {
                if model.isSaving {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: "square.and.arrow.down")
                }
                Text("Save")
            }
            .font(.headline)
            .padding(.horizontal, compact ? 18 : 20)
            .frame(height: 44)
            .background(Color.white, in: Capsule())
            .foregroundStyle(.black)
        }
        .disabled(model.isSaving)
        .accessibilityLabel("Save frame to Photos")
    }

    private func controlButton(_ symbol: String, label: String, big: Bool = false,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: big ? 22 : 17, weight: .semibold))
                .frame(width: big ? 48 : 40, height: 44)
                .contentShape(Rectangle())
        }
        .foregroundStyle(.white)
        .accessibilityLabel(label)
    }

    // MARK: Rotation badge

    @ViewBuilder
    private var rotationBadge: some View {
        if model.rotationDegrees != 0 {
            Button { model.resetRotation() } label: {
                HStack(spacing: 4) {
                    Text("\(Int(model.rotationDegrees))°").monospacedDigit()
                    Image(systemName: "xmark.circle.fill")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .padding(10)
            .accessibilityLabel("Reset rotation")
        }
    }

    // MARK: Toast

    @ViewBuilder
    private var toastView: some View {
        if let toast = model.toast {
            Label(toast.message, systemImage: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 12)
                .padding(.horizontal, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(toast.id)
        }
    }
}
