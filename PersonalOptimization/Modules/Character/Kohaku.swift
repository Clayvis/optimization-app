import SwiftUI
import UIKit

/// Shared by the phone, Watch and widgets. Only lightweight state strings
/// cross into WidgetKit. Each pose is a region of the original 1254px sheet.
enum KohakuPose: String, CaseIterable {
    case neutral, blink, hello, wave
    case training, recovering, tired
    case thirsty, fasting, urgent, disappointed
    case proud, celebrating, achievement, comeback

    static let asset = "Kohaku"

    var bounds: CGRect {
        switch self {
        case .neutral:      CGRect(x: 30,  y: 4,   width: 282, height: 303)
        case .blink:        CGRect(x: 344, y: 4,   width: 282, height: 303)
        case .hello:        CGRect(x: 657, y: 4,   width: 282, height: 303)
        case .wave:         CGRect(x: 942, y: 4,   width: 310, height: 303)
        case .training:     CGRect(x: 3,   y: 346, width: 353, height: 262)
        case .recovering:   CGRect(x: 398, y: 316, width: 325, height: 292)
        case .tired:        CGRect(x: 821, y: 340, width: 360, height: 268)
        case .thirsty:      CGRect(x: 15,  y: 628, width: 295, height: 291)
        case .fasting:      CGRect(x: 319, y: 625, width: 312, height: 295)
        case .urgent:       CGRect(x: 632, y: 622, width: 309, height: 298)
        case .disappointed: CGRect(x: 943, y: 672, width: 310, height: 248)
        case .proud:        CGRect(x: 3,   y: 941, width: 313, height: 297)
        case .celebrating:  CGRect(x: 328, y: 936, width: 272, height: 304)
        case .achievement:  CGRect(x: 616, y: 940, width: 302, height: 298)
        case .comeback:     CGRect(x: 924, y: 969, width: 329, height: 254)
        }
    }

    // CGImage crops share backing storage. Decode the atlas once and avoid
    // cropping or creating full-sheet SwiftUI images on every clock tick.
    private static let frames: [Self: CGImage] = {
        guard let sheet = UIImage(named: asset)?.cgImage else { return [:] }
        return Dictionary(uniqueKeysWithValues: allCases.compactMap { pose in
            sheet.cropping(to: pose.bounds).map { (pose, $0) }
        })
    }()

    var frame: CGImage? { Self.frames[self] }
}

struct KohakuSprite: View {
    let pose: KohakuPose

    var body: some View {
        if let frame = pose.frame {
            Image(decorative: frame, scale: 1)
                .resizable().interpolation(.none).scaledToFit()
        } else {
            Image(systemName: "pawprint.fill").resizable().scaledToFit()
        }
    }
}

#if os(watchOS)
struct WatchCompanion: View {
    let asset: String
    let state: String

    var body: some View {
        if asset == KohakuPose.asset {
            KohakuSprite(pose: KohakuPose(rawValue: state) ?? .neutral)
        } else {
            Image(asset).resizable().interpolation(.high).scaledToFit()
        }
    }
}
#endif
