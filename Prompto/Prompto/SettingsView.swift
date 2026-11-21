//
//  SettingsView.swift
//  Prompto
//
//  Created by Fatih Kadir Akın on 8.02.2026.
//

import SwiftUI
import AppKit
import Speech
import Combine
import CoreImage.CIFilterBuiltins

// MARK: - Preview Panel Controller

class NotchPreviewController {
    private var panel: NSPanel?
    private var hostingView: NSHostingView<NotchPreviewContent>?
    private var originalFrame: NSRect?
    private var cursorTimer: AnyCancellable?
    private var trackingSettings: NotchSettings?

    func show(settings: NotchSettings) {
        // If panel already exists, just re-show it
        if let panel {
            panel.orderFront(nil)
            return
        }

        guard let screen = NSScreen.main else { return }
        let screenFrame = screen.frame
        let visibleFrame = screen.visibleFrame
        let menuBarHeight = screenFrame.maxY - visibleFrame.maxY

        let maxWidth = NotchSettings.maxWidth
        let maxHeight = menuBarHeight + NotchSettings.maxHeight + 40

        let xPosition = screenFrame.midX - maxWidth / 2
        let yPosition = screenFrame.maxY - maxHeight

        let content = NotchPreviewContent(settings: settings, menuBarHeight: menuBarHeight)
        let hostingView = NSHostingView(rootView: content)
        self.hostingView = hostingView

        let panel = NSPanel(
            contentRect: NSRect(x: xPosition, y: yPosition, width: maxWidth, height: maxHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.contentView = hostingView
        panel.orderFront(nil)
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func dismiss() {
        stopCursorTracking()
        panel?.orderOut(nil)
        panel = nil
        hostingView = nil
        originalFrame = nil
    }

    var isAtCursor: Bool { originalFrame != nil }

    func animateToCursor(settings: NotchSettings) {
        guard let panel else { return }
        if originalFrame == nil {
            originalFrame = panel.frame
        }
        trackingSettings = settings

        // Animate to cursor, then start continuous tracking
        let target = cursorFrame(for: panel, settings: settings)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.5
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(target, display: true)
        }, completionHandler: { [weak self] in
            self?.startCursorTracking()
        })
    }

    func animateFromCursor() {
        stopCursorTracking()
        guard let panel, let originalFrame else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.5
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(originalFrame, display: true)
        }
        self.originalFrame = nil
        self.trackingSettings = nil
    }

    private func cursorFrame(for panel: NSPanel, settings: NotchSettings) -> NSRect {
        let mouse = NSEvent.mouseLocation
        let cursorOffset: CGFloat = 8
        let screenEdgeMargin: CGFloat = 5
        let floatingTopPadding: CGFloat = 14
        let floatingVerticalOffset: CGFloat = 60
        let maxWidth = panel.frame.width
        let notchWidth = settings.notchWidth
        let panelHeight = panel.frame.height
        let visibleHeight = floatingTopPadding + settings.textAreaHeight
        let horizontalInset = (maxWidth - notchWidth) / 2

        var visibleLeft = mouse.x + cursorOffset
        var visibleBottom = mouse.y - visibleHeight

        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? panel.screen
            ?? NSScreen.main {
            let screenFrame = screen.frame
            let minimumVisibleLeft = screenFrame.minX + screenEdgeMargin
            let maximumVisibleLeft = max(
                minimumVisibleLeft,
                screenFrame.maxX - notchWidth - screenEdgeMargin
            )
            visibleLeft = min(max(visibleLeft, minimumVisibleLeft), maximumVisibleLeft)
            visibleBottom = max(visibleBottom, screenFrame.minY + screenEdgeMargin)
        }

        let panelX = visibleLeft - horizontalInset
        let panelY = visibleBottom - (panelHeight - floatingVerticalOffset - visibleHeight)
        return NSRect(x: panelX, y: panelY, width: maxWidth, height: panelHeight)
    }

    private func startCursorTracking() {
        cursorTimer?.cancel()
        cursorTimer = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.updatePreviewPosition()
            }
    }

    private func stopCursorTracking() {
        cursorTimer?.cancel()
        cursorTimer = nil
    }

    private func updatePreviewPosition() {
        guard let panel, let settings = trackingSettings else { return }
        let target = cursorFrame(for: panel, settings: settings)
        panel.setFrame(target, display: false)
    }
}

struct NotchPreviewContent: View {
    @Bindable var settings: NotchSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let menuBarHeight: CGFloat

    private static let previewText = """
    Good morning, and thank you for being here. [smile]

    Today I want to share a simple idea: clear communication begins when we slow down and connect with one person at a time. The words matter, but the space between them matters too. [pause]

    Take a breath, look into the camera, and let each sentence land. [look at camera] When we speak with calm and purpose, even a complex message becomes easier to understand.

    So keep your pace steady, trust the story, and bring the message home. Thank you for listening. [nod]
    """
    private static let previewWords = splitTextIntoWords(previewText)
    private static let paragraphBreaks = paragraphBreakWordIndices(in: previewText)
    private static let wordTrackingAnchorWordIndex = 18
    private static let highlightedCount = previewWords
        .prefix(wordTrackingAnchorWordIndex)
        .reduce(0) { $0 + $1.count + 1 }

