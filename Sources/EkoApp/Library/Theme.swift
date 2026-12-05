import AppKit
import EkoCore
import SwiftUI

/// One theme for the Library, after tdd.cat ("The Daily Diff"): newsprint paper and ink, serif type, hairline rules
/// and one accent: oxblood on cream in light mode, brass on warm brown-black in dark mode.
/// Everything else is ink / soft ink / faint ink and quiet fills, so the accent always means
/// "Eko did this" (done, playing, you).
enum Theme {
    /// A colour from tdd.cat's light and dark palettes ("#rrggbb" or "#rrggbbaa").
    private static func paper(_ name: String, light: String, dark: String) -> NSColor {
        NSColor(name: NSColor.Name(name)) { appearance in
            hex(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        }
    }

    private static func hex(_ s: String) -> NSColor {
        let v = UInt64(s.dropFirst(), radix: 16) ?? 0
        let rgba = s.count == 9 ? v : v << 8 | 0xff
        func c(_ shift: UInt64) -> CGFloat { CGFloat(rgba >> shift & 0xff) / 255 }
        return NSColor(srgbRed: c(24), green: c(16), blue: c(8), alpha: c(0))
    }

    static let nsAccent = paper("EkoAccent", light: "#8a1f11", dark: "#dcae6d")
    static let accent = Color(nsColor: nsAccent)
    /// Dark mode: white main text (titles, values) instead of tdd.cat's parchment, which read too dim.
    static let nsInk = paper("EkoInk", light: "#1b1a17", dark: "#ffffff")
    static let ink = Color(nsColor: nsInk)
    /// Supporting text: soft ink and faint ink, a step stronger than tdd.cat's for small text on screen.
    static let nsSecondary = paper("EkoSecondaryText", light: "#3a3730", dark: "#ebe5d6")
    static let nsTertiary = paper("EkoTertiaryText", light: "#686251", dark: "#cbc3ae")
    /// The sheet (detail) on the page (sidebar).
    static let nsCanvas = paper("EkoCanvas", light: "#f8f4e8", dark: "#221f19")
    static let nsSidebar = paper("EkoSidebar", light: "#e7e1d1", dark: "#17150f")
    static let canvas = Color(nsColor: nsCanvas)
    static let sidebar = Color(nsColor: nsSidebar)
    static let secondary = Color(nsColor: nsSecondary)
    static let tertiary = Color(nsColor: nsTertiary)
    static let card = Color(nsColor: paper("EkoCard", light: "#f8f4e8", dark: "#221f19"))
    /// Day headers in the call list ("TODAY", "FRIDAY, 20 NOVEMBER"): the accent, small caps, like section heads.
    static let dayHeader = accent
    static let hairline = Color(nsColor: paper("EkoHairline", light: "#201e1947", dark: "#d9d0bd38"))
    static let radius: CGFloat = 4
}

extension RecordingItem {
    /// "Chrome call", "Zoom call", or the file name for files Eko didn't name.
    var title: String {
        if let app = apps.first { return "\(app) call" }
        let parts = name.split(separator: " ", maxSplits: 2)
        if parts.count == 3, name.hasPrefix("20") { return parts[2] == "Call" ? "Call" : "\(parts[2]) call" }
        return name
    }

    var fileName: String { url.lastPathComponent }

    /// Always in MB with one decimal ("0.2 MB", "136.7 MB"), so sizes line up and compare at a glance.
    static func megabytes(_ bytes: Int64) -> String { String(format: "%.1f MB", Double(bytes) / 1_000_000) }

    /// The summary's title when there is one, else "Chrome call".
    var heading: String { summaryTitle ?? title }

    /// A monochrome glyph for the app the call was in.
    var glyph: String {
        switch (apps.first ?? name).lowercased() {
        case let a where a.contains("zoom") || a.contains("facetime"): return "video"
        case let a where a.contains("slack"): return "number"
        case let a where a.contains("teams"): return "person.2"
        case let a where ["chrome", "safari", "arc", "brave", "edge", "firefox"].contains { a.contains($0) }: return "globe"
        default: return "phone"
        }
    }
}

/// The app glyph in a soft rounded square.
struct AppGlyph: View {
    let symbol: String
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(Theme.secondary)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.hairline))
    }
}

