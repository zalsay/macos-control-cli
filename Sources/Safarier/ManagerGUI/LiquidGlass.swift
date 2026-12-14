import AppKit
import SwiftUI

// MARK: - 亮银铂金与高透液态玻璃设计系统 (Metallic & Crystal Liquid Glass Theme)

public enum MetallicTheme {
    /// 亮银铂金核心强调色 (自适应深浅外观：深色下为亮铂金 #E6EEFA，浅色下为深钛蓝灰 #2E4668)
    public static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0xE6 / 255.0, green: 0xEE / 255.0, blue: 0xFA / 255.0, alpha: 1.0)
            : NSColor(srgbRed: 0x2E / 255.0, green: 0x46 / 255.0, blue: 0x68 / 255.0, alpha: 1.0)
    })

    /// 纯钛镜面高光 (Specular Platinum)
    public static let specularLight = Color(red: 0xFC / 255.0, green: 0xFD / 255.0, blue: 0xFF / 255.0)

    /// 亮金属拉丝银 (Bright Brushed Silver)
    public static let brushedSilver = Color(red: 0xD8 / 255.0, green: 0xE2 / 255.0, blue: 0xF0 / 255.0)

    /// 精密银灰过渡色 (Refined Silver Mid)
    public static let steelMid = Color(red: 0xC4 / 255.0, green: 0xD0 / 255.0, blue: 0xE2 / 255.0)

    /// 金属按钮主文字颜色（深邃钛黑蓝灰，对齐预览图中的「新建环境 +」高对比蚀刻文字）
    public static let darkText = Color(red: 0x14 / 255.0, green: 0x1A / 255.0, blue: 0x24 / 255.0)

    /// 常态：亮银铂金金属光泽渐变（柔和高光过渡，避免塑料感断层）
    public static var prominentGradient: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Color(red: 0xE4 / 255.0, green: 0xEC / 255.0, blue: 0xF7 / 255.0), location: 0.00),
                .init(color: Color(red: 0xF6 / 255.0, green: 0xF9 / 255.0, blue: 0xFE / 255.0), location: 0.22),
                .init(color: Color(red: 0xFF / 255.0, green: 0xFF / 255.0, blue: 0xFF / 255.0), location: 0.36),
                .init(color: Color(red: 0xE7 / 255.0, green: 0xEE / 255.0, blue: 0xF8 / 255.0), location: 0.58),
                .init(color: Color(red: 0xF0 / 255.0, green: 0xF5 / 255.0, blue: 0xFC / 255.0), location: 0.78),
                .init(color: Color(red: 0xD8 / 255.0, green: 0xE2 / 255.0, blue: 0xEF / 255.0), location: 1.00)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// 悬停态：高亮镜面铂金金属光泽渐变（更通透的纯白折射高光）
    public static var prominentHoverGradient: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Color(red: 0xEE / 255.0, green: 0xF4 / 255.0, blue: 0xFC / 255.0), location: 0.00),
                .init(color: Color.white, location: 0.24),
                .init(color: Color.white, location: 0.40),
                .init(color: Color(red: 0xF1 / 255.0, green: 0xF6 / 255.0, blue: 0xFD / 255.0), location: 0.60),
                .init(color: Color.white, location: 0.80),
                .init(color: Color(red: 0xE3 / 255.0, green: 0xEC / 255.0, blue: 0xF8 / 255.0), location: 1.00)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// 各向异性拉丝金属锥形反光层
    public static func anisotropicSheen(isHovered: Bool = false) -> AngularGradient {
        let peak = Color.white.opacity(isHovered ? 0.58 : 0.40)
        let valley = Color(red: 0xB8 / 255.0, green: 0xC6 / 255.0, blue: 0xDC / 255.0).opacity(isHovered ? 0.16 : 0.22)
        let mid = Color(red: 0xE4 / 255.0, green: 0xEC / 255.0, blue: 0xF7 / 255.0).opacity(isHovered ? 0.14 : 0.10)
        return AngularGradient(
            stops: [
                .init(color: mid, location: 0.00),
                .init(color: peak, location: 0.12),
                .init(color: valley, location: 0.25),
                .init(color: peak, location: 0.38),
                .init(color: mid, location: 0.50),
                .init(color: peak, location: 0.64),
                .init(color: valley, location: 0.78),
                .init(color: peak, location: 0.90),
                .init(color: mid, location: 1.00)
            ],
            center: .center,
            angle: .degrees(-28)
        )
    }

    /// 外圈 CNC 车削金属高光边框渐变
    public static var metallicRimBorder: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Color.white, location: 0.00),
                .init(color: Color(red: 0xB6 / 255.0, green: 0xC5 / 255.0, blue: 0xDA / 255.0), location: 0.24),
                .init(color: Color.white.opacity(0.95), location: 0.50),
                .init(color: Color(red: 0x9B / 255.0, green: 0xAC / 255.0, blue: 0xC3 / 255.0), location: 0.76),
                .init(color: Color(red: 0xF0 / 255.0, green: 0xF5 / 255.0, blue: 0xFC / 255.0), location: 1.00)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// 内圈 CNC 凹槽倒角描边
    public static var metallicInnerBevel: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Color(red: 0x8C / 255.0, green: 0x9C / 255.0, blue: 0xB4 / 255.0).opacity(0.50), location: 0.00),
                .init(color: Color.white.opacity(0.90), location: 0.35),
                .init(color: Color(red: 0x96 / 255.0, green: 0xA6 / 255.0, blue: 0xBE / 255.0).opacity(0.45), location: 0.70),
                .init(color: Color.white.opacity(0.85), location: 1.00)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// 浅灰金属卡片徽章描边（自适应深浅外观）
    public static var badgeStroke: LinearGradient {
        let top = Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor.white.withAlphaComponent(0.58)
                : NSColor(srgbRed: 0.30, green: 0.42, blue: 0.58, alpha: 0.32)
        })
        let bottom = Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor.white.withAlphaComponent(0.18)
                : NSColor(srgbRed: 0.30, green: 0.42, blue: 0.58, alpha: 0.14)
        })
        return LinearGradient(
            stops: [
                .init(color: top, location: 0.0),
                .init(color: accent.opacity(0.35), location: 0.5),
                .init(color: bottom, location: 1.0)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// 根据外观模式自适应图标颜色
    public static func iconColor(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0xEC / 255.0, green: 0xF2 / 255.0, blue: 0xFA / 255.0)
            : Color(red: 0x2C / 255.0, green: 0x35 / 255.0, blue: 0x45 / 255.0)
    }

    /// 控制栏与主卡片背景色 (#0C1018 / #E8EEF6)
    public static func chromeBackground(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0x0C / 255.0, green: 0x10 / 255.0, blue: 0x18 / 255.0)
            : Color(red: 0xE8 / 255.0, green: 0xEE / 255.0, blue: 0xF6 / 255.0)
    }

    /// 控制栏与主卡片半透明度 (Dark: 0.28, Light: 0.25)
    public static func chromeOpacity(for scheme: ColorScheme) -> Double {
        scheme == .dark ? 0.28 : 0.25
    }

    /// 贴近当前控制栏背景色的卡片边框颜色渐变 (Dark: #202A3C -> #0E131D, Light: #D6DEEA -> #C6D0DF)
    public static func chromeBorder(for scheme: ColorScheme) -> LinearGradient {
        scheme == .dark
            ? LinearGradient(
                stops: [
                    .init(color: Color(red: 0x20 / 255.0, green: 0x2A / 255.0, blue: 0x3C / 255.0).opacity(0.85), location: 0.0),
                    .init(color: Color(red: 0x0E / 255.0, green: 0x13 / 255.0, blue: 0x1D / 255.0).opacity(0.75), location: 1.0)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            : LinearGradient(
                stops: [
                    .init(color: Color(red: 0xD6 / 255.0, green: 0xDE / 255.0, blue: 0xEA / 255.0).opacity(0.95), location: 0.0),
                    .init(color: Color(red: 0xC6 / 255.0, green: 0xD0 / 255.0, blue: 0xDF / 255.0).opacity(0.85), location: 1.0)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
    }
}

// MARK: - 原生 macOS 视觉效果背景 (NSVisualEffectView 桥接)

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

// MARK: - 深邃液态金属流光底衬 (Ambient Liquid Metal Backdrop - 窗口内局部使用)

/// 为高透液态玻璃面板提供细腻柔和的光影底衬（保持宿主窗口不透明以消除闪屏，同时让磨砂玻璃产生真实的折射通透感）。
struct AmbientLiquidBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if colorScheme == .dark {
                LinearGradient(
                    colors: [
                        Color(red: 0x06 / 255.0, green: 0x09 / 255.0, blue: 0x10 / 255.0),
                        Color(red: 0x08 / 255.0, green: 0x0D / 255.0, blue: 0x17 / 255.0),
                        Color(red: 0x05 / 255.0, green: 0x07 / 255.0, blue: 0x0D / 255.0)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                GeometryReader { proxy in
                    let w = proxy.size.width
                    let h = proxy.size.height
                    let minDim = min(w, h)

                    ZStack {
                        Ellipse()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color(red: 0x6A / 255.0, green: 0x8A / 255.0, blue: 0xB4 / 255.0).opacity(0.18),
                                        Color(red: 0x2C / 255.0, green: 0x42 / 255.0, blue: 0x60 / 255.0).opacity(0.08),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: minDim * 0.52
                                )
                            )
                            .frame(width: minDim * 1.15, height: minDim * 1.15)
                            .scaleEffect(x: 1.35, y: 0.78)
                            .rotationEffect(.degrees(-22))
                            .position(x: w * 0.24, y: h * 0.18)

                        Ellipse()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color(red: 0x58 / 255.0, green: 0x76 / 255.0, blue: 0x9E / 255.0).opacity(0.15),
                                        Color(red: 0x1C / 255.0, green: 0x2A / 255.0, blue: 0x3E / 255.0).opacity(0.05),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: minDim * 0.55
                                )
                            )
                            .frame(width: minDim * 1.2, height: minDim * 1.2)
                            .scaleEffect(x: 1.2, y: 0.85)
                            .position(x: w * 0.76, y: h * 0.44)

                        Ellipse()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color(red: 0x3E / 255.0, green: 0x56 / 255.0, blue: 0x78 / 255.0).opacity(0.13),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: minDim * 0.48
                                )
                            )
                            .frame(width: minDim * 1.05, height: minDim * 1.05)
                            .scaleEffect(x: 1.4, y: 0.72)
                            .position(x: w * 0.48, y: h * 0.88)
                    }
                }
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0xF3 / 255.0, green: 0xF6 / 255.0, blue: 0xFB / 255.0),
                        Color(red: 0xEC / 255.0, green: 0xF1 / 255.0, blue: 0xF8 / 255.0),
                        Color(red: 0xF6 / 255.0, green: 0xF8 / 255.0, blue: 0xFC / 255.0)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                GeometryReader { proxy in
                    let w = proxy.size.width
                    let h = proxy.size.height
                    let minDim = min(w, h)

                    ZStack {
                        Ellipse()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color(red: 0xB8 / 255.0, green: 0xCC / 255.0, blue: 0xEA / 255.0).opacity(0.32),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: minDim * 0.50
                                )
                            )
                            .frame(width: minDim * 1.08, height: minDim * 1.08)
                            .scaleEffect(x: 1.3, y: 0.8)
                            .position(x: w * 0.25, y: h * 0.16)

                        Ellipse()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color(red: 0xC6 / 255.0, green: 0xD6 / 255.0, blue: 0xEE / 255.0).opacity(0.26),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: minDim * 0.48
                                )
                            )
                            .frame(width: minDim * 1.05, height: minDim * 1.05)
                            .scaleEffect(x: 1.25, y: 0.85)
                            .position(x: w * 0.78, y: h * 0.55)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Local surfaces (the Manager window remains opaque)

