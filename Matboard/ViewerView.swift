import SwiftUI
import UIKit

/// ViewerView shows a widget's photo full screen, with Next, Favorite, and Share. Swiping left is Next, and
/// swiping down closes it.
struct ViewerView: View {
    @Environment(\.dismiss) private var dismiss
    /// Photo is the photo on screen.
    @StateObject private var photo: ViewerPhoto

    /// Init opens the viewer on target.
    init(target: ViewerTarget, store: Store) {
        _photo = StateObject(wrappedValue: ViewerPhoto(target: target, store: store) { id in
            let screen = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
            let side = max(screen?.bounds.width ?? 430, screen?.bounds.height ?? 932) * (screen?.scale ?? 3)
            return await PhotoLoader.image(assetID: id, side: side, store: store)
        })
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = photo.shown {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .ignoresSafeArea()
            } else if photo.waiting {
                ProgressView().tint(.white)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 20).onEnded(swiped))
        .overlay(alignment: .topLeading) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Self.backing, in: Circle())
            }
            .accessibilityLabel("Close")
            .padding()
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 12) {
                if let trouble = photo.trouble {
                    Text(trouble.text)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .background(Self.backing, in: RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal)
                }
                buttons
            }
            .foregroundStyle(.white)
            .padding(.bottom, 24)
        }
        .accessibilityAction(.escape) { dismiss() }
        .task {
            if !photo.open() { dismiss() }
        }
    }

    /// Backing is what lies behind the buttons and words, dark enough to read white over any photo.
    private static let backing = Color.black.opacity(0.6)

    /// Buttons is the row at the bottom. Every button keeps its place and is dimmed when it can't be used, so a
    /// fast tap never lands on another one.
    private var buttons: some View {
        HStack(spacing: 12) {
            Button {
                photo.toggleFavorite()
            } label: {
                symbol(photo.favorite ? "heart.fill" : "heart", enabled: photo.inLibrary)
            }
            .accessibilityLabel(photo.favorite ? "Remove from Favorites" : "Add to Favorites")
            .accessibilityHint(photo.inLibrary ? "" : "Matboard can't see this photo in Photos.")
            .disabled(!photo.inLibrary)
            share
            Button {
                photo.next()
            } label: {
                symbol("forward.fill", enabled: photo.canMove)
            }
            .accessibilityLabel("Next photo")
            .disabled(!photo.canMove)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Self.backing, in: Capsule())
    }

    /// Share is always in its place, and dimmed until there is a full photo to share.
    @ViewBuilder
    private var share: some View {
        if let image = photo.full {
            let picture = Image(uiImage: image)
            ShareLink(item: picture, preview: SharePreview("Photo", image: picture)) {
                symbol("square.and.arrow.up", enabled: true)
            }
            .accessibilityLabel("Share")
        } else {
            Button {} label: { symbol("square.and.arrow.up", enabled: false) }
                .accessibilityLabel("Share")
                .disabled(true)
        }
    }

    /// Symbol draws a button's symbol in the middle of the area a finger can touch.
    private func symbol(_ name: String, enabled: Bool) -> some View {
        Image(systemName: name)
            .font(.title2)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(.white.opacity(enabled ? 1 : 0.4))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    /// Swiped moves on after a swipe left and closes after a swipe down.
    private func swiped(_ drag: DragGesture.Value) {
        let (across, down) = (drag.translation.width, drag.translation.height)
        if across < -50, abs(across) > abs(down) {
            photo.next()
        } else if down > 80, down > abs(across) {
            dismiss()
        }
    }
}
