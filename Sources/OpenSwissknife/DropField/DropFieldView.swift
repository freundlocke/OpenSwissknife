import AppKit
import Observation
import SwiftUI

/// What the cursor is over while dragging.
enum FieldTarget: Equatable {
    case cancel
    case item(String)
}

@MainActor
@Observable
final class FieldModel {
    var content = FieldContent()
    var target: FieldTarget?
    var expanded = false
    /// Drives the pop-in; the panel itself appears instantly.
    var visible = false

    func item(_ id: String) -> FieldItem? {
        (content.main + content.groups.flatMap { $0 }).first { $0.id == id }
    }
}

/// Geometry shared by the view (drawing) and the controller (window size, hit testing).
/// Origin top left, like SwiftUI; the drop view is flipped to match.
enum FieldLayout {
    /// Transparent room around the glass for its soft shadow.
    static let margin: CGFloat = 26
    static let inset = Theme.inset
    static let gap = Theme.gap
    static let tile = CGSize(width: 100, height: 84)
    /// Advanced tiles: three rows exactly as tall as the 2×2 grid.
    static let small = CGSize(width: 84, height: (tile.height * 2 - gap) / 3)
    static let rows = 3
    static let groupGap: CGFloat = 16
    static let stripWidth: CGFloat = 34
    /// Centre circle (cancel), and how far the tiles keep clear of it.
    static let hole: CGFloat = 19
    static var knockout: CGFloat { hole + gap }
    static let radiusSmall: CGFloat = 12

    static var grid: CGRect {
        CGRect(x: margin + inset, y: margin + inset, width: tile.width * 2 + gap, height: tile.height * 2 + gap)
    }

    static var center: CGPoint { CGPoint(x: grid.midX, y: grid.midY) }
    static var stripRect: CGRect { CGRect(x: grid.maxX + gap, y: grid.minY, width: stripWidth, height: grid.height) }

    /// A big tile: where it sits, and which half of its row (nil: it has the row to itself).
    struct MainTile<Item> {
        let item: Item
        let rect: CGRect
        let row: Int
        let column: Int?
    }

    /// The big tiles for `rows`: two in a row sit side by side, a lone one spans the row.
    /// `origin` is the grid's top left (the field's, or the editor's in Settings).
    static func mainTiles<Item>(_ rows: [[Item]], origin: CGPoint = grid.origin) -> [MainTile<Item>] {
        let width = tile.width * 2 + gap
        var tiles: [MainTile<Item>] = []
        for (r, row) in rows.prefix(2).enumerated() {
            let y = origin.y + (r == 0 ? 0 : tile.height + gap)
            if row.count == 1 {
                tiles.append(MainTile(item: row[0], rect: CGRect(x: origin.x, y: y, width: width, height: tile.height), row: r, column: nil))
            } else {
                for (c, item) in row.prefix(2).enumerated() {
                    let x = origin.x + (c == 0 ? 0 : tile.width + gap)
                    tiles.append(MainTile(item: item, rect: CGRect(x: x, y: y, width: tile.width, height: tile.height), row: r, column: c))
                }
            }
        }
        return tiles
    }

    /// Nudges a tile's icon and label away from the centre circle; a lone tile has the
    /// circle in the middle of its inner edge, so it moves further up or down.
    static func contentOffset(row: Int, column: Int?) -> CGSize {
        let x: CGFloat = column.map { $0 == 0 ? -4 : 4 } ?? 0
        let y: CGFloat = column == nil ? 8 : 3
        return CGSize(width: x, height: row == 0 ? -y : y)
    }

    /// Top left, top right, bottom left, bottom right (the standard 2×2 grid).
    static var mainRects: [CGRect] {
        let g = grid
        return [
            CGRect(x: g.minX, y: g.minY, width: tile.width, height: tile.height),
            CGRect(x: g.maxX - tile.width, y: g.minY, width: tile.width, height: tile.height),
            CGRect(x: g.minX, y: g.maxY - tile.height, width: tile.width, height: tile.height),
            CGRect(x: g.maxX - tile.width, y: g.maxY - tile.height, width: tile.width, height: tile.height),
        ]
    }