/// "Transcript" / "Summary": accent when done, quiet outline when not, live state while Eko works.
struct StatusChip: View {
    let label: String
    let done: Bool
    let job: JobStatus?
    /// The list's narrow form: the tab's symbol in a small circle (the label shows as a tooltip).
    var symbol: String? = nil

    var body: some View {
        if let symbol { compact(symbol) } else { full }
    }

    private func compact(_ symbol: String) -> some View {
        ZStack {
            Circle().fill(done ? Theme.accent.opacity(0.15) : Color.clear)
            Circle().strokeBorder(done ? Color.clear : Theme.hairline)
            switch done ? nil : job {
            case .running: ProgressView().controlSize(.mini).scaleEffect(0.8)
            case .waiting: Image(systemName: "clock").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.secondary)
            case .failed: Image(systemName: "exclamationmark").font(.system(size: 10, weight: .bold))
            case nil: Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(done ? Theme.accent : Theme.tertiary.opacity(0.7))
            }
        }
        .frame(width: 24, height: 24)
        .help(help)
        .accessibilityLabel("\(label): \(help)")
    }

    private var full: some View {
        HStack(spacing: 4) {
            icon
            Text(label)
        }
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .foregroundStyle(done ? Theme.accent : Theme.secondary)
        .background(Capsule().fill(done ? Theme.accent.opacity(0.13) : Color.clear))
        .overlay(Capsule().strokeBorder(done ? Color.clear : Theme.hairline))
        .help(help)
    }

    @ViewBuilder
    private var icon: some View {
        if done {
            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
        } else {
            switch job {
            case .running: ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 10, height: 10)
            case .waiting: Image(systemName: "clock").font(.system(size: 9, weight: .semibold))
            case .failed: Image(systemName: "exclamationmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.primary)
            case nil: Circle().strokeBorder(Theme.tertiary, lineWidth: 1).frame(width: 7, height: 7)
            }
        }
    }

    private var help: String {
        if done { return "\(label) ready" }
        switch job {
        case let .running(text): return text
        case let .waiting(error): return error.map { "Will retry: \($0)" } ?? "Waiting"
        case let .failed(error): return error
        case nil: return "No \(label.lowercased()) yet"
        }
    }
}

/// Eko's mark: a studio microphone with a small accent "recording" light (drawn on a 64-point grid).
struct EkoMark: View {
    var size: CGFloat = 20

    var body: some View {
        Canvas { context, canvas in
            let k = canvas.width / 64
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            let ink = GraphicsContext.Shading.style(Theme.ink)
            let line = StrokeStyle(lineWidth: 4 * k, lineCap: .round)
            // Capsule and grille.
            context.stroke(Path(roundedRect: CGRect(x: 21 * k, y: 4 * k, width: 22 * k, height: 34 * k), cornerRadius: 11 * k),
                           with: ink, lineWidth: 4 * k)
            for (y, x0, x1) in [(15.0, 26.0, 38.0), (21, 25, 39), (27, 26, 38)] as [(CGFloat, CGFloat, CGFloat)] {
                var g = Path(); g.move(to: p(x0, y)); g.addLine(to: p(x1, y))
                context.stroke(g, with: ink, lineWidth: 2.5 * k)
            }
            // Cradle, stem and base.
            var cradle = Path()
            cradle.addArc(center: p(32, 30), radius: 19 * k, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
            context.stroke(cradle, with: ink, style: line)
            var stand = Path()
            stand.move(to: p(32, 49)); stand.addLine(to: p(32, 58))
            stand.move(to: p(22, 59)); stand.addLine(to: p(42, 59))
            context.stroke(stand, with: ink, style: line)
            // The recording light.
            context.fill(Path(ellipseIn: CGRect(x: 45 * k, y: 5 * k, width: 10 * k, height: 10 * k)), with: .color(Theme.accent))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