    @State private var previewWordProgress = 0.0
    @State private var previewCycle = 0
    private let scrollTimer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    // Phase 1: corners flatten (0=concave, 1=squared)
    @State private var cornerPhase: CGFloat = 0
    // Phase 2: detach from top (0=stuck to top, 1=moved down + rounded)
    @State private var offsetPhase: CGFloat = 0

    private var readingPreviewLayoutIdentity: String {
        [
            settings.listeningMode.rawValue,
            settings.fontFamilyPreset.rawValue,
            settings.fontSizePreset.rawValue,
            settings.showParagraphDividers ? "dividers" : "continuous"
        ].joined(separator: "|")
    }

    var body: some View {
        GeometryReader { geo in
            let topPadding = menuBarHeight * (1 - offsetPhase) + 14 * offsetPhase
            let contentHeight = topPadding + settings.textAreaHeight
            let currentWidth = settings.notchWidth
            let yOffset = 60 * offsetPhase
            let isPinned = settings.overlayMode == .pinned
            // Match the compact live notch's text viewport. Its bottom controls
            // and resize handle consume 24 + 8 + 2 + 10 points even though the
            // settings preview deliberately leaves that chrome invisible.
            let pinnedBottomChromeHeight: CGFloat = isPinned ? 44 : 0
            let outerHorizontalPadding: CGFloat = isPinned ? 16 : 20
            let textHorizontalPadding: CGFloat = isPinned ? 12 : 16
            let textTopPadding: CGFloat = isPinned ? 6 : 10

            ZStack(alignment: .top) {
                // Shape: concave corners flatten via cornerPhase, then cross-fade to rounded via offsetPhase
                let isTransparent = settings.overlayTransparency && settings.overlayMode == .pinned
                Group {
                    if isTransparent {
                        ZStack {
                            NotchBlurView()
                            DynamicIslandShape(
                                topInset: 16 * (1 - cornerPhase),
                                bottomRadius: 18
                            )
                            .fill(.black.opacity(1.0 - settings.overlayTransparencyOpacity))
                        }
                        .clipShape(DynamicIslandShape(
                            topInset: 16 * (1 - cornerPhase),
                            bottomRadius: 18
                        ))
                    } else {
                        DynamicIslandShape(
                            topInset: 16 * (1 - cornerPhase),
                            bottomRadius: 18
                        )
                        .fill(.black)
                    }
                }
                .opacity(Double(1 - offsetPhase))
                .frame(width: currentWidth, height: contentHeight)

                Group {
                    if settings.floatingGlassEffect {
                        ZStack {
                            GlassEffectView()
                            RoundedRectangle(cornerRadius: 16)
                                .fill(.black.opacity(settings.glassOpacity))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    } else {
                        RoundedRectangle(cornerRadius: 16)
                            .fill(.black)
                    }
                }
                .opacity(Double(offsetPhase))
                .frame(width: currentWidth, height: contentHeight)

                VStack(spacing: 0) {
                    HStack {
                        Spacer()
                        if settings.showElapsedTime {
                            ElapsedTimeView(fontSize: 11)
                                .padding(.trailing, 12)
                        }
                    }
                    .frame(height: topPadding)

                    SpeechScrollView(
                        words: Self.previewWords,
                        highlightedCharCount: settings.listeningMode == .wordTracking
                            ? Self.highlightedCount
                            : Self.previewWords.count * 5,
                        font: settings.font,
                        highlightColor: settings.fontColorPreset.color,
                        cueColor: settings.cueColorPreset.color,
                        cueUnreadOpacity: settings.cueBrightness.unreadOpacity,
                        cueReadOpacity: settings.cueBrightness.readOpacity,
                        smoothScroll: settings.listeningMode != .wordTracking,
                        smoothWordProgress: previewWordProgress,
                        isListening: true,
                        readingPosition: settings.readingPosition,
                        readingPositionTransitionDuration: reduceMotion ? 0 : 0.28,
                        paragraphBreakBeforeWordIndices: settings.showParagraphDividers
                            ? Self.paragraphBreaks
                            : []
                    )
                    .id("\(readingPreviewLayoutIdentity)|\(previewCycle)")
                    .padding(.horizontal, textHorizontalPadding)
                    .padding(.top, textTopPadding)

                    Color.clear
                        .frame(height: pinnedBottomChromeHeight)
                }
                .padding(.horizontal, outerHorizontalPadding)
                .frame(width: currentWidth, height: contentHeight)
            }
            .frame(width: currentWidth, height: contentHeight, alignment: .top)
            .offset(y: yOffset)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .animation(.easeInOut(duration: 0.15), value: settings.notchWidth)
            .animation(.easeInOut(duration: 0.15), value: settings.textAreaHeight)
        }
        .onChange(of: settings.overlayMode) { _, mode in
            if mode == .floating {
                // Phase 1: flatten corners while at top
                withAnimation(.easeInOut(duration: 0.25)) {
                    cornerPhase = 1
                }
                // Phase 2: move down + round corners
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        offsetPhase = 1
                    }
                }
            } else {
                // Reverse Phase 1: move back up to top
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    offsetPhase = 0
                }
                // Reverse Phase 2: restore concave corners
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        cornerPhase = 0
                    }
                }
            }
        }
        .onAppear {
            let isFloating = settings.overlayMode == .floating
            cornerPhase = isFloating ? 1 : 0
            offsetPhase = isFloating ? 1 : 0
        }
        .onReceive(scrollTimer) { _ in
            guard settings.listeningMode != .wordTracking else { return }
            let wordCount = Double(Self.previewWords.count)
            let nextProgress = previewWordProgress + settings.scrollSpeed * 0.05
            if nextProgress >= wordCount {
                previewWordProgress = 0
                previewCycle &+= 1
            } else {
                previewWordProgress = nextProgress
            }
        }
        .onChange(of: readingPreviewLayoutIdentity) { _, _ in
            previewWordProgress = 0
            previewCycle &+= 1
        }
    }
}

