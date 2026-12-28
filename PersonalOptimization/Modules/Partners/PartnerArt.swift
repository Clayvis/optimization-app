import SwiftUI

enum PartnerArt {
    static let homes: [CGImage?] = {
        let sheet = UIImage(named: "PartnerHomes")?.cgImage
        let y = [0, 417, 835, 1254]
        return (0..<6).map { index in
            let row = index / 2
            return sheet?.cropping(to: CGRect(x: 2 + (index % 2) * 627, y: y[row] + 2,
                                              width: 623, height: y[row + 1] - y[row] - 4))
        }
    }()
    static let items: [CGImage?] = {
        let sheet = UIImage(named: "PartnerItems")?.cgImage
        let cols = [0, 313, 623, 937, 1254]
        let rows = [0, 312, 610, 931, 1254]
        return (0..<16).map { index in
            let x = index % 4
            let y = index / 4
            return sheet?.cropping(to: CGRect(x: cols[x], y: rows[y], width: cols[x+1] - cols[x], height: rows[y+1] - rows[y]))
        }
    }()

    static func item(_ id: Int, _ size: CGFloat) -> some View {
        Group {
            if let image = items[id] {
                Image(decorative: image, scale: 1).resizable().interpolation(.none).scaledToFit()
            } else { Image(systemName: "sparkles") }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    static func house(_ stage: Int, sea: Bool) -> String {
        let names = sea ? ["Sunrise skiff", "Coral caravel", "Starlight galleon"] :
            ["Maple retreat", "Cedar hall", "Moonrise castle"]
        return names[stage]
    }
}

struct PartnerScene: View {
    var level: Int
    var sea: Bool
    var suited = false
    var victory = false
    var reaction = 0
    var still = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.mascotReducedMotion) private var appReduce
    @Environment(\.artworkPaused) private var paused
    private var stage: Int { level >= 8 ? 2 : level >= 3 ? 1 : 0 }

    var body: some View {
        Color.clear.aspectRatio(1.51, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    let w = proxy.size.width
                    let h = proxy.size.height
                    let animate = !reduce && !appReduce && !paused && !still
                    ZStack {
                        if let art = PartnerArt.homes[stage * 2 + (sea ? 1 : 0)] {
                            Image(decorative: art, scale: 1).resizable().interpolation(.none)
                        }
                        if level >= 2 {
                            DojoItem.lantern.icon(w * 0.10).position(x: w * 0.09, y: h * 0.69)
                            DojoItem.lantern.icon(w * 0.10).position(x: w * 0.91, y: h * 0.69)
                        }
                        if level >= 4 { DojoItem.weights.icon(w * 0.14).position(x: w * 0.13, y: h * 0.86) }
                        if level >= 6 { DojoItem.cup.icon(w * 0.14).position(x: w * 0.88, y: h * 0.84) }
                        ForEach([false, true], id: \.self) { right in
                            Ellipse().fill(.black.opacity(0.32)).frame(width: w * 0.20, height: h * 0.05)
                                .position(x: w * (right ? 0.66 : 0.34), y: h * 0.885)
                            actor(right: right, size: w * 0.24, animate: animate)
                                .frame(width: w * 0.24, height: w * 0.24)
                                .phaseAnimator([false, true], trigger: reaction) { view, moving in
                                    view.offset(x: moving && animate ? w * (right ? -0.06 : 0.06) : 0,
                                                y: moving && animate ? -10 : 0)
                                } animation: { _ in animate ? .spring(duration: 0.28) : nil }
                                .position(x: w * (right ? 0.66 : 0.34), y: h * 0.725)
                        }
                        if victory {
                            PartnerArt.item(6, w * 0.15).position(x: w * 0.5, y: h * 0.82)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(PartnerArt.house(stage, sea: sea)), level \(level). Two partners together.")
    }

    @ViewBuilder
    private func actor(right: Bool, size: CGFloat, animate: Bool) -> some View {
        if sea {
            let slot: SpriteSlot = right ? .crew(.navigator) : (victory ? .captainVictory : .captainIdle)
            if !suited && !GrandLineAssets.shared.frames(for: slot).isEmpty {
                if animate { SpriteAnimationView(slot: slot) }
                else if let first = GrandLineAssets.shared.frames(for: slot).first {
                    Image(uiImage: first).resizable().interpolation(.none).scaledToFit()
                }
            } else { PartnerArt.item((suited ? 14 : 12) + (right ? 1 : 0), size) }
        } else if suited { PartnerArt.item(right ? 10 : 11, size) }
        else if right { PartnerArt.item(victory ? 9 : 8, size) }
        else { KohakuSprite(pose: victory ? .celebrating : .training) }
    }
}

#Preview {
    VStack {
        PartnerScene(level: 1, sea: false)
        PartnerScene(level: 8, sea: true, suited: true, victory: true)
    }.padding()
}
