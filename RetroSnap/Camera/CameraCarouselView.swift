//
//  CameraCarouselView.swift
//  RetroSnap
//
//  撮影画面下部のカメラ切替カルーセル。
//
//  ★設計の要点: ラインナップは `CameraCatalog.all` が唯一の情報源。
//   このファイルにカメラ名・台数・並び順を書いてはいけない。表示名は
//   `CameraSpec.displayNameKey` 経由でローカライズカタログから引く。
//   カメラを1台足しても、触るのは CameraCatalog.swift と Localizable.xcstrings だけ。
//

import SwiftUI

// MARK: - 選択状態

/// 撮影画面と共有するカメラの選択状態。
///
/// UIKit 側（`CameraViewController`）とカルーセル（SwiftUI）の双方が同じ実体を見る。
/// 選択が変わると `selected` の変化がプレビューにも撮影にも同時に伝わる。
final class CameraSelection: ObservableObject {

    /// 選択できるカメラ。カタログをそのまま受け取る。
    let cameras: [CameraSpec]

    @Published var selected: CameraSpec

    init(cameras: [CameraSpec] = CameraCatalog.all, selected: CameraSpec = CameraCatalog.default) {
        self.cameras = cameras
        // カタログに無いカメラを選択状態にすると切替不能になるので、そのときは既定に落とす。
        self.selected = cameras.contains(selected) ? selected : (cameras.first ?? CameraCatalog.default)
    }
}

// MARK: - カルーセル

struct CameraCarouselView: View {

    @ObservedObject var selection: CameraSelection

    /// 所有状態。**選べるかどうかには使わない。**
    /// 未購入のカメラも選べてプレビューも効く（買う前に写りが分かることが単品売りの肝）。
    /// ここでは錠前を出して「保存には購入が要る」ことを事前に伝えるだけに使う。
    @ObservedObject var store: StoreClient

    var body: some View {
        VStack(spacing: 5) {
            caption
            strip
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// 選択中のカメラの説明。切替の結果が言葉でも分かるようにする。
    private var caption: some View {
        Text(LocalizedStringKey(selection.selected.taglineKey))
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.74))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 12)
    }

    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(selection.cameras) { spec in
                        CameraChip(
                            spec: spec,
                            isSelected: spec.id == selection.selected.id,
                            isLocked: !store.isUnlocked(spec)
                        ) {
                            guard spec.id != selection.selected.id else { return }
                            withAnimation(.easeOut(duration: 0.18)) {
                                selection.selected = spec
                            }
                        }
                        .id(spec.id)
                    }
                }
                .padding(.horizontal, 14)
            }
            .onAppear {
                proxy.scrollTo(selection.selected.id, anchor: .center)
            }
            .onChange(of: selection.selected.id) { id in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }
}

// MARK: - カメラ1台分のチップ

private struct CameraChip: View {

    /// UI テストがカルーセルの1台を指すための識別子。
    static func identifier(for spec: CameraSpec) -> String { "camera.chip.\(spec.id.rawValue)" }

    let spec: CameraSpec
    let isSelected: Bool
    /// 未購入の有料カメラ。選択も切替も妨げない（錠前を出すだけ）。
    let isLocked: Bool
    let onTap: () -> Void

    var body: some View {
        let selectedColor = Color(red: 0.96, green: 0.91, blue: 0.79)
        Button(action: onTap) {
            Label {
                Text(LocalizedStringKey(spec.displayNameKey))
            } icon: {
                if isLocked || isSelected {
                    Image(systemName: isLocked ? "lock.fill" : "checkmark")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
            }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? Color(white: 0.10) : .white.opacity(0.89))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(isSelected ? selectedColor : .white.opacity(0.04))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(.white.opacity(isSelected ? 0 : 0.16), lineWidth: 1)
                )
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityHint(isLocked ? Text("store.locked") : Text(""))
        // UI テストからの指定に使う。ここも slug 由来なので、カメラ名を別途書き足す必要はない。
        .accessibilityIdentifier(Self.identifier(for: spec))
    }
}

// MARK: - Preview

struct CameraCarouselView_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            Color.gray
            CameraCarouselView(selection: CameraSelection(), store: StoreClient(startsListening: false))
        }
        .ignoresSafeArea()
    }
}