// MARK: - Settings Tabs

enum SettingsTab: String, CaseIterable, Identifiable {
    case appearance, guidance, reading, teleprompter, external, browser, director, language

    var id: String { rawValue }

    var label: String {
        switch self {
        case .appearance: return String(localized: "Appearance")
        case .guidance:   return String(localized: "Guidance")
        case .reading:    return String(localized: "Reading")
        case .teleprompter: return String(localized: "Teleprompter")
        case .external:   return String(localized: "External display")
        case .browser:    return String(localized: "Remote viewer")
        case .director:   return String(localized: "Director")
        case .language:   return String(localized: "Language")
        }
    }

    var icon: String {
        switch self {
        case .appearance: return "textformat"
        case .guidance:   return "waveform.path"
        case .reading:    return "text.alignleft"
        case .teleprompter: return "macwindow"
        case .external:   return "rectangle.on.rectangle"
        case .browser:    return "globe"
        case .director:   return "megaphone"
        case .language:   return "character.bubble"
        }
    }
}

// MARK: - Settings View

struct SettingsView: View {
    static let windowID = "settings"
    @Bindable var settings: NotchSettings
    @Environment(\.dismiss) private var dismiss
    @State private var previewController = NotchPreviewController()
    @State private var selectedTab: SettingsTab = .appearance
    @State private var showResetConfirmation = false

