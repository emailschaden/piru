// A skin's preview card on Android when the card is not the live one (patch 0042 calls it from
// SkinPreviewCard). iOS photographs the real Journal in each skin with an ImageRenderer, which
// Android has no counterpart for here, so the card draws the skin's own colors as a sketch of a
// journal: its ground, its title color, three cards with their edge, the four semantic accents
// and an accent button. Everything reads `skin` directly, never `Theme`, which answers for the
// skin the app is wearing rather than the one on the card.

import SwiftUI

struct SkinPreviewSwatch: View {
    let skin: Skin

    var body: some View {
        let palette = skin.palette
        ZStack(alignment: .topLeading) {
            skin.background
            VStack(alignment: .leading, spacing: 20) {
                Text("Journal")
                    .font(.system(size: 34, weight: .bold, design: skin.fontDesign ?? .default))
                    .foregroundStyle(palette.titleFill)
                ForEach(0 ..< 3, id: \.self) { row in
                    card(palette: palette, row: row)
                }
                HStack(spacing: 12) {
                    ForEach(SemanticRole.allCases, id: \.self) { role in
                        Circle()
                            .fill(palette.semantic(role, .accent))
                            .frame(width: 22, height: 22)
                    }
                }
                Capsule()
                    .fill(palette.accent)
                    .frame(width: 180, height: 48)
                    .overlay {
                        Capsule()
                            .fill(palette.onAccent)
                            .frame(width: 96, height: 10)
                    }
            }
            .padding(.horizontal, 20)
            .padding(.top, 64)
        }
        .accessibilityHidden(true)
    }

    private func card(palette: SkinPalette, row: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return HStack(spacing: 14) {
            Circle()
                .fill(palette.accent)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 10) {
                Capsule()
                    .fill(palette.secondaryLabel)
                    .frame(width: CGFloat(170 - row * 30), height: 12)
                Capsule()
                    .fill(palette.eyebrow)
                    .frame(width: CGFloat(110 + row * 20), height: 10)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(palette.cardBackground, in: shape)
        .overlay { shape.stroke(palette.stroke, lineWidth: 1) }
    }
}
