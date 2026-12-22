import Photos
import SwiftUI

/// The delete pile: tap a photo to rescue it, or delete everything at once.
struct ReviewView: View {
    let model: GalleryModel
    @Environment(\.dismiss) private var dismiss
    @State private var isDeleting = false

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 2)]

    var body: some View {
        NavigationStack {
            Group {
                if model.trash.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "trash.slash")
                            .font(.system(size: 50))
                            .foregroundStyle(.secondary)
                        Text("Nothing to delete")
                            .font(.headline)
                        Text("Swipe left on photos you don't want.")
                            .foregroundStyle(.secondary)
                        if model.deletedCount > 0 {
                            Text("Deleted this session: \(model.deletedCount)")
                                .foregroundStyle(.secondary)
                                .padding(.top)
                        }
                    }
                } else {
                    ScrollView {
                        Text("Tap a photo to keep it instead.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(model.trash, id: \.localIdentifier) { asset in
                                ThumbnailView(asset: asset)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        withAnimation { model.rescue(asset) }
                                    }
                            }
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        Button(role: .destructive) {
                            Task {
                                isDeleting = true
                                let done = await model.deleteTrash()
                                isDeleting = false
                                if done { dismiss() }
                            }
                        } label: {
                            Group {
                                if isDeleting {
                                    ProgressView()
                                } else {
                                    Text("Delete \(model.trash.count) item\(model.trash.count == 1 ? "" : "s")")
                                }
                            }
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(isDeleting)
                        .padding()
                        .background(.bar)
                    }
                }
            }
            .navigationTitle("To delete")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