/// Quiet, unframed selection shared by the activity rail and sidebar rows.
struct SidebarSelectionFill: View {
    let selected: Bool
    let hovered: Bool
    var radius: CGFloat = 8
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let ink = scheme == .dark ? MetallicTheme.brushedSilver : MetallicTheme.darkText
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(ink.opacity(selected ? (contrast == .increased ? 0.23 : 0.13) : (hovered ? 0.065 : 0)))
            .allowsHitTesting(false)
    }
}

struct LiquidGlassBackground: View {
    var radius: CGFloat = 16
    var tintColor: Color? = nil
    var interactive: Bool = false
    var showsSheen: Bool = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: max(1, radius - 0.75), style: .continuous)
        let topSurface = dark ? Color(red: 0.125, green: 0.155, blue: 0.205) : Color(red: 0.99, green: 0.995, blue: 1.0)
        let bottomSurface = dark ? Color(red: 0.085, green: 0.105, blue: 0.145) : Color(red: 0.95, green: 0.965, blue: 0.99)
        let surfaceOpacity: Double = reduceTransparency ? 1.0 : (dark ? 0.56 : 0.62)
        let borderWidth = (contrast == .increased ? 1.6 : 1.0) / max(scale, 1)

        ZStack {
            if !reduceTransparency {
                shape.fill(.thinMaterial)
            }

            shape.fill(
                LinearGradient(
                    colors: [topSurface.opacity(surfaceOpacity), bottomSurface.opacity(surfaceOpacity)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            if let tintColor {
                shape.fill(tintColor.opacity(dark ? 0.075 : 0.045))
            }

            if showsSheen {
                shape.fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(dark ? (interactive ? 0.085 : 0.06) : (interactive ? 0.44 : 0.34)), location: 0.00),
                            .init(color: Color.white.opacity(dark ? 0.02 : 0.10), location: 0.24),
                            .init(color: Color.clear, location: 0.48),
                            .init(color: Color.white.opacity(dark ? 0.02 : 0.16), location: 1.00)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }

            // 内侧微弱液态弯月面高光唇边（呈现光学玻璃倒角厚度）
            if showsSheen && contrast != .increased {
                innerShape
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(dark ? 0.13 : 0.72), location: 0.00),
                                .init(color: Color.clear, location: 0.42),
                                .init(color: Color.white.opacity(dark ? 0.04 : 0.28), location: 1.00)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.65 / max(scale, 1)
                    )
                    .padding(0.75)
            }

            // 外圈 Fresnel 折射玻璃边框
            shape.strokeBorder(
                LinearGradient(
                    stops: [
                        .init(
                            color: showsSheen
                                ? Color.white.opacity(dark ? (interactive ? 0.38 : 0.28) : 0.92)
                                : Color.white.opacity(dark ? 0.14 : 0.55),
                            location: 0.00
                        ),
                        .init(
                            color: dark
                                ? Color(red: 0.48, green: 0.58, blue: 0.74).opacity(0.18)
                                : Color(red: 0.66, green: 0.73, blue: 0.84).opacity(0.45),
                            location: 0.48
                        ),
                        .init(
                            color: dark
                                ? Color.white.opacity(showsSheen ? 0.16 : 0.08)
                                : Color.white.opacity(0.70),
                            location: 1.00
                        )
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: borderWidth
            )
        }
        .contentShape(shape)
        .shadow(color: .black.opacity(dark ? 0.26 : 0.07), radius: interactive ? 10 : 7, x: 0, y: interactive ? 4 : 3)
    }
}

