import AcademyDeskCore
import AppKit
import SwiftUI

/// SwiftUI popover for Pen / Highlighter thickness and color options.
/// Guarantees uniform 16 pt padding on all sides and mathematically perfect `Circle()` swatches!
struct PenOptionsPopoverView: View {
    let isHighlighter: Bool
    let isDarkMode: Bool
    @State var selectedWidth: Double
    @State var selectedColor: InkColorID
    let onSelectWidth: (Double) -> Void
    let onSelectColor: (InkColorID) -> Void

    private let sizes: [(label: String, width: Double, lineHeight: CGFloat)] = [
        ("Тонкое (1.5 pt)", 1.5, 1.8),
        ("Среднее (2.5 pt)", 2.5, 3.0),
        ("Жирное (4.5 pt)", 4.5, 5.2)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !isHighlighter {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Толщина")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        ForEach(sizes, id: \.width) { item in
                            let isSelected = abs(selectedWidth - item.width) < 0.25
                            Button {
                                selectedWidth = item.width
                                onSelectWidth(item.width)
                            } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(
                                            isSelected
                                                ? Color.accentColor.opacity(isDarkMode ? 0.28 : 0.18)
                                                : Color.primary.opacity(isDarkMode ? 0.08 : 0.06)
                                        )
                                    Capsule()
                                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.85))
                                        .frame(width: 30, height: item.lineHeight)
                                }
                                .frame(width: 60, height: 30)
                                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .help(item.label)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Цвет чернил")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    ForEach(InkColorID.allCases, id: \.self) { colorID in
                        let isSelected = (selectedColor == colorID)
                        Button {
                            selectedColor = colorID
                            onSelectColor(colorID)
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(InkColorPalette.swiftUIColor(colorID, dark: isDarkMode))
                                    .frame(width: 24, height: 24)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                isSelected ? Color.accentColor : Color.primary.opacity(0.18),
                                                lineWidth: isSelected ? 2.2 : 0.8
                                            )
                                    )

                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        // High-contrast checkmark: black on all 6 light-tinted dark-mode swatches, white on light-mode swatches!
                                        .foregroundStyle(isDarkMode ? Color.black : Color.white)
                                }
                            }
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .fixedSize()
    }
}

/// SwiftUI popover for Eraser mode selection with clean 16 pt padding and circular radio indicators.
struct EraserOptionsPopoverView: View {
    @State var selectedKind: EraserKind
    let onSelectKind: (EraserKind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Режим ластика")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(EraserKind.allCases, id: \.self) { kind in
                    let isSelected = (selectedKind == kind)
                    Button {
                        selectedKind = kind
                        onSelectKind(kind)
                    } label: {
                        HStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.45), lineWidth: 1.6)
                                    .background(Circle().fill(isSelected ? Color.accentColor : Color.clear))
                                    .frame(width: 16, height: 16)
                                if isSelected {
                                    Circle()
                                        .fill(Color.white)
                                        .frame(width: 6, height: 6)
                                }
                            }
                            Text(kind.title)
                                .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 8)
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 184)
        .fixedSize()
    }
}