    /// Advanced tiles fill columns top to bottom; every group starts a new column.
    static func advancedRects(_ groups: [[FieldItem]]) -> [(item: FieldItem, rect: CGRect, column: Int)] {
        var result: [(FieldItem, CGRect, Int)] = []
        var x = stripRect.minX
        var column = 0
        for group in groups {
            for (index, item) in group.enumerated() {
                let col = index / rows
                let row = index % rows
                let rect = CGRect(
                    x: x + CGFloat(col) * (small.width + gap),
                    y: grid.minY + CGFloat(row) * (small.height + gap),
                    width: small.width, height: small.height
                )
                result.append((item, rect, column + col))
            }
            let columns = (group.count + rows - 1) / rows
            x += CGFloat(columns) * (small.width + gap) - gap + groupGap
            column += columns
        }
        return result
    }

    static func advancedWidth(_ groups: [[FieldItem]]) -> CGFloat {
        let columns = groups.map { ($0.count + rows - 1) / rows }
        let total = columns.reduce(0, +)
        guard total > 0 else { return stripWidth }
        return CGFloat(total) * small.width + CGFloat(total - columns.count) * gap + CGFloat(columns.count - 1) * groupGap
    }

    /// The visible glass.
    static func fieldRect(expanded: Bool, content: FieldContent) -> CGRect {
        let right: CGFloat = content.hasAdvanced ? gap + (expanded ? advancedWidth(content.groups) : stripWidth) : 0
        return CGRect(x: margin, y: margin, width: inset * 2 + grid.width + right, height: inset * 2 + grid.height)
    }

    static func panelSize(expanded: Bool, content: FieldContent) -> CGSize {
        let field = fieldRect(expanded: expanded, content: content)
        return CGSize(width: field.width + margin * 2, height: field.height + margin * 2)
    }

    /// Generous hit testing: gaps count to the nearest tile, the centre circle cancels.
    static func target(at point: CGPoint, expanded: Bool, content: FieldContent) -> FieldTarget? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        if hypot(dx, dy) <= knockout { return .cancel }
        if grid.insetBy(dx: -gap, dy: -gap).contains(point) {
            let row = content.rows.indices.contains(dy < 0 ? 0 : 1) ? content.rows[dy < 0 ? 0 : 1] : []
            switch row.count {
            case 1: return .item(row[0].id)
            case 2: return .item(row[dx < 0 ? 0 : 1].id)
            default: return nil
            }
        }
        guard expanded else { return nil }
        for entry in advancedRects(content.groups) where entry.rect.insetBy(dx: -gap / 2 - 1, dy: -gap / 2 - 1).contains(point) {
            return .item(entry.item.id)
        }
        return nil
    }

    /// Close enough to the › strip to open the advanced tools.
    static func wantsExpansion(at point: CGPoint, content: FieldContent) -> Bool {
        content.hasAdvanced && point.x >= stripRect.minX - 12 && point.y > grid.minY - 30 && point.y < grid.maxY + 30
    }
}

// MARK: - View

struct DropFieldView: View {
    let model: FieldModel