// MARK: - 玻璃卡片容器 (LiquidGlassCard)

struct LiquidGlassCard<Content: View, Trailing: View>: View {
    let title: String
    let systemImage: String
    var badge: String? = nil
    var radius: CGFloat = 16
    let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme

    init(
        title: String,
        systemImage: String,
        badge: String? = nil,
        radius: CGFloat = 16,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.badge = badge
        self.radius = radius
        self.trailing = trailing
        self.content = content
    }

    init(
        title: String,
        systemImage: String,
        badge: String? = nil,
        radius: CGFloat = 16,
        @ViewBuilder content: @escaping () -> Content
    ) where Trailing == EmptyView {
        self.title = title
        self.systemImage = systemImage
        self.badge = badge
        self.radius = radius
        self.trailing = { EmptyView() }
        self.content = content
    }

    var body: some View {
        let dark = colorScheme == .dark
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MetallicTheme.iconColor(for: colorScheme))
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(dark ? Color.white.opacity(0.08) : Color.white.opacity(0.75))
                            .overlay(
                                Circle().strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(dark ? 0.42 : 0.95),
                                            dark ? Color.white.opacity(0.10) : Color(red: 0.68, green: 0.75, blue: 0.85).opacity(0.45)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 0.8
                                )
                            )
                    )

                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))

                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MetallicTheme.iconColor(for: colorScheme))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(Color.primary.opacity(dark ? 0.08 : 0.06))
                                .overlay(
                                    Capsule()
                                        .strokeBorder(MetallicTheme.badgeStroke, lineWidth: 0.6)
                                )
                        )
                }

                Spacer()

                trailing()
            }

            content()
        }
        .padding(18)
        .background(
            LiquidGlassBackground(radius: radius)
        )
    }
}

