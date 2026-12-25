import SwiftUI

/// A stack on the shelf: a flat folder with its files fanned out inside. The front is frosted,
/// so whatever sits behind it only shimmers through. Plain SwiftUI, no window blur needed.
struct StackFolder: View {
    let item: ShelfStore.Item
    let selected: Bool
    @Environment(\.isLifted) private var lifted
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let visibleFiles = 5
    static let shape = FolderShape(radius: Theme.radiusTile)
    /// Where the front starts, as a share of the folder's height.
    private static let frontTop: CGFloat = 0.47

    var body: some View {
        let tone = Theme.folder(for: item.id)
        let fan = FileFan(files: Array(item.files.prefix(Self.visibleFiles)), lift: lifted && !reduceMotion ? 5 : 0)
        GeometryReader { space in
            let top = (space.size.height * Self.frontTop).rounded()
            let front = UnevenRoundedRectangle(
                topLeadingRadius: Theme.radiusBlock, bottomLeadingRadius: Theme.radiusTile,
                bottomTrailingRadius: Theme.radiusTile, topTrailingRadius: Theme.radiusBlock, style: .continuous
            )
            ZStack(alignment: .top) {
                Self.shape.fill(tone.back)
                fan
                ZStack {
                    tone.back
                    fan.blur(radius: 7)
                    tone.front.opacity(0.68)
                }
                .mask { front.padding(.top, top) }
                front.strokeBorder(Theme.folderRim, lineWidth: 1).padding(.top, top)
            }
        }
        .overlay(alignment: .bottomLeading) { label }
        .clipShape(Self.shape)
        .overlay {
            // Like picture cards: the folder keeps its colour, selection is a ring (half of the
            // line falls outside and is clipped).
            if selected { Self.shape.stroke(Theme.accentColor, lineWidth: 6).clipShape(Self.shape) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stack of \(item.files.count) files, \(title)")
    }

    private var title: String { item.files.first?.url.lastPathComponent ?? "" }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .truncationMode(.middle)
            Text("\(item.files.count) files · \(Format.ago(item.added))")
                .font(.system(size: 12))
                .opacity(0.7)
                // The button to unpack sits at the end of this line.
                .padding(.trailing, 84)
        }
        .lineLimit(1)
        .foregroundStyle(Theme.text)
        .padding(Theme.tilePadding)
    }
}

/// The first few files as white cards, fanned out like a hand of cards.
private struct FileFan: View {
    private static let card = CGSize(width: 80, height: 108)

    let files: [ShelfStore.File]
    let lift: CGFloat

    var body: some View {
        // Fewer cards spread wider apart, so the fan always fills the folder.
        let step: CGFloat = switch files.count { case ...2: 72; case 3: 58; case 4: 41; default: 31 }
        ZStack(alignment: .top) {
            ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                let place = CGFloat(index) - CGFloat(files.count - 1) / 2
                FileCard(file: file)
                    .frame(width: Self.card.width, height: Self.card.height)
                    .rotationEffect(.degrees(Double(place * step) / 7))
                    .offset(x: place * step, y: 24 + pow(place * step / 68, 2) * 10 - lift)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct FileCard: View {
    let file: ShelfStore.File

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        shape.fill(.white)
            .overlay(alignment: .top) {
                if let picture = file.preview ?? file.page {
                    // Documents start at the top, that's what makes them recognisable.
                    Color.clear
                        .overlay(alignment: file.preview == nil ? .top : .center) {
                            Image(nsImage: picture).resizable().scaledToFill()
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(2)
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                        .resizable()
                        .frame(width: 48, height: 48)
                        .padding(.top, 12)
                }
            }
            // Keeps white pages apart where they overlap.
            .overlay { shape.strokeBorder(.black.opacity(0.12), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
    }
}

/// Outline of a folder with its tab at the top left.
struct FolderShape: Shape {
    var radius: CGFloat
    /// Width of the tab as a share of the folder, and how far the rest sits below it.
    var tab: CGFloat = 0.42
    var drop: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let end = rect.minX + rect.width * tab
        let shoulder = rect.minY + drop
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: end, y: rect.minY), radius: radius)
        path.addLine(to: CGPoint(x: end - 8, y: rect.minY))
        path.addCurve(to: CGPoint(x: end + 18, y: shoulder), control1: CGPoint(x: end + 5, y: rect.minY), control2: CGPoint(x: end + 5, y: shoulder))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: shoulder), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
        path.closeSubpath()
        return path
    }
}
