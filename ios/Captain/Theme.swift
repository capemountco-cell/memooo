import SwiftUI

/// Captain's look on iPhone: pale stone, near-black type, taupe headings.
/// Colour never stands alone: speaker names are always written out.
enum Theme {
    static let page = Color(hex: 0xF1F1EF)
    static let frame = Color(hex: 0xE9E8E5)
    static let card = Color(hex: 0xF8F8F6)
    static let chip = Color(hex: 0xE6E5E1)
    static let line = Color(hex: 0xDCDAD6)
    static let ink = Color(hex: 0x141414)
    static let soft = Color(hex: 0x3D3834)
    static let muted = Color(hex: 0x665E58)
    static let taupe = Color(hex: 0x6D655F)
    static let button = Color(hex: 0x1C1A18)
    static let buttonInk = Color(hex: 0xF4F4F2)
    static let rec = Color(hex: 0xC2533A)

    /// Soft tint and dark ink per speaker, the same family as the Mac app.
    static func speaker(_ name: String) -> (tint: Color, ink: Color) {
        let tones: [(UInt32, UInt32)] = [
            (0xF2E6DF, 0x7A4329), // clay
            (0xE3E8EF, 0x34506E), // slate
            (0xECE4EC, 0x5E4366), // plum
            (0xF1EBD9, 0x6B5420), // ochre
            (0xE6E5E1, 0x3D3834), // stone
        ]
        let number = Int(name.split(separator: " ").last ?? "") ?? abs(name.hashValue)
        let tone = tones[(max(number, 1) - 1) % tones.count]
        return (Color(hex: tone.0), Color(hex: tone.1))
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Small, spaced capitals for labels, as in the Mac app.
struct Label11: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .medium))
            .tracking(1.1)
            .foregroundStyle(Theme.muted)
    }
}

struct SpeakerChip: View {
    let name: String
    var body: some View {
        let tone = Theme.speaker(name)
        HStack(spacing: 6) {
            Circle().fill(tone.ink.opacity(0.7)).frame(width: 6, height: 6)
            Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(tone.ink)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(tone.tint, in: Capsule())
    }
}
