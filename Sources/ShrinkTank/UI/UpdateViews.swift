import AppKit
import SwiftUI

/// A small red "something's new" dot, like the ones macOS uses.
struct UpdateDot: View {
    var size: CGFloat = 8
    var body: some View {
        Circle().fill(Color(nsColor: .systemRed))
            .frame(width: size, height: size)
            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
            .transition(.scale.combined(with: .opacity))
    }
}

/// Shown at the top of Settings → General while a newer version is waiting.
struct UpdateBanner: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        if let update = updater.available {
            Section {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Color.accentColor)
                        .overlay(alignment: .topTrailing) { UpdateDot(size: 9).offset(x: 2, y: -2) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ShrinkTank \(update.version) is available").font(.system(size: 13.5, weight: .semibold))
                        HStack(spacing: 6) {
                            Text("You have \(updater.currentVersion)").foregroundStyle(.secondary)
                            Text("·").foregroundStyle(.tertiary)
                            Button("What’s New") { NSWorkspace.shared.open(update.notesURL) }
                                .buttonStyle(.link)
                        }
                        .font(.caption)
                    }
                    Spacer(minLength: 8)
                    UpdateActionButton(update: update)
                }
                .padding(.vertical, 2)
                if case .failed(let message) = updater.phase {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !updater.canUpdateInPlace {
                    Text("Run ShrinkTank from Applications to update it in place.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct UpdateActionButton: View {
    let update: AvailableUpdate
    @ObservedObject var updater = Updater.shared

    var body: some View {
        switch updater.phase {
        case .downloading:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Downloading…").foregroundStyle(.secondary) }
                .font(.callout)
        case .installing:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Restarting…").foregroundStyle(.secondary) }
                .font(.callout)
        case .failed:
            Button("Try Again") { updater.installAndRestart() }.buttonStyle(.borderedProminent)
        default:
            Button("Install & Restart") { updater.installAndRestart() }
                .buttonStyle(.borderedProminent)
                .disabled(!updater.canUpdateInPlace)
        }
    }
}

/// Status line plus a manual check, for About.
struct UpdateStatusRow: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        HStack(spacing: 8) {
            if updater.phase == .checking {
                ProgressView().controlSize(.small)
                Text("Checking…").foregroundStyle(.secondary)
            } else {
                Text(status).foregroundStyle(updater.lastCheckError != nil ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                Button("Check Now") { Task { await updater.check() } }
                    .disabled(!updater.canUpdateInPlace)
            }
        }
        .font(.callout)
    }

    private var status: String {
        if let error = updater.lastCheckError { return error }
        if let update = updater.available { return "Version \(update.version) is available" }
        guard let last = updater.lastChecked else { return "Not checked yet" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return "Up to date · checked \(f.localizedString(for: last, relativeTo: Date()))"
    }
}
