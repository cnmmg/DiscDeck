import AppKit
import SwiftUI

/// The disc is drawn at the size it's displayed. Its hole shows the actual window behind it.
struct DiscArtwork: View {
    @Environment(\.colorScheme) private var scheme
    var size: CGFloat
    var badge: String? = nil
    var tint: Color = .accentColor

    private static let spectrum: [Color] = [
        .init(red: 0.61, green: 0.72, blue: 0.93), .white,
        .init(red: 0.72, green: 0.85, blue: 1), .init(red: 0.46, green: 0.63, blue: 0.87),
        .init(red: 0.73, green: 0.99, blue: 0.98), .init(red: 0.96, green: 1, blue: 0.93),
        .init(red: 0.89, green: 0.90, blue: 1), .init(red: 0.58, green: 0.66, blue: 0.9),
        .init(red: 0.82, green: 0.85, blue: 1), .white, .init(red: 0.67, green: 0.76, blue: 0.92),
        .init(red: 0.73, green: 0.67, blue: 1), .init(red: 1, green: 0.87, blue: 0.96),
        .init(red: 0.83, green: 0.92, blue: 1), .init(red: 0.61, green: 0.72, blue: 0.93)
    ]

    var body: some View {
        ZStack {
            Canvas { context, canvas in
                let s = canvas.width
                let center = CGPoint(x: s / 2, y: s / 2)
                func ring(_ radius: CGFloat) -> Path {
                    Path(ellipseIn: CGRect(x: center.x - radius*s, y: center.y - radius*s,
                                           width: 2*radius*s, height: 2*radius*s))
                }
                func band(_ outside: CGFloat, _ inside: CGFloat, _ color: GraphicsContext.Shading) {
                    var disk = ring(outside)
                    disk.addPath(ring(inside))
                    context.fill(disk, with: color, style: .init(eoFill: true))
                }
                band(0.494, 0.094, .conicGradient(.init(colors: Self.spectrum), center: center, angle: .degrees(-47)))
                let ink = Color(red: 0.19, green: 0.31, blue: 0.59)
                context.stroke(ring(0.491), with: .color(ink.opacity(0.28)), lineWidth: s*0.009)
                context.stroke(ring(0.48), with: .color(.white.opacity(0.8)), lineWidth: s*0.009)
                if s >= 56 {
                    for radius in stride(from: 0.219, through: 0.465, by: 0.021) {
                        context.stroke(ring(radius), with: .color(ink.opacity(0.12)), lineWidth: 0.5)
                    }
                }
                band(0.207, 0.093, .color(ink.opacity(0.32)))
                band(0.177, 0.093, .color(.white.opacity(scheme == .dark ? 0.45 : 0.85)))
                context.stroke(ring(0.095), with: .color(ink.opacity(0.52)), lineWidth: s*0.012)
                context.stroke(ring(0.191), with: .color(.white.opacity(0.92)), lineWidth: s*0.009)
            }
            .shadow(color: .indigo.opacity(scheme == .dark ? 0.17 : 0.12), radius: size*0.1, y: size*0.055)
            if let badge {
                Image(systemName: badge)
                    .font(.system(size: size*0.155, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size*0.355, height: size*0.355)
                    .background(tint.gradient, in: Circle())
                    .overlay { Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: size*0.025) }
                    .offset(x: size*0.33, y: size*0.33)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct WorkspaceHeader<Trailing: View>: View {
    let title: String
    let detail: String
    var badge: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            DiscArtwork(size: 46, badge: badge)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 20, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                    .help(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }
}

struct SheetHeading: View {
    let title: String
    let subtitle: String
    var symbol: String? = nil
    var tint: Color = .accentColor

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 46, height: 46)
                    .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityHidden(true)
            } else {
                DiscArtwork(size: 46)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.body).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct DiscNotice: View {
    let text: String
    var symbol: String = "info.circle.fill"
    var tone: Color = .accentColor

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tone).accessibilityHidden(true)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(tone.opacity(0.085), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

struct DiscFileIcon: View {
    let name: String
    let folder: Bool
    var problem: Bool = false

    private var icon: (String, Color) {
        if folder { return ("folder.fill", .blue) }
        switch (name as NSString).pathExtension.lowercased() {
        case "mov", "mp4", "avi", "mkv", "m4v": return ("film", .indigo)
        case "pdf": return ("doc.richtext.fill", .red)
        case "jpg", "jpeg", "png", "gif", "tiff", "webp", "heic", "raw": return ("photo.fill", .teal)
        case "mp3", "aac", "wav", "flac", "m4a": return ("music.note", .pink)
        case "zip", "rar", "7z", "tar", "gz": return ("archivebox.fill", .brown)
        case "iso", "dmg", "cdr": return ("opticaldisc", .blue)
        default: return ("doc", .secondary)
        }
    }

    var body: some View {
        let (symbol, color) = icon
        Image(systemName: problem ? "exclamationmark.triangle.fill" : symbol)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(problem ? Color.red : color)
            .frame(width: 23).accessibilityHidden(true)
    }
}

extension View {
    func discPanel(radius: CGFloat = 14) -> some View {
        self.background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: radius))
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}
