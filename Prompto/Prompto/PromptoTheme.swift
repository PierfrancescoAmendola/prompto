//
//  PromptoTheme.swift
//  Prompto
//
//  Design tokens for the macOS editor and settings windows (dark, amber accent).
//

import SwiftUI

enum PromptoTheme {
    static let window = Color(hex: 0x121319)
    static let toolbar = Color(hex: 0x16171E)
    static let sidebar = Color(hex: 0x0F1015)
    static let card = Color(hex: 0x16171E)
    static let control = Color(hex: 0x1B1D25)
    static let selected = Color(hex: 0x1F2129)
    static let divider = Color(hex: 0x23252F)
    static let border = Color(hex: 0x2A2D38)
    static let dashed = Color(hex: 0x343846)

    static let textPrimary = Color(hex: 0xF2F3F5)
    static let textBody = Color(hex: 0xE6E7EB)
    static let textSecondary = Color(hex: 0xA3A7B3)
    static let textTertiary = Color(hex: 0x7C8190)

    static let accent = Color(hex: 0xFFB547)
    static let onAccent = Color(hex: 0x1A1206)
    static let cue = Color(hex: 0xC99A55)

    static let nsWindow = NSColor(red: 0x12 / 255, green: 0x13 / 255, blue: 0x19 / 255, alpha: 1)
    static let nsTextBody = NSColor(red: 0xE6 / 255, green: 0xE7 / 255, blue: 0xEB / 255, alpha: 1)
    static let nsAccent = NSColor(red: 1, green: 0xB5 / 255, blue: 0x47 / 255, alpha: 1)
    static let nsCue = NSColor(red: 0xC9 / 255, green: 0x9A / 255, blue: 0x55 / 255, alpha: 1)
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

// MARK: - Reusable controls

/// Bordered dark button used in toolbars and footers (e.g. "Dictate", "Word tracking").
struct PromptoSecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 40
    var fontSize: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(PromptoTheme.textPrimary)
            .padding(.horizontal, height > 32 ? 16 : 12)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: height > 32 ? 10 : 8)
                    .fill(PromptoTheme.control.opacity(configuration.isPressed ? 0.7 : 1))
            )
            .overlay(
                RoundedRectangle(cornerRadius: height > 32 ? 10 : 8)
                    .strokeBorder(PromptoTheme.border)
            )
            .contentShape(Rectangle())
    }
}

/// Filled amber primary button ("Start prompter", "Done").
struct PromptoPrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 40

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(PromptoTheme.onAccent)
            .padding(.horizontal, 18)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(PromptoTheme.accent.opacity(configuration.isPressed ? 0.8 : 1))
            )
            .contentShape(Rectangle())
    }
}

/// Segmented control drawn like the design: dark track, light pill for the selection.
struct PromptoSegmented<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { selection = option }
                } label: {
                    Text(label(option))
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? PromptoTheme.window : PromptoTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(isSelected ? PromptoTheme.textPrimary : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10).fill(PromptoTheme.control))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(PromptoTheme.border))
    }
}
