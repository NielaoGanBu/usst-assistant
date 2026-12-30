import SwiftUI
import UIKit

extension Color {
    init(_ light: UInt32, _ dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// 与安卓版同一套颜色。红色只给签到、截止和正在计费的用水。
enum Ink {
    static let page = Color(0xF3F5F9, 0x0B0F17)
    static let card = Color(0xFFFFFF, 0x131926)
    static let well = Color(0xF0F3F8, 0x1B2436)
    static let line = Color(0xE2E6EE, 0x263145)
    static let text = Color(0x0E121B, 0xF1F5F9)
    static let muted = Color(0x5B6577, 0x94A0B5)
    static let accent = Color(0x2556D8, 0x7BA5FF)
    static let accentSoft = Color(0xE6EDFB, 0x1D2B4A)
    static let navy = Color(0x1F3B6E, 0x3462C4)
    static let signal = Color(0xC8371B, 0xC8371B)
    static let signalText = Color(0xB83217, 0xFF9680)
    static let signalSoft = Color(0xFDEEEA, 0x33201E)
    static let good = Color(0x11734B, 0x6FD6A6)
    static let hero = LinearGradient(colors: [Color(0x1F3B6E, 0x1D2C49), Color(0x2B5196, 0x2A4678)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let onHeroMuted = Color(0xD3DEF2, 0xB9C8E6)

    struct Tone { let fill: Color; let ink: Color }
    static let tones = [
        Tone(fill: Color(0xE9EFFE, 0x1D283E), ink: Color(0x1E3A8A, 0x93C5FD)), Tone(fill: Color(0xE2F8FB, 0x1A2A2E), ink: Color(0x155E75, 0x67E8F9)),
        Tone(fill: Color(0xEFEBFF, 0x24233C), ink: Color(0x5B21B6, 0xC4B5FD)), Tone(fill: Color(0xE4F9EF, 0x1A2B24), ink: Color(0x065F46, 0x86EFAC)),
        Tone(fill: Color(0xFCF6D4, 0x2B251D), ink: Color(0x854D0E, 0xFCD34D)), Tone(fill: Color(0xF8EDFF, 0x2B1F2E), ink: Color(0x7E22CE, 0xF0ABFC)),
    ]
}

enum Radius { static let well: CGFloat = 10, inner: CGFloat = 14, card: CGFloat = 16, hero: CGFloat = 20 }

extension View {
    func card(_ padding: CGFloat = 16) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    /// 页面主体：统一底色、边距和下拉刷新用的滚动容器。
    func pageBackground() -> some View { background(Ink.page.ignoresSafeArea()) }
}

struct Page<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) { content }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 28)
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .pageBackground()
    }
}

struct FilledButton: ButtonStyle {
    var color = Ink.navy
    var height: CGFloat = 50
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.white).multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: height)
            .background(color, in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

struct SoftButton: ButtonStyle {
    var ink = Ink.accent
    var fill = Ink.accentSoft
    var wide = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: wide ? .infinity : nil, minHeight: 44)
            .background(fill, in: RoundedRectangle(cornerRadius: wide ? Radius.inner : 22, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}

/// 整张卡片可点时的按压反馈。
struct CardButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct IconWell: View {
    let name: String
    var ink = Ink.navyIcon
    var body: some View {
        Image(systemName: name).font(.system(size: 17, weight: .semibold)).foregroundStyle(ink)
            .frame(width: 38, height: 38).background(Ink.accentSoft, in: RoundedRectangle(cornerRadius: Radius.well, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension Ink { static let navyIcon = Color(0x1F3B6E, 0xA9C3FF) }

struct Badge: View {
    let text: String
    var ink = Ink.muted
    var fill = Ink.well
    var body: some View {
        Text(text).font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(ink).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 4).background(fill, in: Capsule())
    }
}

/// 平时横排；字号放到辅助功能级别时改成竖排，避免把文字挤成一列。
struct Adaptive<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))
        layout { content }
    }
}

struct SectionTitle: View {
    let title: String
    var detail = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.bold)).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
            Spacer()
            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Ink.muted).monospacedDigit() }
        }
        .padding(.top, 10)
    }
}

/// 一行入口：图标、标题、说明和右箭头。
struct EntryRow: View {
    let icon: String, title: String
    var detail = "", trailing = ""
    var body: some View {
        HStack(spacing: 12) {
            IconWell(name: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(Ink.text)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Ink.muted).multilineTextAlignment(.leading) }
            }
            Spacer(minLength: 8)
            if !trailing.isEmpty { Text(trailing).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.accent) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Ink.muted)
        }
        .frame(minHeight: 44)
    }
}

struct EmptyNote: View {
    let icon: String, title: String
    var detail = "", action = ""
    var busy = false
    var run: () -> Void = {}
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 30, weight: .regular)).foregroundStyle(Ink.muted).accessibilityHidden(true)
            Text(title).font(.headline).foregroundStyle(Ink.text)
            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Ink.muted).multilineTextAlignment(.center) }
            if !action.isEmpty {
                Button(action: run) { if busy { HStack(spacing: 8) { ProgressView(); Text("正在同步…") } } else { Text(action) } }
                    .buttonStyle(SoftButton(wide: false)).disabled(busy).padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 36).padding(.horizontal, 20)
    }
}

struct Notice: View {
    let text: String
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(Ink.signalText).fixedSize(horizontal: false, vertical: true)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.signalSoft, in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
    }
}

struct Field<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Ink.muted)
            content.font(.body).foregroundStyle(Ink.text).padding(.horizontal, 14).frame(minHeight: 48)
                .background(Ink.well, in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
        }
    }
}

struct Working: View {
    let text: String
    var body: some View {
        HStack(spacing: 10) { ProgressView(); Text(text).font(.subheadline).foregroundStyle(Ink.muted) }
            .frame(maxWidth: .infinity).padding(.vertical, 28)
    }
}
