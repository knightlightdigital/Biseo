import AppKit
import BiseoCore
import SwiftUI

struct AboutBiseoView: View {
    @Environment(AppState.self) private var appState

    private var appVersionText: String {
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String

        if let shortVersion, !shortVersion.isEmpty {
            if let buildNumber, !buildNumber.isEmpty, buildNumber != shortVersion {
                return "Version \(shortVersion) (\(buildNumber))"
            }
            return "Version \(shortVersion)"
        }
        return "Version 0.2.3"
    }

    private var logoImage: NSImage? {
        if let iconURL = Bundle.module.url(forResource: "biseo_icon", withExtension: "png"),
           let image = NSImage(contentsOf: iconURL) {
            return image
        }
        return NSApp?.applicationIconImage
    }

    var body: some View {
        VStack(spacing: 14) {
            if let logoImage {
                Image(nsImage: logoImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 88, height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            }

            VStack(spacing: 4) {
                Text("Biseo")
                    .font(.title.bold())
                HStack(spacing: 6) {
                    Text(appVersionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Alpha")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(appState.activeTheme.warning.color.opacity(0.18), in: Capsule())
                        .foregroundStyle(appState.activeTheme.warning.color)
                }
            }

            Text("Created by David Knighton of Knightlight Digital LLC")
                .font(.callout.weight(.medium))
                .multilineTextAlignment(.center)

            VStack(spacing: 8) {
                infoLinkRow(
                    label: "Website",
                    displayText: "https://knightlight.digital",
                    urlString: "https://knightlight.digital",
                    systemImage: "globe"
                )
                infoLinkRow(
                    label: "Support",
                    displayText: "david@knightlight.digital",
                    urlString: "mailto:david@knightlight.digital",
                    systemImage: "envelope"
                )
            }
            .padding(12)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    Text("License:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let licenseURL = URL(string: "https://polyformproject.org/licenses/noncommercial/1.0.0") {
                        Link("PolyForm Noncommercial License 1.0.0", destination: licenseURL)
                            .font(.caption.weight(.medium))
                    }
                }

                Text("Alpha software provided \"as is\" without warranty or service agreements. Source-available for personal, educational, and non-commercial use; commercial use is prohibited.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if let repoURL = URL(string: "https://github.com/knightlightdigital/Biseo") {
                    Link("github.com/knightlightdigital/Biseo", destination: repoURL)
                        .font(.caption2)
                }
            }
            .padding(.horizontal, 8)

            Divider()

            VStack(spacing: 3) {
                Text("Copyright © 2026 David Knighton, Knightlight Digital LLC. All rights reserved.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Text("Required Notice: Copyright 2026 David Knighton (https://github.com/knightlightdigital/Biseo)")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .frame(width: 400)
        .background(appState.activeTheme.background.color)
    }

    @ViewBuilder
    private func infoLinkRow(
        label: String,
        displayText: String,
        urlString: String,
        systemImage: String
    ) -> some View {
        HStack(spacing: 8) {
            Label(label, systemImage: systemImage)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)

            Spacer(minLength: 8)

            if let url = URL(string: urlString) {
                Link(displayText, destination: url)
                    .font(.caption)
            } else {
                Text(displayText)
                    .font(.caption)
            }
        }
    }
}
