import SwiftUI
import UIKit

/// The first still page: the photo settles, two lines say what this is.
struct OBOpeningPage: View {
    @Environment(\.ob) private var m
    @Environment(\.obTone) private var tone
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var photo: UIImage?
    @State private var isSettled = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            backdrop
            wordmark
            OBPageBody {
                Spacer(minLength: 0)
                line("No more tomorrows.", item: 1)
                line("This time, show up.", item: 2)
                OBParagraph("GymLock gets you there when motivation fades.", item: 3)
                    .padding(.top, m.r(1.4))
                    .padding(.bottom, m.r(1))
            }
        }
        .onAppear {
            load()
            withAnimation(.ob(3.2)) { isSettled = true }
        }
    }

    private func line(_ text: String, item: Int) -> some View {
        let style = OBTextStyle(size: 3.45, maxLines: 1, minimumSize: 2.4)
        return OBHeadline(text, style: style, item: nil)
            .obItem(item)
    }

    private var wordmark: some View {
        Text("GymLock")
            .font(.ob(m.r(2), 700))
            .tracking(-0.02 * m.r(2))
            .foregroundStyle(tone.text)
            .obItem(0)
            .padding(.leading, m.r(2.6))
            .padding(.top, m.safeTop + m.r(2))
    }

    /// The top two thirds. The shade scales with the picture, so its foot
    /// always meets the page's own colour.
    private var backdrop: some View {
        let width = m.size.width
        let height = m.size.height * 0.66
        return ZStack(alignment: .topLeading) {
            if let photo { picture(photo, width: width, height: height) }
            shade.frame(width: width, height: height + 2)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .scaleEffect(calm || isSettled ? 1 : 1.32)
        .accessibilityHidden(true)
    }

    /// Fills the box, keeping the point at 56% by 30% in view.
    private func picture(_ image: UIImage, width: CGFloat, height: CGFloat) -> some View {
        let natural = image.size
        let scale = max(width / max(natural.width, 1), height / max(natural.height, 1))
        let drawnWidth = natural.width * scale
        let drawnHeight = natural.height * scale
        return Image(uiImage: image)
            .resizable()
            .frame(width: drawnWidth, height: drawnHeight)
            .offset(x: (width - drawnWidth) * 0.56, y: (height - drawnHeight) * 0.30)
            .frame(width: width, height: height, alignment: .topLeading)
            .clipped()
    }

    private var shade: some View {
        let ground = OBTone.dark.background
        return LinearGradient(
            stops: [
                Gradient.Stop(color: ground.opacity(0.55), location: 0),
                Gradient.Stop(color: ground.opacity(0), location: 0.24),
                Gradient.Stop(color: ground.opacity(0), location: 0.52),
                Gradient.Stop(color: ground, location: 0.99),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private func load() {
        guard photo == nil, let path = Bundle.main.path(forResource: "ob_open", ofType: "jpg") else { return }
        photo = UIImage(contentsOfFile: path)
    }
}