// MARK: - 液态玻璃按钮系统 (LiquidGlassButton & LiquidGlassIconButton)

struct LiquidGlassButton: View {
    enum Variant {
        case regular
        case prominent
        case destructive
    }

    let title: String
    let systemImage: String?
    var variant: Variant = .regular
    var size: ControlSize = .regular
    var minWidth: CGFloat? = nil
    var action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: iconSize, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: fontSize, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(minWidth: minWidth)
            .contentShape(Capsule())
        }
        .buttonStyle(LiquidGlassShapeButtonStyle(variant: variant, hovered: isHovered, shape: Capsule()))
        .onHover { isHovered = $0 }
    }

    private var fontSize: CGFloat {
        switch size {
        case .mini, .small: return 11.5
        case .regular: return 13
        case .large, .extraLarge: return 14.5
        @unknown default: return 13
        }
    }

    private var iconSize: CGFloat {
        switch size {
        case .mini, .small: return 10.5
        case .regular: return 12
        case .large, .extraLarge: return 13.5
        @unknown default: return 12
        }
    }

    private var horizontalPadding: CGFloat {
        switch size {
        case .mini, .small: return 12
        case .regular: return 16
        case .large, .extraLarge: return 22
        @unknown default: return 16
        }
    }

    private var verticalPadding: CGFloat {
        switch size {
        case .mini, .small: return 5.5
        case .regular: return 8
        case .large, .extraLarge: return 11
        @unknown default: return 8
        }
    }

    private var foregroundColor: Color {
        switch variant {
        case .prominent:
            return MetallicTheme.darkText
        case .destructive:
            return colorScheme == .dark ? Color(red: 1.0, green: 0.56, blue: 0.56) : Color(red: 0.72, green: 0.13, blue: 0.16)
        case .regular:
            return .primary
        }
    }
}

