import Foundation
import ImageIO
import ComposableArchitecture
@preconcurrency import SwiftUI

struct Photos: Reducer {
    struct Photo: Identifiable, Equatable {

        var id: UUID
        var name: String
        var imageURL: URL
        /// 撮影に使ったカメラ。カメラ切替より前に撮られた写真は nil（＝不明）。
        var cameraID: CameraID?

        /// Resolve the file in the current sandbox even if an older record stores a previous root.
        var documentImageURL: URL? {
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                .appendingPathComponent(imageURL.lastPathComponent)
        }
    }

    @ObservableState
    struct State: Equatable {
        var photos: IdentifiedArrayOf<Photo> = []

        var filteredPhotos: IdentifiedArrayOf<Photo> {
            return self.photos  // 今回はフィルタリングのロジックを省略しています
        }
    }

    enum Action: BindableAction, Equatable, Sendable {
        case binding(BindingAction<State>)
        case onAppear
        case delete(IndexSet)
        case photoTapped(id: Photo.ID)
    }

    var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case .onAppear:

                let repositoryPhotos = PhotoRepository.shared.fetchAllPhotos()
                
                state.photos = IdentifiedArrayOf(uniqueElements: repositoryPhotos)

                return .none
            case .binding:
                return .none

            case let .delete(indexSet):
                state.photos.remove(atOffsets: indexSet)
                return .none

            case .photoTapped:
                // ここで写真をタップしたときの処理を追加できます
                return .none
            }
        }
    }
}

struct PhotosView: View {
    let store: StoreOf<Photos>

    /// 課金の所有状態。1台でも買っていれば広告を出さない。
    @ObservedObject var purchases: StoreClient = .shared

    init(store: StoreOf<Photos>, purchases: StoreClient = .shared) {
        self.store = store
        self._purchases = ObservedObject(wrappedValue: purchases)
    }

    // 3つの列のレイアウトを定義
    private var columns: [GridItem] = Array(repeating: .init(.flexible()), count: 3)

    var body: some View {
        NavigationStack {
            VStack{
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        WithPerceptionTracking {
                            ForEach(store.photos) { photo in
                                NavigationLink(destination: PhotoDetailView(photo: photo)) {
                                    PhotoRowView(photo: photo)
                                }
                                .accessibilityIdentifier("photos.thumbnail.\(photo.id.uuidString)")
                            }
                        }
                    }
                    .padding() // グリッドのパディングを調整
                }
                // カメラを1台でも買ったら広告は全消し。
                // 今アプリに広告があるのはこの1箇所だけなので、ここを出さなければ全消しになる。
                if !purchases.hasAnyPurchase() {
                    AdmobBannerView().frame(height: 50).frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Photos")
        }.onAppear {
            store.send(.onAppear)
        }
    }
}

struct PhotoRowView: View {
    let photo: Photos.Photo
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: CGImage?

    private let side: CGFloat = 100

    private struct ThumbnailRequest: Equatable {
        let url: URL
        let maxPixelSize: Int
    }

    var body: some View {
        // Allow enough pixels on the short edge of a 4:3 photo to fill the square tile.
        let request = photo.documentImageURL.map {
            ThumbnailRequest(url: $0, maxPixelSize: Int(ceil(side * displayScale * 4 / 3)))
        }
        VStack(alignment: .leading) {
            if let thumbnail {
                Image(uiImage: UIImage(cgImage: thumbnail))
                    .resizable()
                    .scaledToFill()
            } else {
                ProgressView()
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .task(id: request) {
            thumbnail = nil
            guard let request else { return }
            let image = await PhotoThumbnailLoader.shared.load(from: request.url, maxPixelSize: request.maxPixelSize)
            guard !Task.isCancelled else { return }
            thumbnail = image
        }
    }
}

actor PhotoThumbnailLoader {
    static let shared = PhotoThumbnailLoader()

    func load(from fileURL: URL, maxPixelSize: Int) -> CGImage? {
        // Serialize decoding so a fast scroll does not decode full-size source files all at once.
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(fileURL as CFURL, [
                kCGImageSourceShouldCache: false
              ] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}

extension Photos.Photo {
    static let mock: [Self] = [
        Photos.Photo(id: UUID(), name: "Sample Photo 1", imageURL: URL(string: "https://pbs.twimg.com/profile_images/1598892937131458560/sgidJlol_400x400.jpg")!),
        Photos.Photo(id: UUID(), name: "Sample Photo 1", imageURL: URL(string: "https://pbs.twimg.com/profile_images/1598892937131458560/sgidJlol_400x400.jpg")!),
        Photos.Photo(id: UUID(), name: "Sample Photo 1", imageURL: URL(string: "https://pbs.twimg.com/profile_images/1598892937131458560/sgidJlol_400x400.jpg")!),
        Photos.Photo(id: UUID(), name: "Sample Photo 1", imageURL: URL(string: "https://pbs.twimg.com/profile_images/1598892937131458560/sgidJlol_400x400.jpg")!),
        Photos.Photo(id: UUID(), name: "Sample Photo 1", imageURL: URL(string: "https://pbs.twimg.com/profile_images/1598892937131458560/sgidJlol_400x400.jpg")!),
        Photos.Photo(id: UUID(), name: "Sample Photo 1", imageURL: URL(string: "https://pbs.twimg.com/profile_images/1598892937131458560/sgidJlol_400x400.jpg")!),
        Photos.Photo(id: UUID(), name: "Sample Photo 1", imageURL: URL(string: "https://pbs.twimg.com/profile_images/1598892937131458560/sgidJlol_400x400.jpg")!),
        Photos.Photo(id: UUID(), name: "Sample Photo 2", imageURL: URL(string: "https://pbs.twimg.com/profile_images/1598892937131458560/sgidJlol_400x400.jpg")!)
    ]
}

struct PhotosView_Previews: PreviewProvider {
    static var previews: some View {
        PhotosView(
            store: Store(initialState: Photos.State(photos: IdentifiedArrayOf(uniqueElements: Photos.Photo.mock))) {
                Photos()
            }
        )
    }
}