    var body: some View {
        HStack(spacing: 0) {
            settingsSidebar
            Rectangle().fill(PromptoTheme.divider).frame(width: 1)

            VStack(spacing: 0) {
                Group {
                    switch selectedTab {
                    case .appearance:
                        appearanceTab
                    case .guidance:
                        tabPage(guidanceTab)
                    case .reading:
                        tabPage(readingTab)
                    case .teleprompter:
                        tabPage(teleprompterTab)
                    case .external:
                        tabPage(externalTab)
                    case .browser:
                        tabPage(browserTab)
                    case .director:
                        tabPage(directorTab)
                    case .language:
                        tabPage(languageTab)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                settingsFooter
            }
            .frame(maxWidth: .infinity)
            .background(PromptoTheme.window)
        }
        .frame(width: 940, height: 640)
        .ignoresSafeArea(.container, edges: .top)
        .background(PromptoTheme.window)
        .preferredColorScheme(.dark)
        .tint(PromptoTheme.accent)
        .alert("Reset All Settings?", isPresented: $showResetConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Reset", role: .destructive) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    resetAllSettings()
                }
            }
        } message: {
            Text("This will restore all settings to their defaults.")
        }
        .onAppear {
            if settings.overlayMode != .fullscreen {
                previewController.show(settings: settings)
                if settings.followCursorWhenUndocked && settings.overlayMode == .floating {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        previewController.animateToCursor(settings: settings)
                    }
                }
            }
        }
        .onDisappear {
            previewController.dismiss()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            previewController.hide()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if settings.overlayMode != .fullscreen {
                previewController.show(settings: settings)
                if settings.followCursorWhenUndocked && settings.overlayMode == .floating {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        previewController.animateToCursor(settings: settings)
                    }
                }
            }
        }
        .onChange(of: settings.followCursorWhenUndocked) { _, follow in
            if follow && settings.overlayMode == .floating {
                previewController.animateToCursor(settings: settings)
            } else {
                previewController.animateFromCursor()
            }
        }
        .onChange(of: settings.overlayMode) { _, mode in
            if mode == .fullscreen {
                previewController.hide()
            } else {
                previewController.show(settings: settings)
                if mode == .floating && settings.followCursorWhenUndocked {
                    previewController.animateToCursor(settings: settings)
                } else if previewController.isAtCursor {
                    previewController.animateFromCursor()
                }
            }
        }
    }

    // MARK: - Chrome

    private var settingsSidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Room for the window's traffic lights (hidden title bar).
            Spacer().frame(height: 28)

            ForEach(SettingsTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    selectedTab = tab
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(isSelected ? PromptoTheme.accent : PromptoTheme.textSecondary)
                            .frame(width: 18)
                        Text(tab.label)
                            .font(.system(size: 14, weight: isSelected ? .medium : .regular))
                            .foregroundStyle(isSelected ? PromptoTheme.textPrimary : PromptoTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(isSelected ? PromptoTheme.selected : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 20)
        .frame(width: 220)
        .frame(maxHeight: .infinity)
        .background(PromptoTheme.sidebar)
    }

    private var settingsFooter: some View {
        HStack(spacing: 12) {
            Button {
                showResetConfirmation = true
            } label: {
                Text("Restore defaults…")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(PromptoTheme.textSecondary)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Button("Done") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(PromptoPrimaryButtonStyle(height: 36))
        }
        .padding(.leading, 28)
        .padding(.trailing, 24)
        .frame(height: 64)
        .overlay(alignment: .top) {
            Rectangle().fill(PromptoTheme.divider).frame(height: 1)
        }
    }

    /// Wraps the older tabs in the new page chrome: big title, scroll, generous padding.
    private func tabPage<Content: View>(_ content: Content) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                Text(verbatim: selectedTab.label)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(PromptoTheme.textPrimary)
                content
                    .padding(.top, 12)
            }
            .padding(.horizontal, 40)
            .padding(.top, 36)
            .padding(.bottom, 24)
            .frame(maxWidth: 640, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(PromptoTheme.textPrimary)
    }

    // MARK: - Appearance Tab

    private var appearanceTab: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                Text("Appearance")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(PromptoTheme.textPrimary)

                HStack(alignment: .top, spacing: 28) {
                    appearanceControls
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    livePreview
                        .frame(width: 240)
                }
            }
            .padding(.horizontal, 40)
            .padding(.top, 36)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var appearanceControls: some View {
        VStack(alignment: .leading, spacing: 28) {
            sectionBlock("Font") {
                fontPicker
            }

            sectionBlock("Text size") {
                PromptoSegmented(
                    options: FontSizePreset.allCases,
                    selection: $settings.fontSizePreset,
                    label: { $0.label }
                )
            }

            sectionBlock("Highlight color") {
                colorSwatches(selection: $settings.fontColorPreset)
            }

            sectionBlock("Stage cue brightness", caption: "How visible [bracketed directions] are while you read.") {
                PromptoSegmented(
                    options: CueBrightness.allCases,
                    selection: $settings.cueBrightness,
                    label: { $0.label }
                )
            }

            sectionBlock("Stage cue color") {
                colorSwatches(selection: $settings.cueColorPreset)
            }

            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Prompter size")
                dimensionSlider("Width", value: $settings.notchWidth,
                                range: NotchSettings.minWidth...NotchSettings.maxWidth)
                dimensionSlider("Height", value: $settings.textAreaHeight,
                                range: NotchSettings.minHeight...NotchSettings.maxHeight)
            }
        }
    }

    private var fontPicker: some View {
        HStack(spacing: 10) {
            ForEach(FontFamilyPreset.allCases) { preset in
                let isSelected = settings.fontFamilyPreset == preset
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        settings.fontFamilyPreset = preset
                    }
                } label: {
                    VStack(spacing: 4) {
                        Text("Ag")
                            .font(Font(preset.font(size: 22)))
                            .foregroundStyle(PromptoTheme.textPrimary)
                        Text(preset.label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(PromptoTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 72)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(isSelected ? PromptoTheme.control : PromptoTheme.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(isSelected ? PromptoTheme.accent : PromptoTheme.border,
                                          lineWidth: isSelected ? 2 : 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func colorSwatches(selection: Binding<FontColorPreset>) -> some View {
        HStack(spacing: 4) {
            ForEach(FontColorPreset.allCases) { preset in
                let isSelected = selection.wrappedValue == preset
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selection.wrappedValue = preset
                    }
                } label: {
                    VStack(spacing: 6) {
                        Circle()
                            .fill(preset.color)
                            .frame(width: 30, height: 30)
                            .padding(4)
                            .overlay(
                                Circle().strokeBorder(isSelected ? preset.color : Color.clear, lineWidth: 2)
                            )
                        Text(preset.label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isSelected ? PromptoTheme.textPrimary : PromptoTheme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preset.label)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func dimensionSlider(_ title: LocalizedStringKey, value: Binding<CGFloat>, range: ClosedRange<CGFloat>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(PromptoTheme.textSecondary)
                Spacer()
                Text("\(Int(value.wrappedValue)) px")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(PromptoTheme.textTertiary)
            }
            Slider(value: value, in: range, step: 10)
        }
    }

    private var livePreview: some View {
        let size = settings.fontSizePreset.pointSize
        let font = Font(settings.fontFamilyPreset.font(size: size, weight: .regular))
        let boldFont = Font(settings.fontFamilyPreset.font(size: size, weight: .semibold))
        let highlight = settings.fontColorPreset.color
        let cue = settings.cueColorPreset.color.opacity(settings.cueBrightness.unreadOpacity)

        return VStack(alignment: .leading, spacing: 10) {
            Text("Preview")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(PromptoTheme.textSecondary)

            VStack(alignment: .leading, spacing: 10) {
                Text("Thank you all for being")
                    .font(font)
                    .foregroundStyle(Color(hex: 0x5C606C))
                (
                    Text("here this ").foregroundColor(highlight)
                    + Text("morning.").foregroundColor(PromptoTheme.textPrimary)
                        .underline(true, color: highlight)
                    + Text("  [smile]")
                        .font(.system(size: size * 0.75, weight: .medium).italic())
                        .foregroundColor(cue)
                )
                .font(boldFont)
                Text("Let's begin with a question.")
                    .font(font)
                    .foregroundStyle(Color(hex: 0xB7BAC4))
            }
            .lineSpacing(4)
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22)
                    .fill(Color.black)
            )
            .animation(.easeInOut(duration: 0.15), value: settings.fontSizePreset)
        }
    }

    // MARK: - Themed building blocks

    private func caption(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(PromptoTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func sectionBlock<Content: View>(
        _ title: LocalizedStringKey,
        caption captionText: LocalizedStringKey? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(title)
            content()
            if let captionText {
                caption(captionText)
            }
        }
    }

    private func settingsCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(PromptoTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(PromptoTheme.border))
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(PromptoTheme.divider)
            .frame(height: 1)
            .padding(.leading, 16)
    }

    private func toggleRow(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey? = nil, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(PromptoTheme.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(PromptoTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .tint(PromptoTheme.accent)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func pickerRow<Control: View>(_ title: LocalizedStringKey, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(PromptoTheme.textPrimary)
            Spacer(minLength: 12)
            control()
                .labelsHidden()
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func sliderBlock(
        _ title: LocalizedStringKey,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        minLabel: LocalizedStringKey? = nil,
        maxLabel: LocalizedStringKey? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(PromptoTheme.textSecondary)
                Spacer()
                Text(verbatim: valueText)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(PromptoTheme.textTertiary)
            }
            Slider(value: value, in: range, step: step)
            if let minLabel, let maxLabel {
                HStack {
                    Text(minLabel)
                    Spacer()
                    Text(maxLabel)
                }
                .font(.system(size: 11))
                .foregroundStyle(PromptoTheme.textTertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func infoNote(_ text: LocalizedStringKey, icon: String = "info.circle") -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12))
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(PromptoTheme.textSecondary)
    }

    // MARK: - Guidance Tab

    private var guidanceTab: some View {
        VStack(alignment: .leading, spacing: 28) {
            sectionBlock("Listening mode", caption: LocalizedStringKey(settings.listeningMode.description)) {
                PromptoSegmented(
                    options: ListeningMode.allCases,
                    selection: $settings.listeningMode,
                    label: { $0.label }
                )
            }

            if settings.listeningMode != .classic {
                sectionBlock("Input") {
                    settingsCard {
                        if settings.listeningMode == .wordTracking {
                            pickerRow("Speech language") {
                                Picker("Speech language", selection: $settings.speechLocale) {
                                    ForEach(SFSpeechRecognizer.supportedLocales().sorted(by: { $0.identifier < $1.identifier }), id: \.identifier) { locale in
                                        Text(Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier)
                                            .tag(locale.identifier)
                                    }
                                }
                            }
                            cardDivider
                        }
                        pickerRow("Microphone") {
                            Picker("Microphone", selection: $settings.selectedMicUID) {
                                Text("System Default").tag("")
                                ForEach(availableMics) { mic in
                                    Text(mic.name).tag(mic.uid)
                                }
                            }
                        }
                    }
                }
            }

            if settings.listeningMode != .wordTracking {
                sectionBlock("Scroll speed") {
                    settingsCard {
                        sliderBlock(
                            "Speed",
                            valueText: String(format: "%.1f words/s", settings.scrollSpeed),
                            value: $settings.scrollSpeed,
                            range: 0.5...8,
                            step: 0.5,
                            minLabel: "Slower",
                            maxLabel: "Faster"
                        )
                    }
                }
            }
        }
        .onAppear { availableMics = AudioInputDevice.allInputDevices() }
    }

    @State private var availableMics: [AudioInputDevice] = []

    // MARK: - Reading Tab

    private var readingTab: some View {
        VStack(alignment: .leading, spacing: 28) {
            sectionBlock("Reading position", caption: "Near Top keeps the previous line visible above the active line.") {
                PromptoSegmented(
                    options: ReadingPosition.allCases,
                    selection: $settings.readingPosition,
                    label: { $0.label }
                )
            }

            sectionBlock("While reading") {
                settingsCard {
                    toggleRow("Paragraph dividers",
                              "Separate source line breaks with extra space and three centered dots.",
                              isOn: $settings.showParagraphDividers)
                    cardDivider
                    toggleRow("Last spoken words",
                              "Display recently recognized words while using Word Tracking.",
                              isOn: $settings.showLastSpokenWords)
                    cardDivider
                    toggleRow("Keep screen awake",
                              "Prevent display and system sleep while the teleprompter is active.",
                              isOn: $settings.keepScreenAwake)
                }
            }
        }
    }

    // MARK: - Teleprompter Tab

    @State private var overlayScreens: [NSScreen] = []

    private var teleprompterTab: some View {
        VStack(alignment: .leading, spacing: 28) {
            sectionBlock("Mode", caption: LocalizedStringKey(settings.overlayMode.description)) {
                PromptoSegmented(
                    options: OverlayMode.allCases,
                    selection: $settings.overlayMode,
                    label: { $0.label }
                )
            }

            if settings.overlayMode == .pinned {
                sectionBlock("Display", caption: LocalizedStringKey(settings.notchDisplayMode.description)) {
                    PromptoSegmented(
                        options: NotchDisplayMode.allCases,
                        selection: $settings.notchDisplayMode,
                        label: { $0.label }
                    )
                }

                if settings.notchDisplayMode == .fixedDisplay {
                    displayPicker(
                        screens: overlayScreens,
                        selectedID: $settings.pinnedScreenID,
                        onRefresh: { refreshOverlayScreens() }
                    )
                }

                settingsCard {
                    toggleRow("Transparency",
                              "Makes the overlay see-through so desktop content shows through.",
                              isOn: $settings.overlayTransparency)
                    if settings.overlayTransparency {
                        cardDivider
                        sliderBlock(
                            "Amount",
                            valueText: "\(Int(settings.overlayTransparencyOpacity * 100))%",
                            value: $settings.overlayTransparencyOpacity,
                            range: 0.2...0.95,
                            step: 0.05,
                            minLabel: "More transparent",
                            maxLabel: "Less transparent"
                        )
                    }
                }
            }

            if settings.overlayMode == .floating {
                settingsCard {
                    toggleRow("Follow cursor",
                              "The window follows your cursor and sticks to its bottom-right.",
                              isOn: $settings.followCursorWhenUndocked)
                    cardDivider
                    toggleRow("Glass effect", isOn: $settings.floatingGlassEffect)
                    if settings.floatingGlassEffect {
                        cardDivider
                        sliderBlock(
                            "Opacity",
                            valueText: "\(Int(settings.glassOpacity * 100))%",
                            value: $settings.glassOpacity,
                            range: 0.0...0.6,
                            step: 0.05
                        )
                    }
                }
            }

            if settings.overlayMode == .fullscreen {
                sectionBlock("Display") {
                    displayPicker(
                        screens: overlayScreens,
                        selectedID: $settings.fullscreenScreenID,
                        onRefresh: { refreshOverlayScreens() }
                    )
                    infoNote("Press Esc to stop the teleprompter.", icon: "escape")
                }
            }

            sectionBlock("Options") {
                settingsCard {
                    toggleRow("Elapsed time",
                              "Display a running timer while the teleprompter is active.",
                              isOn: $settings.showElapsedTime)
                    cardDivider
                    toggleRow("Hide from screen sharing",
                              "Hide the overlay from screen recordings and video calls.",
                              isOn: $settings.hideFromScreenShare)
                }
            }

            sectionBlock("Pagination") {
                settingsCard {
                    toggleRow("Auto next page",
                              "Automatically advance to the next page after a countdown.",
                              isOn: $settings.autoNextPage)
                    if settings.autoNextPage {
                        cardDivider
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Countdown")
                                .font(.system(size: 13))
                                .foregroundStyle(PromptoTheme.textSecondary)
                            PromptoSegmented(
                                options: [0, 1, 3, 5],
                                selection: $settings.autoNextPageDelay,
                                label: { $0 == 0 ? String(localized: "Instant") : ($0 == 1 ? String(localized: "1 second") : String(localized: "\($0) seconds")) }
                            )
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: settings.overlayMode)
        .onAppear { refreshOverlayScreens() }
    }

    // MARK: - External Tab

    @State private var availableScreens: [NSScreen] = []

    private var externalTab: some View {
        VStack(alignment: .leading, spacing: 28) {
            caption("Show the teleprompter on an external display or Sidecar iPad.")

            sectionBlock("Mode", caption: LocalizedStringKey(settings.externalDisplayMode.description)) {
                PromptoSegmented(
                    options: ExternalDisplayMode.allCases,
                    selection: $settings.externalDisplayMode,
                    label: { $0.label }
                )
            }

            if settings.externalDisplayMode == .mirror {
                sectionBlock("Mirror axis", caption: LocalizedStringKey(settings.mirrorAxis.description)) {
                    PromptoSegmented(
                        options: MirrorAxis.allCases,
                        selection: $settings.mirrorAxis,
                        label: { $0.label }
                    )
                }
            }

            if settings.externalDisplayMode != .off {
                sectionBlock("Target display") {
                    displayPicker(
                        screens: availableScreens,
                        selectedID: $settings.externalScreenID,
                        onRefresh: { refreshScreens() },
                        emptyMessage: "No external displays detected. Connect a display or enable Sidecar."
                    )
                }
            }
        }
        .onAppear { refreshScreens() }
    }

    // MARK: - Remote Tab

    @State private var localIP: String = BrowserServer.localIPAddress() ?? "localhost"
    @State private var showAdvanced: Bool = false

    private var browserTab: some View {
        VStack(alignment: .leading, spacing: 28) {
            caption("Scan the QR code or open the URL with your iPhone, Android or TV browser on the same Wi-Fi network.")

            settingsCard {
                toggleRow("Enable remote connection", isOn: $settings.browserServerEnabled)
            }

            if settings.browserServerEnabled {
                connectionCard(url: "http://\(localIP):\(settings.browserServerPort)")

                advancedPortSection(
                    isExpanded: $showAdvanced,
                    port: $settings.browserServerPort,
                    onRestart: {
                        PromptoService.shared.browserServer.stop()
                        PromptoService.shared.browserServer.start()
                        localIP = BrowserServer.localIPAddress() ?? "localhost"
                    }
                )
            }
        }
        .onAppear { localIP = BrowserServer.localIPAddress() ?? "localhost" }
    }

    // MARK: - Director Tab

    @State private var directorLocalIP: String = BrowserServer.localIPAddress() ?? "localhost"
    @State private var showDirectorAdvanced: Bool = false

    private var directorTab: some View {
        VStack(alignment: .leading, spacing: 28) {
            caption("Director Mode lets a remote person control your teleprompter script in real-time via a web browser. The editor will be disabled while active.")

            settingsCard {
                toggleRow("Enable Director Mode", isOn: $settings.directorModeEnabled)
            }

            if settings.directorModeEnabled {
                connectionCard(url: "http://\(directorLocalIP):\(settings.directorServerPort)")

                infoNote("Word tracking is forced when the director starts reading.")

                advancedPortSection(
                    isExpanded: $showDirectorAdvanced,
                    port: $settings.directorServerPort,
                    onRestart: {
                        PromptoService.shared.directorServer.stop()
                        PromptoService.shared.directorServer.start()
                        directorLocalIP = BrowserServer.localIPAddress() ?? "localhost"
                    }
                )
            }
        }
        .onAppear { directorLocalIP = BrowserServer.localIPAddress() ?? "localhost" }
    }

    // MARK: - Language Tab

    @State private var appLanguage: AppLanguage = .current
    private let launchLanguage: AppLanguage = .current

    private var languageTab: some View {
        VStack(alignment: .leading, spacing: 28) {
            sectionBlock("App language", caption: "Choose the language of menus, buttons and settings.") {
                PromptoSegmented(
                    options: AppLanguage.allCases,
                    selection: $appLanguage,
                    label: { $0.label }
                )
            }

            if appLanguage != launchLanguage {
                settingsCard {
                    HStack(spacing: 12) {
                        infoNote("Prompto needs to restart to switch language.", icon: "arrow.clockwise")
                        Spacer(minLength: 8)
                        Button("Restart now") {
                            AppLanguage.relaunch()
                        }
                        .buttonStyle(PromptoPrimaryButtonStyle(height: 34))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appLanguage)
        .onChange(of: appLanguage) { _, language in
            language.apply()
        }
    }

    // MARK: - Shared Components

    private func connectionCard(url: String) -> some View {
        HStack(alignment: .center, spacing: 20) {
            if let qrImage = generateQRCode(from: url) {
                Image(nsImage: qrImage)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 112, height: 112)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                    .accessibilityLabel("QR code for \(url)")
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Open on a device on the same Wi-Fi")
                    .font(.system(size: 13))
                    .foregroundStyle(PromptoTheme.textSecondary)
                Text(url)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(PromptoTheme.accent)
                    .textSelection(.enabled)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url, forType: .string)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.doc")
                        Text("Copy link")
                    }
                }
                .buttonStyle(PromptoSecondaryButtonStyle(height: 30, fontSize: 13))
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(PromptoTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(PromptoTheme.border))
    }

    private func advancedPortSection(
        isExpanded: Binding<Bool>,
        port: Binding<UInt16>,
        onRestart: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { isExpanded.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                    Text("Advanced")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(PromptoTheme.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()

            if isExpanded.wrappedValue {
                settingsCard {
                    HStack(spacing: 12) {
                        Text("Port")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(PromptoTheme.textPrimary)
                        TextField("Port", text: Binding(
                            get: { String(port.wrappedValue) },
                            set: { str in
                                if let val = UInt16(str), val >= 1024, val < UInt16.max {
                                    port.wrappedValue = val
                                }
                            }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(PromptoTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .frame(width: 84, height: 30)
                        .background(RoundedRectangle(cornerRadius: 8).fill(PromptoTheme.control))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(PromptoTheme.border))
                        Text("Restart required after change")
                            .font(.system(size: 12))
                            .foregroundStyle(PromptoTheme.textTertiary)
                        Spacer(minLength: 8)
                        Button("Restart", action: onRestart)
                            .buttonStyle(PromptoSecondaryButtonStyle(height: 30, fontSize: 13))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    cardDivider
                    infoNote("Uses ports \(String(port.wrappedValue)) (HTTP) and \(String(port.wrappedValue + 1)) (WebSocket).")
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                }
                .transition(.opacity)
            }
        }
    }

    private func displayPicker(
        screens: [NSScreen],
        selectedID: Binding<UInt32>,
        onRefresh: @escaping () -> Void,
        emptyMessage: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if screens.isEmpty, let emptyMessage {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(PromptoTheme.accent)
                    Text(emptyMessage)
                        .foregroundStyle(PromptoTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 13))
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(PromptoTheme.accent.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(PromptoTheme.accent.opacity(0.25)))
            } else {
                ForEach(screens, id: \.displayID) { screen in
                    let isSelected = selectedID.wrappedValue == screen.displayID
                    Button {
                        selectedID.wrappedValue = screen.displayID
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "display")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(isSelected ? PromptoTheme.accent : PromptoTheme.textSecondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(screen.displayName)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(PromptoTheme.textPrimary)
                                Text("\(Int(screen.frame.width))×\(Int(screen.frame.height))")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(PromptoTheme.textTertiary)
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(PromptoTheme.accent)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(isSelected ? PromptoTheme.control : PromptoTheme.card)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(isSelected ? PromptoTheme.accent : PromptoTheme.border,
                                              lineWidth: isSelected ? 2 : 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            Button(action: onRefresh) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                    Text("Refresh")
                }
            }
            .buttonStyle(PromptoSecondaryButtonStyle(height: 30, fontSize: 13))
        }
    }

    // MARK: - QR Code

    private func generateQRCode(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let ciImage = filter.outputImage else { return nil }
        let scale = 10.0
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }

    // MARK: - Helpers

    private func resetAllSettings() {
        settings.notchWidth = NotchSettings.defaultWidth
        settings.textAreaHeight = NotchSettings.defaultHeight
        settings.speechLocale = NotchSettings.defaultLocale
        settings.fontSizePreset = .lg
        settings.fontFamilyPreset = .sans
        settings.fontColorPreset = .amber
        settings.cueColorPreset = .white
        settings.cueBrightness = .dim
        settings.overlayMode = .pinned
        settings.notchDisplayMode = .followMouse
        settings.pinnedScreenID = 0
        settings.floatingGlassEffect = false
        settings.glassOpacity = 0.15
        settings.overlayTransparency = false
        settings.overlayTransparencyOpacity = 0.85
        settings.followCursorWhenUndocked = false
        settings.fullscreenScreenID = 0
        settings.externalDisplayMode = .off
        settings.externalScreenID = 0
        settings.mirrorAxis = .horizontal
        settings.listeningMode = .wordTracking
        settings.scrollSpeed = 3
        settings.showElapsedTime = true
        settings.hideFromScreenShare = true
        settings.keepScreenAwake = false
        settings.readingPosition = .centered
        settings.showParagraphDividers = false
        settings.showLastSpokenWords = true
        settings.selectedMicUID = ""
        settings.autoNextPage = false
        settings.autoNextPageDelay = 3
        settings.browserServerEnabled = false
        settings.browserServerPort = 7373
        settings.directorModeEnabled = false
        settings.directorServerPort = 7575
    }

    private func refreshScreens() {
        availableScreens = NSScreen.screens.filter { $0 != NSScreen.main }
        if settings.externalScreenID == 0, let first = availableScreens.first {
            settings.externalScreenID = first.displayID
        }
    }

    private func refreshOverlayScreens() {
        overlayScreens = NSScreen.screens
        if settings.pinnedScreenID == 0, let main = NSScreen.main {
            settings.pinnedScreenID = main.displayID
        }
        if settings.fullscreenScreenID == 0, let main = NSScreen.main {
            settings.fullscreenScreenID = main.displayID
        }
    }
}
