import SwiftUI

enum DownloaderMode: String, Identifiable {
    case ytdlp
    case spotify

    var id: String { rawValue }
    var title: String { self == .ytdlp ? "yt-dlp" : "Spotify" }
}

struct DownloaderView: View {
    let mode: DownloaderMode

    @EnvironmentObject var service: DownloadService
    @EnvironmentObject var coordinator: WebViewCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var input = ""
    @State private var kind: DownloadKind = .audio
    @State private var heightIndex: Double = 0
    @State private var audioIndex: Double = 0
    @State private var showMover = false
    @AppStorage("defaultSubtitleLanguage") private var defaultSubtitleLanguage = "auto"
    @AppStorage("defaultAudioLanguage") private var defaultAudioLanguage = "auto"

    @State private var subtitleLanguage = "auto"
    @State private var audioTrackLanguage = "original"

    private var trimmed: String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Picker("Type", selection: $kind) {
                    ForEach(DownloadKind.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    TextField("Search, YouTube link or Spotify track link", text: $input)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit(run)
                    Button(action: run) {
                        Image(systemName: "magnifyingglass.circle.fill")
                            .font(.title2)
                    }
                    .disabled(trimmed.isEmpty || service.isBusy)
                }

                if service.isBusy {
                    VStack(spacing: 6) {
                        ProgressView(value: service.progress > 0 ? service.progress : nil)
                        Text(service.status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else if !service.status.isEmpty {
                    Text(service.status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let error = service.errorText {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let file = service.savedFile {
                    HStack(spacing: 12) {
                        Button {
                            showMover = true
                        } label: {
                            Label("Save to Files / iCloud…", systemImage: "folder")
                        }
                        .buttonStyle(.borderedProminent)
                        ShareLink(item: file) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if let options = service.options {
                    optionsCard(options)
                    Spacer()
                } else if !service.results.isEmpty {
                    List(Array(service.results.enumerated()), id: \.element.id) { index, result in
                        Button {
                            input = result.url
                            Task { await service.resolve(result.url) }
                        } label: {
                            resultRow(result, best: index == 0)
                        }
                        .buttonStyle(.plain)
                        .disabled(service.isBusy)
                    }
                    .listStyle(.plain)
                } else {
                    Spacer()
                }

                Text("On-device downloader: selected CC is saved as a separate .srt subtitle. \(DeviceInfo.summary)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            .navigationTitle("yt-dlp")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .fileMover(isPresented: $showMover, file: service.savedFile) { _ in }
            .onChange(of: service.options?.id) { _, _ in
                heightIndex = Double(max((service.options?.heights.count ?? 1) - 1, 0))
                audioIndex = Double(max((service.options?.audioKbps.count ?? 1) - 1, 0))

                subtitleLanguage = defaultSubtitleLanguage
                audioTrackLanguage = "original"
            }
            .onAppear(perform: prefill)
        }
    }

    // MARK: Quality options
    private func optionsCard(_ options: MediaOptions) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(options.title)
                .font(.headline)
                .lineLimit(2)

            if kind == .video {
                qualitySlider(label: "Video quality",
                              values: options.heights.map { "\($0)p" },
                              index: $heightIndex,
                              note: "Lowest step is 144p. Higher steps appear only if this phone can play them.")
            } else {
                qualitySlider(label: "Audio quality",
                              values: options.audioKbps.map { "\($0) kbps" },
                              index: $audioIndex,
                              note: "Minimum is 128 kbps unless the source only has lower.")
            }

            VStack(alignment: .leading, spacing: 8) {
                if options.subtitleLanguages.isEmpty {
                    Label(
                        "No CC tracks are available for this video.",
                        systemImage: "captions.bubble"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Picker("CC track", selection: $subtitleLanguage) {
                        Text("No subtitles").tag("none")

                        ForEach(options.subtitleLanguages) { choice in
                            Text(
                                choice.languageName +
                                (choice.isTranslated ? " (auto)" : "") +
                                (choice.isTranslated ? " (translated)" : "")
                            )
                            .tag(choice.id)
                        }
                    }
                }

                if options.audioLanguages.isEmpty {
                    Label(
                        "No selectable audio tracks are available for this video.",
                        systemImage: "waveform"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Picker("Audio track", selection: $audioTrackLanguage) {
                        ForEach(options.audioLanguages) { choice in
                            Text(
                                choice.displayName +
                                (choice.isAutoDubbed ? " (auto-dubbed)" : "") +
                                " · \(choice.highestKbps) kbps"
                            )
                            .tag(choice.id)
                        }
                    }
                }
            }
            .font(.subheadline)

            Button {
                Task {
                    await service.fetchCaptionsWithYtdlp(
                        language: subtitleLanguage == "none" ? nil : subtitleLanguage
                    )
                }
            } label: {
                Label("CC & lyrics (yt-dlp)", systemImage: "captions.bubble")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(service.isBusy)

            Button {
                startDownload(options)
            } label: {
                Label(kind == .audio ? "Download audio" : "Download video",
                      systemImage: "arrow.down.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(service.isBusy)
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func qualitySlider(label: String, values: [String], index: Binding<Double>, note: String) -> some View {
        if values.isEmpty {
            Text("No \(label.lowercased()) available for this video.")
                .foregroundStyle(.secondary)
        } else {
            HStack {
                Text(label)
                Spacer()
                Text(values[clamped(index.wrappedValue, count: values.count)])
                    .fontWeight(.semibold)
            }
            if values.count > 1 {
                Slider(value: index, in: 0...Double(values.count - 1), step: 1)
                HStack {
                    Text(values[0])
                    Spacer()
                    Text(values[values.count - 1])
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            } else {
                Text("Only one option is available.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text(note)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func clamped(_ value: Double, count: Int) -> Int {
        min(max(Int(value.rounded()), 0), max(count - 1, 0))
    }

    private func startDownload(_ options: MediaOptions) {
        let height = options.heights.isEmpty ? nil : options.heights[clamped(heightIndex, count: options.heights.count)]
        let kbps = options.audioKbps.isEmpty ? nil : options.audioKbps[clamped(audioIndex, count: options.audioKbps.count)]

        let subtitles = subtitleLanguage == "none" ? nil : subtitleLanguage
        let audioTrack = audioTrackLanguage == "auto" ? nil : audioTrackLanguage

        Task {
            await service.download(
                kind: kind,
                height: height,
                kbps: kbps,
                subtitleLanguage: subtitles,
                audioTrackLanguage: audioTrack
            )
        }
    }

    // MARK: Results
    private func resultRow(_ result: SearchResult, best: Bool) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: result.thumbnail) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color(.tertiarySystemBackground)
            }
            .frame(width: 64, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                if best {
                    Text("Best match")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tint)
                }
                Text(result.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(meta(result))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func meta(_ result: SearchResult) -> String {
        let time = String(format: "%d:%02d", result.duration / 60, result.duration % 60)
        return result.channel + " · " + time
    }

    // MARK: Actions
    private func prefill() {
        guard input.isEmpty, service.options == nil,
              let url = coordinator.currentURL,
              DownloadService.videoID(from: url.absoluteString) != nil else { return }
        input = url.absoluteString
        Task { await service.resolve(input) }
    }

    private func run() {
        guard !trimmed.isEmpty, !service.isBusy else { return }
        let text = trimmed
        Task { await service.resolve(text) }
    }
}
