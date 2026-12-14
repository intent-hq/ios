import SwiftUI

struct AssistantLaunchButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Layout {
        static let closeCornerRadius: CGFloat = 20
        static let iconSize: CGFloat = 22
        static let closeIconSize: CGFloat = 24
        static let iconRotation = 90.0
        static let hiddenIconScale = 0.6
        static let shadowRadius: CGFloat = 20
        static let shadowOffset: CGFloat = 10
        static let shadowOpacity = 0.08
    }

    static let scrollClearance = AssistantLauncherLayout.current.scrollClearance
    let isOpen: Bool
    var isInVerticalBar = false
    var glyph: ImageResource = .intentDandelion
    var iconSize: CGFloat?
    var label = "Intent menu"
    var identifier = "intent.menu"
    var layout = AssistantLauncherLayout.current
    var isPlaceholder = false
    var togglesMenu = true
    let action: () -> Void

    var body: some View {
        if isPlaceholder {
            Color.clear
                .frame(width: size, height: size)
                .keepsReadOnlyPillAbove()
                .padding(.horizontal, isInVerticalBar ? 0 : layout.horizontalInset)
        } else {
            button
        }
    }

    private var button: some View {
        Button(action: action) {
            icon
                .foregroundStyle(.black)
                .accessibilityHidden(true)
                .frame(width: size, height: size)
                .background(Color(.assistantAccent), in: shape)
                .contentShape(shape)
        }
        .buttonStyle(IntentContentButtonStyle())
        .frame(width: size, height: size)
        .shadow(
            color: .black.opacity(isOpen || isInVerticalBar ? 0 : Layout.shadowOpacity),
            radius: Layout.shadowRadius,
            y: Layout.shadowOffset
        )
        .accessibilityLabel(isOpen ? "Close \(label)" : label)
        .accessibilityIdentifier(togglesMenu ? (isOpen ? "\(identifier).close" : "\(identifier).open") : identifier)
        .keepsReadOnlyPillAbove()
        .padding(.horizontal, isInVerticalBar ? 0 : layout.horizontalInset)
    }

    private var resolvedIconSize: CGFloat { iconSize ?? Layout.iconSize }

    private var size: CGFloat { isOpen || isInVerticalBar ? layout.closeSize : layout.diameter }

    private var shape: RoundedRectangle {
        RoundedRectangle(
            cornerRadius: isOpen || isInVerticalBar ? Layout.closeCornerRadius : layout.diameter / 2,
            style: isOpen || isInVerticalBar ? .circular : .continuous
        )
    }

    private var icon: some View {
        ZStack {
            Image(glyph)
                .resizable()
                .scaledToFit()
                .id(glyph)
                .transition(GlyphSwap(rotation: reduceMotion ? 0 : Layout.iconRotation, hiddenScale: reduceMotion ? 1 : Layout.hiddenIconScale))
                .rotationEffect(.degrees(isOpen && !reduceMotion ? Layout.iconRotation : 0))
                .scaleEffect(isOpen && !reduceMotion ? Layout.hiddenIconScale : 1)
                .opacity(isOpen ? 0 : 1)
                .accessibilityHidden(true)
            Image(.close)
                .resizable()
                .scaledToFit()
                .rotationEffect(.degrees(isOpen || reduceMotion ? 0 : -Layout.iconRotation))
                .scaleEffect(isOpen || reduceMotion ? 1 : Layout.hiddenIconScale)
                .opacity(isOpen ? 1 : 0)
                .accessibilityHidden(true)
        }
        .frame(width: isOpen ? Layout.closeIconSize : resolvedIconSize, height: isOpen ? Layout.closeIconSize : resolvedIconSize)
    }
}

private struct GlyphSwap: Transition {
    let rotation: Double
    let hiddenScale: Double

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .rotationEffect(.degrees(phase == .willAppear ? -rotation : phase == .didDisappear ? rotation : 0))
            .scaleEffect(phase.isIdentity ? 1 : hiddenScale)
            .opacity(phase.isIdentity ? 1 : 0)
    }
}

struct AssistantLauncherLayout {
    let diameter: CGFloat
    let closeSize: CGFloat
    let horizontalInset: CGFloat
    let launcherBottomInset: CGFloat
    let menuBottomInset: CGFloat
    let tileExtraInset: CGFloat

    private enum Handheld {
        static let diameter: CGFloat = 80
        static let closeSize: CGFloat = 48
        static let horizontalInset: CGFloat = 24
        static let launcherBottomInset: CGFloat = 12
        static let menuBottomInset: CGFloat = 24
        static let tileExtraInset: CGFloat = 0
    }

    private enum Spatial {
        static let diameter: CGFloat = 88
        static let closeSize: CGFloat = 60
        static let horizontalInset: CGFloat = 48
        static let launcherBottomInset: CGFloat = 36
        static let menuBottomInset: CGFloat = 48
        static let tileExtraInset: CGFloat = 24
    }

    static let handheld = Self(
        diameter: Handheld.diameter,
        closeSize: Handheld.closeSize,
        horizontalInset: Handheld.horizontalInset,
        launcherBottomInset: Handheld.launcherBottomInset,
        menuBottomInset: Handheld.menuBottomInset,
        tileExtraInset: Handheld.tileExtraInset
    )
    static let spatial = Self(
        diameter: Spatial.diameter,
        closeSize: Spatial.closeSize,
        horizontalInset: Spatial.horizontalInset,
        launcherBottomInset: Spatial.launcherBottomInset,
        menuBottomInset: Spatial.menuBottomInset,
        tileExtraInset: Spatial.tileExtraInset
    )

    static var current: Self {
        #if os(visionOS)
        spatial
        #else
        handheld
        #endif
    }

    var scrollClearance: CGFloat {
        let contentGap: CGFloat = 12
        return max(diameter + launcherBottomInset, closeSize + menuBottomInset) + contentGap
    }
}
