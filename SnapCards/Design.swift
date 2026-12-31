import SwiftUI
import UIKit

extension Color {
    static let paper = adaptive(0xFAF7F3, 0x151D19)
    static let panel = adaptive(0xFFF9EF, 0x26322C)
    static let ink = adaptive(0x263B30, 0xFAF3E6)
    static let forest = adaptive(0x244E3D, 0xA1D6BA)
    static let coral = adaptive(0xA93452, 0xFF9CAC)

    static let brand = Color(red: 36/255, green: 78/255, blue: 61/255)
    static let cardInk = Color(red: 67/255, green: 39/255, blue: 24/255)
    static let rose = Color(red: 186/255, green: 79/255, blue: 100/255)
    static let petal = Color(red: 198/255, green: 94/255, blue: 112/255)

    static func banner(_ index: Int) -> Color {
        let choices: [Color] = [.brand, .rose, adaptive(0x20645C, 0x245F57),
                                adaptive(0x754368, 0x673C5C), adaptive(0x80492E, 0x72472C),
                                adaptive(0x335778, 0x345471)]
        return choices.indices.contains(index) ? choices[index] : .brand
    }

    static func deck(_ index: Int) -> Color {
        let choices: [Color] = [.forest, .coral, adaptive(0x12675D, 0x81D4C4),
                                adaptive(0x754368, 0xE3B0DA), adaptive(0x80492E, 0xFFC19C),
                                adaptive(0x335778, 0xA4CBE7)]
        return choices.indices.contains(index) ? choices[index] : .forest
    }

    private static func adaptive(_ day: Int, _ night: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

struct PaperBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Color.paper
            .overlay {
                ArtImage(.paperGrain).scaledToFill()
                    .opacity(scheme == .dark ? 0.11 : 0.88)
                    .blendMode(scheme == .dark ? .overlay : .normal)
            }
            .clipped().ignoresSafeArea()
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct PaperSurface: View {
    @Environment(\.colorScheme) private var scheme
    var tint: Color = .panel
    var radius: CGFloat = 18

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Color.panel
            .overlay(tint)
            .overlay {
                ArtImage(.cardStock).scaledToFill()
                    .opacity(scheme == .dark ? 0.16 : 0.54)
                    .blendMode(scheme == .dark ? .overlay : .multiply)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.ink.opacity(0.09), lineWidth: 0.8))
            .shadow(color: Color.cardInk.opacity(scheme == .dark ? 0 : 0.11), radius: 5, y: 3)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension View {
    func tile(_ color: Color = .panel, padding: CGFloat = 16) -> some View {
        self.padding(padding).background { PaperSurface(tint: color) }
    }

    func paperSurface(radius: CGFloat) -> some View {
        background { PaperSurface(radius: radius) }
    }
}

struct Ring: View {
    let value: Double
    let color: Color
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.16), lineWidth: 4)
            Circle().trim(from: 0, to: value)
                .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(value, format: .percent.precision(.fractionLength(0)))
                .font(.caption2.bold().monospacedDigit()).minimumScaleFactor(0.55).lineLimit(1)
                .padding(3)
        }
        .frame(width: 44, height: 44).foregroundStyle(color)
        .accessibilityLabel(L("卡组进度"))
        .accessibilityValue(Text(value, format: .percent))
    }
}

struct BlankSlate: View {
    let title: String
    var body: some View {
        VStack(spacing: 12) {
            ArtImage(.cardFan).scaledToFit().frame(width: 144, height: 104)
                .shadow(color: .cardInk.opacity(0.2), radius: 5, y: 5)
            Text(title).font(.headline).multilineTextAlignment(.center).foregroundStyle(Color.ink)
        }
        .frame(maxWidth: .infinity).padding()
    }
}

struct SpringPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed && !reduce ? 0.965 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(reduce ? nil : .spring(duration: 0.26, bounce: 0.35), value: configuration.isPressed)
    }
}
