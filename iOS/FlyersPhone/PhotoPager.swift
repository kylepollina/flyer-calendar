import FlyersCore
import SwiftUI
import UIKit

struct PhotoPager: View {
    let sources: [PhoneImageSource]
    /// The small preview, shown at once while the first photo loads.
    let placeholder: UIImage?
    let onClose: () -> Void
    @State private var page = 0
    /// How far a photo has been pulled down to close. The black fades as it goes.
    @State private var dismissDrag: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black.opacity(1 - min(dismissDrag / 400, 0.7)).ignoresSafeArea()
            if sources.isEmpty {
                ZoomablePhoto(source: nil, placeholder: placeholder, dismissDrag: $dismissDrag, onClose: onClose)
            } else {
                TabView(selection: $page) {
                    ForEach(Array(sources.enumerated()), id: \.offset) { index, source in
                        ZoomablePhoto(
                            source: source, placeholder: index == 0 ? placeholder : nil,
                            dismissDrag: $dismissDrag, onClose: onClose
                        )
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: sources.count > 1 ? .always : .never))
            }
        }
        .presentationBackground(.clear)
        .overlay(alignment: .topTrailing) {
            Button(action: onClose) {
                Label("Close", systemImage: "xmark").labelStyle(.iconOnly).font(.title3.weight(.semibold))
            }
            .glassButton()
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .padding()
        }
        .statusBarHidden()
    }
}

private struct ZoomablePhoto: View {
    let source: PhoneImageSource?
    let placeholder: UIImage?
    @Binding var dismissDrag: CGFloat
    let onClose: () -> Void
    @State private var image: UIImage?
    @State private var failed = false
    @State private var isZoomed = false

    var body: some View {
        Group {
            if let shown = image ?? placeholder {
                ZoomingImage(image: shown, isZoomed: $isZoomed)
                    .offset(y: dismissDrag)
                    // Pulling down closes the viewer only when the photo isn't zoomed in; zoomed,
                    // a drag pans the photo instead.
                    .simultaneousGesture(isZoomed ? nil : pullToClose)
            } else if failed {
                ContentUnavailableView(
                    "No photo", systemImage: "photo",
                    description: Text("The photo couldn't be loaded. It may no longer be in your library.")
                )
                .foregroundStyle(.white)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            guard image == nil, let source else { return }
            image = await source.load()
            failed = image == nil
        }
    }

    /// Pulling an unzoomed photo down closes the viewer, as in Photos. Sideways swipes still turn pages.
    private var pullToClose: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard value.translation.height > 0, value.translation.height > abs(value.translation.width) else { return }
                dismissDrag = value.translation.height
            }
            .onEnded { value in
                if dismissDrag > 120 || value.predictedEndTranslation.height > 400 && dismissDrag > 0 {
                    onClose()
                } else {
                    withAnimation(.snappy) { dismissDrag = 0 }
                }
            }
    }
}

/// A photo in the system's zooming scroll view, the one Photos uses: pinch zooms around your
/// fingers, a zoomed photo pans with momentum and bounces at its edges, and a double tap zooms into
/// the spot you tapped, or back out.
private struct ZoomingImage: UIViewRepresentable {
    let image: UIImage
    @Binding var isZoomed: Bool

    func makeUIView(context: Context) -> ZoomingScrollView {
        let view = ZoomingScrollView()
        view.onZoomChange = { zoomed in
            if zoomed != isZoomed { isZoomed = zoomed }
        }
        view.setImage(image)
        return view
    }

    func updateUIView(_ view: ZoomingScrollView, context: Context) {
        // The full photo replaces the small preview once it loads.
        if view.imageView.image !== image { view.setImage(image) }
    }
}

final class ZoomingScrollView: UIScrollView, UIScrollViewDelegate {
    let imageView = UIImageView()
    var onZoomChange: ((Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        maximumZoomScale = 6
        bouncesZoom = true
        backgroundColor = .clear
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setImage(_ image: UIImage) {
        imageView.image = image
        zoomScale = 1
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // At 1x the photo fits the screen. Zooming scales from there.
        if zoomScale == 1, let image = imageView.image, bounds.width > 0, bounds.height > 0 {
            let fit = min(bounds.width / image.size.width, bounds.height / image.size.height)
            let size = CGSize(width: image.size.width * fit, height: image.size.height * fit)
            if imageView.bounds.size != size {
                imageView.frame = CGRect(origin: .zero, size: size)
                contentSize = size
            }
        }
        centerImage()
    }

    /// Keeps a photo smaller than the screen in the middle, rather than stuck to the top left.
    private func centerImage() {
        let horizontal = max((bounds.width - contentSize.width) / 2, 0)
        let vertical = max((bounds.height - contentSize.height) / 2, 0)
        contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
        onZoomChange?(zoomScale > 1.01)
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: true)
        } else {
            // Zooms into the spot you tapped, as Photos does.
            let point = recognizer.location(in: imageView)
            let scale: CGFloat = 3
            let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}

/// Changes an event here and in Calendar. Your edit counts as checking it.
