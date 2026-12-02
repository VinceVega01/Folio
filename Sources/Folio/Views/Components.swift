import SwiftUI
import AppKit

/// Displays a cached local cover image or falls back to a crisp macOS book-cover placeholder.
struct CoverImageView: View {
    let book: Book
    let database: BookDatabase
    var width: CGFloat = 110
    var height: CGFloat = 160
    var cornerRadius: CGFloat = 8

    @State private var localImage: NSImage?

    var body: some View {
        ZStack {
            if let nsImage = localImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                placeholderCover
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 5, x: 0, y: 2)
        .task(id: book.coverFilename) {
            loadLocalCover()
        }
    }

    private func loadLocalCover() {
        if let url = database.coverFileURL(filename: book.coverFilename),
           let img = NSImage(contentsOf: url) {
            localImage = img
        } else {
            localImage = nil
        }
    }

    private var placeholderCover: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [
                    book.bookType.accentColor.opacity(0.85),
                    book.bookType.accentColor.opacity(0.55)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Subtle book spine crease on left
            HStack(spacing: 0) {
                Color.black.opacity(0.18)
                    .frame(width: max(5, width * 0.06))
                Color.white.opacity(0.18)
                    .frame(width: 1)
                Spacer()
            }

            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: book.bookType.symbolName)
                    .font(.system(size: max(12, width * 0.16), weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                if width >= 70 {
                    Text(book.title)
                        .font(.system(size: max(9, min(12, width * 0.105)), weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                    if let vol = book.compactVolumeLabel {
                        Text(vol)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
            .padding(max(6, width * 0.08))
            .padding(.leading, max(3, width * 0.04))
        }
    }
}

struct BookTypeBadge: View {
    let type: BookType
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: type.symbolName)
                .font(.system(size: compact ? 9 : 10, weight: .semibold))
            Text(compact ? type.shortName : type.displayName)
                .font(.system(size: compact ? 10 : 11, weight: .medium))
        }
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 2 : 3)
        .background(type.accentColor.opacity(0.14))
        .foregroundStyle(type.accentColor)
        .clipShape(Capsule())
    }
}

struct VolumePillView: View {
    let slot: VolumeSlot
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 3) {
                Text("\(slot.number)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                if slot.isOwned {
                    Image(systemName: slot.isOmnibusCovered ? "square.stack.fill" : "checkmark")
                        .font(.system(size: 8, weight: .bold))
                } else {
                    Image(systemName: slot.isGapBetweenOwned ? "exclamationmark" : "plus")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(backgroundColor)
            .foregroundStyle(foregroundColor)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(borderColor, style: StrokeStyle(lineWidth: 1, dash: slot.isOwned ? [] : [3, 2]))
            )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private var backgroundColor: Color {
        if slot.isOwned {
            return Color.green.opacity(0.15)
        } else if slot.isGapBetweenOwned {
            return Color.red.opacity(0.15)
        } else {
            return Color.orange.opacity(0.12)
        }
    }

    private var foregroundColor: Color {
        if slot.isOwned {
            return Color.green
        } else if slot.isGapBetweenOwned {
            return Color.red
        } else {
            return Color.orange
        }
    }

    private var borderColor: Color {
        if slot.isOwned {
            return Color.green.opacity(0.35)
        } else if slot.isGapBetweenOwned {
            return Color.red.opacity(0.55)
        } else {
            return Color.orange.opacity(0.45)
        }
    }

    private var helpText: String {
        if slot.isOwned {
            return slot.isOmnibusCovered
                ? "Band \(slot.number) vorhanden (über Sammelband) – klicken zum Bearbeiten"
                : "Band \(slot.number) vorhanden – klicken zum Bearbeiten"
        } else if slot.isGapBetweenOwned {
            return "Band \(slot.number) FEHLT in deiner Reihe – klicken zum manuellen Hinzufügen"
        } else {
            return "Band \(slot.number) fehlt noch (Fortsetzung) – klicken zum manuellen Hinzufügen"
        }
    }
}
