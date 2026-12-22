import Photos
import SwiftUI
import UIKit

struct ContentView: View {
    @State private var model = GalleryModel()
    @State private var showReview = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Group {
                switch model.access {
                case .unknown:
                    ProgressView()
                case .denied:
                    AccessDeniedView()
                case .granted:
                    if model.isLoading {
                        ProgressView("Loading your library…")
                    } else {
                        SwipeScreen(model: model, showReview: $showReview)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.access == .granted {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Button("Start over (show kept photos again)", systemImage: "arrow.counterclockwise") {
                                Task { await model.resetKept() }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                    ToolbarItem(placement: .principal) {
                        Picker("Order", selection: $model.sortMode) {
                            ForEach(SortMode.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 200)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showReview = true
                        } label: {
                            Image(systemName: "trash")
                                .overlay(alignment: .topTrailing) {
                                    if !model.trash.isEmpty {
                                        Text("\(model.trash.count)")
                                            .font(.caption2.bold())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(.red, in: Capsule())
                                            .fixedSize()
                                            .offset(x: 12, y: -8)
                                    }
                                }
                        }
                    }
                }
            }
        }
        .task { await model.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { model.saveNow() }
        }
        .sheet(isPresented: $showReview) {
            ReviewView(model: model)
        }
    }
}

// MARK: - Swiping

private struct SwipeScreen: View {
    let model: GalleryModel
    @Binding var showReview: Bool
    @State private var drag: CGSize = .zero
    @State private var isFlying = false
    @State private var isPreparingShare = false
    @State private var shareItem: ShareItem?

    private let threshold: CGFloat = 110

    var body: some View {
        VStack(spacing: 16) {
            Text("\(model.queue.count) left")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            ZStack {
                if model.queue.isEmpty {
                    DoneView(model: model, showReview: $showReview)
                }
                ForEach(Array(model.queue.prefix(2).enumerated()).reversed(), id: \.element.localIdentifier) { index, asset in
                    let isTop = index == 0
                    CardView(asset: asset, isTop: isTop)
                        .overlay { if isTop { stamp } }
                        .scaleEffect(isTop ? 1 : 0.94)
                        .offset(isTop ? drag : .zero)
                        .rotationEffect(.degrees(isTop ? Double(drag.width / 18) : 0))
                        .allowsHitTesting(isTop)
                        .onTapGesture { if isTop { share(asset) } }
                        .gesture(dragGesture)
                }
                if isPreparingShare {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .padding(24)
                        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .padding(.horizontal)
            .sheet(item: $shareItem, onDismiss: cleanUpShare) { item in
                ShareSheet(url: item.url)
                    .presentationDetents([.medium, .large])
                    .ignoresSafeArea()
            }

            HStack(spacing: 40) {
                RoundButton(systemImage: "xmark", color: .red, size: 64) { swipe(keep: false) }
                RoundButton(systemImage: "arrow.uturn.backward", color: .gray, size: 48) {
                    withAnimation(.spring(duration: 0.3)) { model.undo() }
                }
                .disabled(model.history.isEmpty)
                .opacity(model.history.isEmpty ? 0.4 : 1)
                RoundButton(systemImage: "heart.fill", color: .green, size: 64) { swipe(keep: true) }
            }
            .disabled(model.queue.isEmpty || isFlying)
            .padding(.bottom, 8)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: model.queue.count)
    }

    /// The "KEEP" / "DELETE" label that fades in while dragging.
    private var stamp: some View {
        let progress = min(abs(drag.width) / threshold, 1)
        let keep = drag.width > 0
        return ZStack {
            (keep ? Color.green : Color.red).opacity(0.25 * progress)
            Text(keep ? "KEEP" : "DELETE")
                .font(.system(size: 40, weight: .heavy))
                .foregroundStyle(keep ? .green : .red)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(keep ? .green : .red, lineWidth: 4))
                .rotationEffect(.degrees(keep ? -15 : 15))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: keep ? .topLeading : .topTrailing)
                .padding(28)
        }
        .opacity(progress)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .allowsHitTesting(false)
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard !isFlying else { return }
                drag = value.translation
            }
            .onEnded { value in
                guard !isFlying else { return }
                let predicted = value.predictedEndTranslation.width
                if value.translation.width > threshold || predicted > threshold * 2.5 {
                    swipe(keep: true)
                } else if value.translation.width < -threshold || predicted < -threshold * 2.5 {
                    swipe(keep: false)
                } else {
                    withAnimation(.spring(duration: 0.3)) { drag = .zero }
                }
            }
    }

    /// Tap on a card: copy the file and open the iOS share sheet.
    private func share(_ asset: PHAsset) {
        guard !isFlying, !isPreparingShare, shareItem == nil else { return }
        isPreparingShare = true
        Task {
            let url = try? await MediaLoader.exportForSharing(asset)
            isPreparingShare = false
            if let url { shareItem = ShareItem(url: url) }
        }
    }

    /// Deletes the temporary copy once the share sheet closes.
    private func cleanUpShare() {
        let shareFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        try? FileManager.default.removeItem(at: shareFolder)
    }

    private func swipe(keep: Bool) {
        guard !isFlying, !model.queue.isEmpty else { return }
        isFlying = true
        withAnimation(.easeIn(duration: 0.22)) {
            drag = CGSize(width: keep ? 700 : -700, height: drag.height + 40)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                model.decide(keep: keep)
                drag = .zero
            }
            isFlying = false
        }
    }
}

private struct RoundButton: View {
    let systemImage: String
    let color: Color
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(color)
                .frame(width: size, height: size)
                .background(Color(.secondarySystemBackground), in: Circle())
        }
        .buttonStyle(.plain)
    }
}

private struct DoneView: View {
    let model: GalleryModel
    @Binding var showReview: Bool

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 60))
                .foregroundStyle(.green)
            Text("All caught up!")
                .font(.title2.bold())
            if !model.trash.isEmpty {
                Button("Review \(model.trash.count) to delete") { showReview = true }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
            }
            Button("Start over") {
                Task { await model.resetKept() }
            }
        }
    }
}

private struct AccessDeniedView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 60))
                .foregroundStyle(.secondary)
            Text("Swiper needs access to your photos")
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            Text("Allow full access in Settings to start cleaning your gallery.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(32)
    }
}

#Preview {
    ContentView()
}
