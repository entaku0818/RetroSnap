//
//  Photo.swift
//  RetroSnap
//
//  Created by 遠藤拓弥 on 8.10.2023.
//

import Foundation
import SwiftUI

struct PhotoDetailView: View {
    let photo: Photos.Photo
    @State private var showShareSheet = false

    var body: some View {
        let fileURL = photo.documentImageURL
        VStack {
            if let fileURL, let uiImage = UIImage(contentsOfFile: fileURL.path) {
                // 保存画像は FilmRenderer が .up に正規化して書き出しているので、
                // ここで向きを補正する必要はない（診断レポート §11-#2 / #3）
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            } else {
                ProgressView()
            }
            Spacer()
        }
        .navigationBarTitle(photo.name, displayMode: .inline)
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                NavigationLink {
                    PhotoIconCreatorView(initialPhotoURL: fileURL)
                } label: {
                    Label("icon.title", systemImage: "film")
                }
            }
        }
        .navigationBarItems(trailing:
            Button(action: {
                showShareSheet = true
            }) {
                Image(systemName: "square.and.arrow.up") // システムアイコンを使用
            }
            .accessibilityIdentifier("photos.share")
            .disabled(fileURL.map { !FileManager.default.isReadableFile(atPath: $0.path) } ?? true)
        )
        .sheet(isPresented: $showShareSheet) {
            if let fileURL, let item = NSItemProvider(contentsOf: fileURL) {
                PhotoActivityView(item: item)
            }
        }
    }
}

private struct PhotoActivityView: UIViewControllerRepresentable {
    let item: NSItemProvider

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItemsConfiguration: UIActivityItemsConfiguration(itemProviders: [item]))
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