/// 圆形或圆角矩形的液态玻璃图标按钮，与 LiquidGlassButton 共享完全一致的光学材质、背景与 Fresnel 边框。
struct LiquidGlassIconButton<S: InsettableShape>: View {
    let systemImage: String
    var variant: LiquidGlassButton.Variant = .regular
    var iconSize: CGFloat = 12
    var dimension: CGFloat = 26
    var shape: S
    var foregroundColor: Color? = nil
    var action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(resolvedForegroundColor)
                .frame(width: dimension, height: dimension)
                .contentShape(shape)
        }
        .buttonStyle(LiquidGlassShapeButtonStyle(variant: variant, hovered: isHovered, shape: shape))
        .onHover { isHovered = $0 }
    }

    private var resolvedForegroundColor: Color {
        if let foregroundColor { return foregroundColor }
        switch variant {
        case .prominent: return MetallicTheme.darkText
        case .destructive: return colorScheme == .dark ? Color(red: 1.0, green: 0.56, blue: 0.56) : Color(red: 0.72, green: 0.13, blue: 0.16)
        case .regular: return .secondary
        }
    }
}

extension LiquidGlassIconButton where S == Circle {
    init(
        systemImage: String,
        variant: LiquidGlassButton.Variant = .regular,
        iconSize: CGFloat = 12,
        dimension: CGFloat = 26,
        foregroundColor: Color? = nil,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.variant = variant
        self.iconSize = iconSize
        self.dimension = dimension
        self.shape = Circle()
        self.foregroundColor = foregroundColor
        self.action = action
    }
}

/// 统一的液态玻璃按钮样式：支持 Capsule、Circle、RoundedRectangle 等任意可内缩形状。
struct LiquidGlassShapeButtonStyle<S: InsettableShape>: ButtonStyle {
    let variant: LiquidGlassButton.Variant
    let hovered: Bool
    let shape: S

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        let pressed = configuration.isPressed
        let over = hovered && enabled
        let activeHighlight = over && !pressed

