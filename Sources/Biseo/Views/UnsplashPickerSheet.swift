import BiseoCore
import SwiftUI

struct UnsplashPickerSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let onInsertMarkdown: (String) -> Void

    @State private var query: String = ""
    @State private var orientation: UnsplashOrientation = .any
    @State private var photos: [UnsplashPhoto] = []
    @State private var currentPage: Int = 1
    @State private var isLoading: Bool = false
    @State private var insertingPhotoID: String?
    @State private var errorMessage: String?
    @State private var hasSearched: Bool = false

    private let columns = [
        GridItem(.adaptive(minimum: 185, maximum: 230), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            searchControls
            Divider()
            contentArea
            Divider()
            footerBar
        }
        .frame(width: 680, height: 550)
        .onAppear {
            orientation = appState.unsplashConfiguration.orientation
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "photo.stack")
                .font(.title3)
                .foregroundStyle(appState.activeTheme.accent.color)

            VStack(alignment: .leading, spacing: 1) {
                Text("Insert Photo from Unsplash")
                    .font(.headline)
                Text("Search and click any photo to hotlink into your note with photographer attribution.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Close") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Search Controls

    private var searchControls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search Unsplash (e.g. mountains, minimal desk, coffee)...", text: $query)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        runSearch(page: 1)
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
            )

            Picker("Orientation", selection: $orientation) {
                ForEach(UnsplashOrientation.allCases) { item in
                    Text(item.displayName).tag(item)
                }
            }
            .labelsHidden()
            .frame(width: 135)
            .onChange(of: orientation) { _, _ in
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasSearched {
                    runSearch(page: 1)
                }
            }

            Button("Search") {
                runSearch(page: 1)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isLoading || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Button {
                fetchRandom()
            } label: {
                Label("Random", systemImage: "dice")
            }
            .disabled(isLoading || insertingPhotoID != nil)
            .help("Fetch a random Unsplash photo (uses search query as optional topic)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Content

    @ViewBuilder
    private var contentArea: some View {
        if !appState.isUnsplashConfigured {
            ContentUnavailableView(
                "Unsplash Access Key Needed",
                systemImage: "key.fill",
                description: Text("Open Settings (⌘,) → Plugins → Unsplash and add your Unsplash Access Key to browse and insert photos.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isLoading && photos.isEmpty {
            VStack(spacing: 10) {
                ProgressView()
                Text("Searching Unsplash...")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, photos.isEmpty {
            ContentUnavailableView(
                "Could Not Load Photos",
                systemImage: "exclamationmark.triangle",
                description: Text(errorMessage)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if photos.isEmpty {
            ContentUnavailableView(
                hasSearched ? "No Photos Found" : "Search Unsplash Photography",
                systemImage: "photo.on.rectangle.angled",
                description: Text(
                    hasSearched
                        ? "Try a different keyword or switch the orientation filter."
                        : "Enter a keyword above or click Random to find high-resolution photography."
                )
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }

                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(photos) { photo in
                        photoCard(photo)
                    }
                }
                .padding(16)
            }
        }
    }

    private func photoCard(_ photo: UnsplashPhoto) -> some View {
        let isInserting = insertingPhotoID == photo.id
        let authorDisplayName = photo.authorName.isEmpty ? photo.authorUsername : photo.authorName

        return VStack(alignment: .leading, spacing: 6) {
            Button {
                insertPhoto(photo)
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.secondary.opacity(0.12))

                    if let previewStr = photo.urls.previewURL, let url = URL(string: previewStr) {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            case .failure:
                                Image(systemName: "photo")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                            default:
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    } else {
                        Image(systemName: "photo")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }

                    if isInserting {
                        Color.black.opacity(0.45)
                        VStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                            Text("Inserting...")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .frame(height: 126)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(insertingPhotoID != nil)
            .help("Insert this photo into the active note")

            VStack(alignment: .leading, spacing: 2) {
                Text(photo.displayAltText)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 3) {
                    Text("Photo by")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let authorURL = URL(string: photo.resolvedAuthorProfileURL) {
                        Link(authorDisplayName, destination: authorURL)
                            .font(.caption2)
                            .lineLimit(1)
                    } else {
                        Text(authorDisplayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text("on")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let unsplashURL = URL(string: UnsplashPhoto.unsplashReferralURL) {
                        Link("Unsplash", destination: unsplashURL)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(6)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            if let unsplashURL = URL(string: UnsplashPhoto.unsplashReferralURL) {
                Link("Photos provided by Unsplash", destination: unsplashURL)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !photos.isEmpty && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(spacing: 8) {
                    Button("Previous") {
                        runSearch(page: max(1, currentPage - 1))
                    }
                    .controlSize(.small)
                    .disabled(isLoading || currentPage <= 1)

                    Text("Page \(currentPage)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("Next") {
                        runSearch(page: currentPage + 1)
                    }
                    .controlSize(.small)
                    .disabled(isLoading || photos.count < 12)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Actions

    private func runSearch(page: Int) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isLoading = true
        errorMessage = nil
        hasSearched = true
        let config = appState.unsplashConfiguration
        let selectedOrientation = orientation
        let client = UnsplashClient(keyStorage: appState.apiKeyStorage)

        Task {
            do {
                let results = try await client.searchPhotos(
                    query: trimmed,
                    configuration: config,
                    perPage: 12,
                    page: page,
                    orientationOverride: selectedOrientation
                )
                await MainActor.run {
                    self.photos = results
                    self.currentPage = page
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }

    private func fetchRandom() {
        isLoading = true
        errorMessage = nil
        hasSearched = true
        let topic = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = appState.unsplashConfiguration
        let selectedOrientation = orientation
        let client = UnsplashClient(keyStorage: appState.apiKeyStorage)

        Task {
            do {
                let photo = try await client.randomPhoto(
                    query: topic.isEmpty ? nil : topic,
                    configuration: config,
                    orientationOverride: selectedOrientation
                )
                await MainActor.run {
                    self.photos = [photo]
                    self.currentPage = 1
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }

    private func insertPhoto(_ photo: UnsplashPhoto) {
        guard insertingPhotoID == nil else { return }
        insertingPhotoID = photo.id
        errorMessage = nil

        let config = appState.unsplashConfiguration
        let client = UnsplashClient(keyStorage: appState.apiKeyStorage)

        Task {
            do {
                let markdown = try UnsplashClient.formatHotlinkedImageMarkdown(
                    for: photo,
                    quality: config.imageQuality
                )
                _ = await client.triggerDownload(for: photo, configuration: config)
                await MainActor.run {
                    onInsertMarkdown(markdown)
                    appState.commandStatusMessage = "Inserted Unsplash photo by \(photo.authorName.isEmpty ? photo.authorUsername : photo.authorName)."
                    insertingPhotoID = nil
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    insertingPhotoID = nil
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
