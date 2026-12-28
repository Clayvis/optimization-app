import ImageIO
import SwiftUI

/// Selecting a port previews its scenery without moving the ship or logging a day.
struct VoyageMapView: View {
    let progress: GrandLineProgress
    @State private var selection: VoyageIsland?
    @ScaledMetric(relativeTo: .caption) private var stopWidth: CGFloat = 108

    private var port: VoyageIsland { selection ?? progress.currentIsland }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            PortGuide(island: port, daysAtSea: progress.inputs.daysAtSea,
                      current: port == progress.currentIsland)
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(GrandLineProgress.islands) { island in
                            islandStop(island)
                                .frame(width: stopWidth)
                                .id(island.id)
                        }
                    }
                    .background(alignment: .topLeading) { route }
                }
                .onAppear { reader.scrollTo(port.id, anchor: .center) }
                .onChange(of: progress.currentIsland) { _, island in
                    selection = nil
                    reader.scrollTo(island.id, anchor: .center)
                }
                .onChange(of: selection) { _, _ in reader.scrollTo(port.id, anchor: .center) }

                HStack {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityIdentifier("grandLine.voyage.caption")
                    Spacer(minLength: 0)
                    Button {
                        selection = nil
                        reader.scrollTo(progress.currentIsland.id, anchor: .center)
                    } label: {
                        Image(systemName: "location.fill")
                            .frame(width: 44, height: 44)
                            .background(Theme.inkSunken, in: Circle())
                    }
                    .accessibilityLabel("Return to ship")
                    .accessibilityIdentifier("grandLine.voyage.center")
                }
            }
        }
    }

    private var route: some View {
        let length = CGFloat(GrandLineProgress.islands.count - 1) * stopWidth
        let traveled = stopWidth * (CGFloat(progress.islandIndex) + CGFloat(progress.legProgress))
        return Line()
            .stroke(Theme.textTertiary, style: StrokeStyle(lineWidth: 2, dash: [5, 5]))
            .frame(width: length, height: 3)
            .overlay(alignment: .leading) {
                Rectangle().fill(Theme.kin).frame(width: min(length, traveled))
            }
            .padding(.leading, stopWidth / 2)
            .padding(.top, 29)
    }

    private func islandStop(_ island: VoyageIsland) -> some View {
        let reached = island.daysNeeded <= progress.inputs.daysAtSea
        let isShip = island == progress.currentIsland
        return Button {
            selection = island
        } label: {
            VStack(spacing: 4) {
                Group {
                    if isShip {
                        SpriteAnimationView(slot: .shipSail)
                            .frame(width: 58, height: 58)
                    } else {
                        Image(systemName: reached ? "flag.fill" : "mappin")
                            .font(.headline)
                            .foregroundStyle(island == port ? Color.white : Theme.textSecondary)
                            .frame(width: 34, height: 34)
                            .background(island == port ? Theme.kurenaiDeep : Theme.inkSunken, in: Circle())
                    }
                }
                .frame(height: 60)
                Text(island.name)
                    .font(.caption.weight(island == port ? .bold : .medium))
                    .foregroundStyle(island == port ? Theme.kurenai : Theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(island.daysNeeded == 0 ? "Start" : "Day \(island.daysNeeded)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(island.name), \(island.sea), day \(island.daysNeeded)")
        .accessibilityValue(isShip ? "Current port" : reached ? "Visited" : "Ahead")
        .accessibilityAddTraits(island == port ? .isSelected : [])
        .accessibilityIdentifier("grandLine.port.\(island.daysNeeded)")
    }

    private var caption: String {
        let days = progress.inputs.daysAtSea
        let atSea = days == 1 ? String(localized: "1 day at sea") : String(localized: "\(days) days at sea")
        guard let next = progress.nextIsland else {
            return String(localized: "\(atSea). You reached \(progress.currentIsland.name).")
        }
        let left = next.daysNeeded - days
        let more = left == 1 ? String(localized: "1 more day") : String(localized: "\(left) more days")
        return String(localized: "\(atSea), docked at \(progress.currentIsland.name). \(more) to \(next.name).")
    }
}

/// A horizontal line across the middle of its frame.
private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}


private struct PortGuide: View {
    let island: VoyageIsland
    let daysAtSea: Int
    let current: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var visitor: PortVisitor?
    private let assets = GrandLineAssets.shared

    private var marker: String {
        if current { return String(localized: "Current port") }
        return island.daysNeeded <= daysAtSea ? String(localized: "Visited") : String(localized: "Ahead")
    }

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 5) {
                Text(marker.uppercased())
                    .font(.caption2.bold()).tracking(1.2)
                    .foregroundStyle(SeaPalette.treasureGoldLight)
                Text(island.name)
                    .font(.system(.title3, design: .serif, weight: .black))
                Text(island.sea).font(.caption.weight(.medium))
                if let visitor, visitor.day == island.daysNeeded {
                    Label(visitor.name, systemImage: "person.fill")
                        .font(.caption.bold())
                        .padding(.top, 4)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(.white)
            .padding(.trailing, stacked ? 0 : 122)
            .padding(.bottom, stacked ? 120 : 0)
            .padding(Theme.Space.m)
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .leading)
            .background {
                PortBackdrop(scenery: island.scenery)
                    .overlay {
                        LinearGradient(colors: [SeaPalette.navy, SeaPalette.navy.opacity(0.8), .clear],
                                       startPoint: stacked ? .top : .leading,
                                       endPoint: stacked ? .bottom : .trailing)
                    }
            }
            if let visitor, visitor.day == island.daysNeeded {
                Image(uiImage: visitor.portrait)
                    .resizable().interpolation(.none).scaledToFit()
                    .frame(width: 114, height: 118, alignment: .bottom)
                    .padding(.trailing, 10).padding(.bottom, 10)
                    .accessibilityHidden(true)
            } else {
                DeckSprite(slot: current ? .captainIdle : .flagWave, size: 88)
                    .padding(.trailing, 12).padding(.bottom, 8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("grandLine.portGuide")
        .task(id: "\(island.daysNeeded)-\(assets.generation)") {
            let day = island.daysNeeded
            guard let guide = assets.fileURL("visitors.json", in: GrandLineAssets.mediaFolder) else {
                visitor = nil
                return
            }
            let arrival = await PortVisitor.load(day: day, guide: guide)
            if !Task.isCancelled { visitor = arrival }
        }
    }
}

/// One still from an optional owner-supplied RGB sprite sheet. The manifest
/// and the untouched sheets stay together in Media. Only the selected port's
/// texture is kept in memory. A missing or invalid entry uses the flag.
struct PortVisitor: Sendable {
    let day: Int
    let name: String
    let portrait: UIImage

    private struct Frame: Decodable {
        let name: String
        let x, y, width, height: Int
    }

    @concurrent
    static func load(day: Int, guide: URL) async -> PortVisitor? {
        let sheet = guide.deletingLastPathComponent().appendingPathComponent("visitor_\(day).png")
        do {
            guard let length = try guide.resourceValues(forKeys: [.fileSizeKey]).fileSize, length <= 32_768,
                  let frame = try JSONDecoder().decode([String: Frame].self, from: Data(contentsOf: guide))[String(day)],
                  !frame.name.isEmpty, frame.name.count <= 48,
                  (1...512).contains(frame.width), (1...512).contains(frame.height),
                  let source = CGImageSourceCreateWithURL(sheet as CFURL, nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = info[kCGImagePropertyPixelWidth] as? Int, w <= 4096,
                  let h = info[kCGImagePropertyPixelHeight] as? Int, h <= 4096,
                  frame.x >= 0, frame.x <= w - frame.width, frame.y >= 0, frame.y <= h - frame.height,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let region = image.cropping(to: CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)),
                  let portrait = keyedTexture(region) else { return nil }
            return PortVisitor(day: day, name: frame.name, portrait: UIImage(cgImage: portrait))
        } catch {
            return nil
        }
    }

    /// The top-left texel of each cell is the transparent color. Draw in a
    /// common pixel format so both RGB and RGBA source sheets are supported.
    private static func keyedTexture(_ cell: CGImage) -> CGImage? {
        let w = cell.width, h = cell.height
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(cell, in: CGRect(x: 0, y: 0, width: w, height: h))
        let pixels = data.bindMemory(to: UInt32.self, capacity: w * h)
        let key = pixels[0]
        for i in 0..<(w * h) where pixels[i] == key { pixels[i] = 0 }
        return context.makeImage()
    }
}