        return configuration.label
            .background {
                ZStack {
                    buttonFill(dark: dark, over: activeHighlight, pressed: pressed)
                    buttonBorder(dark: dark, over: activeHighlight, pressed: pressed)
                }
                .shadow(
                    color: ambientGlowColor(dark: dark, over: activeHighlight),
                    radius: activeHighlight ? 9 : (variant == .prominent ? 3 : 0),
                    x: 0,
                    y: 0
                )
                .shadow(
                    color: .black.opacity(pressed ? 0.06 : (dark ? (variant == .prominent ? 0.34 : 0.24) : (variant == .prominent ? 0.15 : 0.09))),
                    radius: pressed ? 1 : (activeHighlight ? 6 : 3.5),
                    x: 0,
                    y: pressed ? 0.5 : (activeHighlight ? 2.5 : 1.5)
                )
            }
            .scaleEffect(pressed ? 0.975 : 1.0)
            .opacity(enabled ? 1.0 : 0.54)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: activeHighlight)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: pressed)
    }

    @ViewBuilder
    private func buttonFill(dark: Bool, over: Bool, pressed: Bool) -> some View {
        switch variant {
        case .prominent:
            // 1. 亮银铂金主底座（浅色下保持更凝练的铂金质感，与透明玻璃次按钮明确分层）
            shape.fill(over ? MetallicTheme.prominentHoverGradient : MetallicTheme.prominentGradient)
            if !dark {
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.85, green: 0.89, blue: 0.95).opacity(over ? 0.14 : 0.24),
                            Color(red: 0.74, green: 0.80, blue: 0.89).opacity(over ? 0.26 : 0.38)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            // 2. 各向异性柔光漫反射
            shape.fill(MetallicTheme.anisotropicSheen(isHovered: over).opacity(0.55))
            // 3. 顶部光学液态弯月面高光（塑造饱满的弧面玻璃厚度）
            shape.fill(
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(over ? 0.65 : 0.46), location: 0.00),
                        .init(color: Color.white.opacity(over ? 0.22 : 0.12), location: 0.38),
                        .init(color: Color.clear, location: 0.54),
                        .init(color: Color(red: 0.78, green: 0.85, blue: 0.95).opacity(0.18), location: 1.00)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            if pressed {
                shape.fill(Color(red: 0.08, green: 0.12, blue: 0.20).opacity(0.11))
            }

        case .regular:
            // 1. 原生光学磨砂底座
            if !reduceTransparency {
                shape.fill(.ultraThinMaterial)
            }
            // 2. 冷银蓝通透玻璃体着色（深色下呈现深邃蓝灰水晶，浅色下呈现清透冷银晶玻璃）
            shape.fill(
                LinearGradient(
                    colors: dark
                        ? [
                            Color(red: 0.25, green: 0.32, blue: 0.43).opacity(reduceTransparency ? 0.95 : (over ? 0.56 : 0.38)),
                            Color(red: 0.12, green: 0.16, blue: 0.24).opacity(reduceTransparency ? 0.95 : (over ? 0.62 : 0.46))
                        ]
                        : [
                            Color.white.opacity(reduceTransparency ? 0.96 : (over ? 0.72 : 0.52)),
                            Color(red: 0.86, green: 0.90, blue: 0.96).opacity(reduceTransparency ? 0.96 : (over ? 0.58 : 0.42))
                        ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            // 3. 顶部光学液态高光穹顶与底部内反射
            shape.fill(
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(dark ? (over ? 0.22 : 0.13) : (over ? 0.65 : 0.48)), location: 0.00),
                        .init(color: Color.clear, location: 0.52),
                        .init(color: Color.white.opacity(dark ? 0.04 : 0.20), location: 1.00)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            if pressed {
                shape.fill(Color.black.opacity(dark ? 0.18 : 0.07))
            }

        case .destructive:
            // 1. 原生光学磨砂底座
            if !reduceTransparency {
                shape.fill(.ultraThinMaterial)
            }
            // 2. 红宝石通透玻璃体着色
            shape.fill(
                LinearGradient(
                    colors: dark
                        ? [
                            Color(red: 0.92, green: 0.26, blue: 0.30).opacity(reduceTransparency ? 0.90 : (over ? 0.30 : 0.19)),
                            Color(red: 0.62, green: 0.11, blue: 0.15).opacity(reduceTransparency ? 0.90 : (over ? 0.36 : 0.24))
                        ]
                        : [
                            Color(red: 1.00, green: 0.94, blue: 0.94).opacity(reduceTransparency ? 0.98 : (over ? 0.84 : 0.70)),
                            Color(red: 0.98, green: 0.85, blue: 0.86).opacity(reduceTransparency ? 0.98 : (over ? 0.76 : 0.58))
                        ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            // 3. 顶部玫瑰光晕高光
            shape.fill(
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(dark ? (over ? 0.16 : 0.09) : 0.58), location: 0.00),
                        .init(color: Color.clear, location: 0.50),
                        .init(color: Color(red: 1.0, green: 0.45, blue: 0.48).opacity(dark ? 0.06 : 0.10), location: 1.00)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            if pressed {
                shape.fill(Color.black.opacity(dark ? 0.18 : 0.07))
            }
        }
    }

    @ViewBuilder
    private func buttonBorder(dark: Bool, over: Bool, pressed: Bool) -> some View {
        let rimWidth = contrast == .increased ? 1.5 : 1.0
        let innerWidth = 0.7 / max(scale, 1)

        switch variant {
        case .prominent:
            let midSilver = dark
                ? Color(red: 0.70, green: 0.77, blue: 0.87)
                : Color(red: 0.54, green: 0.62, blue: 0.75)
            let brightGlint = Color.white.opacity(over ? 1.0 : 0.94)
            // 内圈光学斜角高光唇
            shape
                .inset(by: 0.95)
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.94), location: 0.00),
                            .init(color: Color.clear, location: 0.46),
                            .init(color: Color.white.opacity(0.40), location: 1.00)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: innerWidth
                )
            // 外圈 CNC 车削银色 Fresnel 折射环
            shape.strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: brightGlint, location: 0.00),
                        .init(color: midSilver.opacity(0.88), location: 0.24),
                        .init(color: brightGlint, location: 0.50),
                        .init(color: midSilver.opacity(0.82), location: 0.74),
                        .init(color: Color.white.opacity(over ? 0.98 : 0.84), location: 1.00)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: rimWidth
            )

        case .regular:
            // 内圈顶部边缘反光唇
            if contrast != .increased {
                shape
                    .inset(by: 0.85)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(dark ? (over ? 0.30 : 0.18) : 0.88), location: 0.00),
                                .init(color: Color.clear, location: 0.55)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: innerWidth
                    )
            }
            // 外圈对角 Fresnel 玻璃高光边框
            shape.strokeBorder(
                LinearGradient(
                    stops: dark
                        ? [
                            .init(color: Color.white.opacity(over ? 0.68 : 0.44), location: 0.00),
                            .init(color: Color(red: 0.64, green: 0.75, blue: 0.90).opacity(over ? 0.28 : 0.18), location: 0.42),
                            .init(color: Color.white.opacity(over ? 0.18 : 0.10), location: 0.72),
                            .init(color: Color.white.opacity(over ? 0.42 : 0.26), location: 1.00)
                        ]
                        : [
                            .init(color: Color.white.opacity(0.96), location: 0.00),
                            .init(color: Color(red: 0.58, green: 0.66, blue: 0.78).opacity(over ? 0.56 : 0.40), location: 0.46),
                            .init(color: Color(red: 0.52, green: 0.60, blue: 0.72).opacity(over ? 0.42 : 0.28), location: 0.72),
                            .init(color: Color.white.opacity(0.86), location: 1.00)
                        ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: rimWidth
            )

        case .destructive:
            if contrast != .increased {
                shape
                    .inset(by: 0.85)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(dark ? 0.20 : 0.72), location: 0.00),
                                .init(color: Color.clear, location: 0.52)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: innerWidth
                    )
            }
            shape.strokeBorder(
                LinearGradient(
                    stops: dark
                        ? [
                            .init(color: Color(red: 1.0, green: 0.84, blue: 0.84).opacity(over ? 0.75 : 0.48), location: 0.00),
                            .init(color: Color(red: 0.95, green: 0.34, blue: 0.38).opacity(over ? 0.62 : 0.38), location: 0.48),
                            .init(color: Color(red: 1.0, green: 0.62, blue: 0.64).opacity(over ? 0.58 : 0.32), location: 1.00)
                        ]
                        : [
                            .init(color: Color.white.opacity(0.92), location: 0.00),
                            .init(color: Color(red: 0.88, green: 0.26, blue: 0.30).opacity(over ? 0.56 : 0.38), location: 0.48),
                            .init(color: Color(red: 0.95, green: 0.58, blue: 0.60).opacity(over ? 0.68 : 0.48), location: 1.00)
                        ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: rimWidth
            )
        }
    }

    private func ambientGlowColor(dark: Bool, over: Bool) -> Color {
        switch variant {
        case .prominent:
            return Color(red: 0.80, green: 0.89, blue: 1.0).opacity(over ? (dark ? 0.32 : 0.22) : (dark ? 0.08 : 0.0))
        case .destructive:
            return Color(red: 0.95, green: 0.24, blue: 0.28).opacity(over ? (dark ? 0.24 : 0.14) : 0.0)
        case .regular:
            return Color(red: 0.76, green: 0.86, blue: 1.0).opacity(over ? (dark ? 0.12 : 0.10) : 0.0)
        }
    }
}