    var body: some View {
        let content = model.content
        let expanded = model.expanded
        let field = FieldLayout.fieldRect(expanded: expanded, content: content)
        let collapsed = FieldLayout.panelSize(expanded: false, content: content)
        let center = FieldLayout.center

        ZStack(alignment: .topLeading) {
            FieldGlass()
                .frame(width: field.width, height: field.height)
                .offset(x: field.minX, y: field.minY)

            ForEach(FieldLayout.mainTiles(content.rows), id: \.item.id) { tile in
                let rect = tile.rect
                FieldTile(
                    item: tile.item, big: true, highlighted: model.target == .item(tile.item.id),
                    shape: MainTileShape(rect: rect, center: center, radius: Theme.radiusTile, knockout: FieldLayout.knockout),
                    contentOffset: FieldLayout.contentOffset(row: tile.row, column: tile.column)
                )
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
            }

            CenterHole(active: model.target == .cancel)
                .frame(width: FieldLayout.hole * 2, height: FieldLayout.hole * 2)
                .offset(x: center.x - FieldLayout.hole, y: center.y - FieldLayout.hole)

            if content.hasAdvanced && !expanded {
                let strip = FieldLayout.stripRect
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: strip.width, height: strip.height)
                    .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous))
                    .offset(x: strip.minX, y: strip.minY)
                    .transition(.opacity.animation(.easeOut(duration: 0.12)))
            }

            if expanded {
                ForEach(FieldLayout.advancedRects(content.groups), id: \.item.id) { entry in
                    FieldTile(
                        item: entry.item, big: false, highlighted: model.target == .item(entry.item.id),
                        shape: RoundedRectangle(cornerRadius: FieldLayout.radiusSmall, style: .continuous)
                    )
                    .frame(width: entry.rect.width, height: entry.rect.height)
                    .offset(x: entry.rect.minX, y: entry.rect.minY)
                    .transition(
                        .opacity.combined(with: .scale(scale: 0.86, anchor: .leading))
                            .animation(.spring(response: 0.32, dampingFraction: 0.8).delay(Double(entry.column) * 0.025))
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .scaleEffect(model.visible ? 1 : 0.86, anchor: UnitPoint(x: center.x / collapsed.width, y: center.y / collapsed.height))
        .opacity(model.visible ? 1 : 0)
        .foregroundStyle(Theme.text)
    }
}

/// Blur + tint with a crisp edge and a faint rim of light, over a soft shadow that is
/// drawn only outside the outline (a plain shadow would darken the see-through glass).
private struct FieldGlass: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusOuter, style: .continuous)
        ZStack {
            VisualEffectView()
            Color(nsColor: Theme.glassTint)
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            )
        }
        .background {
            shape
                .fill(.black)
                .shadow(color: Theme.notchShadow, radius: 12, y: 6)
                .mask { OutsideOf(cornerRadius: Theme.radiusOuter).fill(style: FillStyle(eoFill: true)) }
                .allowsHitTesting(false)
        }
    }
}

/// Everything around a rounded rectangle (even-odd), for shadows that stay outside it.
private struct OutsideOf: Shape {
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -60, dy: -60))
        path.addRoundedRect(in: rect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius), style: .continuous)
        return path
    }
}

/// A grid tile with the centre circle cut out of its inner corner. Also drawn by the layout
/// editor in Settings.
struct MainTileShape: Shape {
    /// The tile's and the circle's position in field coordinates.
    let rect: CGRect
    let center: CGPoint
    let radius: CGFloat
    let knockout: CGFloat

    func path(in bounds: CGRect) -> Path {
        let tile = Path(roundedRect: bounds, cornerRadius: radius, style: .continuous)
        let local = CGPoint(x: center.x - rect.minX + bounds.minX, y: center.y - rect.minY + bounds.minY)
        let hole = Path(ellipseIn: CGRect(x: local.x - knockout, y: local.y - knockout, width: knockout * 2, height: knockout * 2))
        return tile.subtracting(hole)
    }
}

private struct CenterHole: View {
    let active: Bool

    var body: some View {
        ZStack {
            Circle().fill(active ? Theme.tile : .clear)
            Circle().strokeBorder(Theme.textSecondary.opacity(active ? 0.6 : 0.3), lineWidth: 1.5)
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? Theme.text : Theme.textSecondary)
        }
        .scaleEffect(active ? 1.08 : 1)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: active)
    }
}

/// Icon (or a format name) over a small uppercase label, OpenShelf style.
/// The tile under the cursor fills with the drop field's green.
private struct FieldTile<S: Shape>: View {
    let item: FieldItem
    let big: Bool
    let highlighted: Bool
    let shape: S
    var contentOffset: CGSize = .zero

    private var accent: NSColor { Theme.accent }

    var body: some View {
        VStack(spacing: big ? 7 : 4) {
            if let glyph = item.glyph {
                Text(glyph)
                    .font(.system(size: big ? 20 : 15, weight: .semibold))
                    .tracking(-0.3)
            } else if let symbol = item.symbol {
                Image(systemName: symbol)
                    .font(.system(size: big ? 21 : 15, weight: .medium))
                    .frame(height: big ? 24 : 17)
            }
            Text(item.label.uppercased())
                .font(.system(size: big ? 10 : 8.5, weight: .semibold))
                .tracking(0.6)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .opacity(highlighted ? 1 : 0.7)
        }
        .padding(.horizontal, 4)
        .offset(contentOffset)
        .foregroundStyle(highlighted ? Theme.onSolid(accent) : Theme.text)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(highlighted ? Color(nsColor: accent) : Theme.tile))
        .scaleEffect(highlighted ? 1.04 : 1)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: highlighted)
    }
}
