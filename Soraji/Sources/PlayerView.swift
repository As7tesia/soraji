import SwiftUI
import AppKit

// Tracks whether auto-scroll is active or the user is browsing freely.
// Listens for physical scroll wheel events (trackpad/mouse) to detect manual scrolling.
@Observable
class ScrollFollower {
    var isFollowing = true
    private var monitor: Any?

    func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            // Physical scroll input → user is browsing
            if event.scrollingDeltaY != 0 {
                self?.isFollowing = false
            }
            return event
        }
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }

    func returnToCurrent() {
        isFollowing = true
    }
}

struct PlayerView: View {
    let spaceId: String
    var store: SpaceStore

    @State private var audio = AudioManager()
    @State private var transcript: Transcript?
    @State private var subtitleOffset: Double = 0
    @State private var showTranslation = true
    @State private var searchText = ""
    @State private var showTranslationSheet = false
    @State private var isCalibrating = false
    @State private var follower = ScrollFollower()

    var body: some View {
        VStack(spacing: 0) {
            // Calibration banner
            if isCalibrating {
                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .foregroundStyle(Theme.accent)
                    Text("Tap the subtitle matching what you hear right now")
                        .font(.callout)
                    Spacer()
                    Button("Cancel") { isCalibrating = false }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Theme.accent.opacity(0.08))
                Divider()
            }

            subtitleList
            Divider()
            controlsBar
        }
        .searchable(text: $searchText, prompt: "Search transcript...")
        .navigationTitle(transcript?.metadata.title ?? "")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    isCalibrating.toggle()
                } label: {
                    Image(systemName: "tuningfork")
                }
                .foregroundStyle(isCalibrating ? Theme.accent : .secondary)
                .help("Calibrate subtitle offset")

                Button {
                    showTranslation.toggle()
                } label: {
                    Text("ZH")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(showTranslation ? Theme.accent.opacity(0.15) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 4))
                }
                .foregroundStyle(showTranslation ? Theme.accent : .secondary)
                .help("Toggle translation (T)")

                Button("Translate") {
                    showTranslationSheet = true
                }
                .help("Add Chinese translations")
            }
        }
        .onAppear { loadSpace(); follower.start() }
        .onDisappear { follower.stop() }
        .onChange(of: spaceId) { _, _ in loadSpace() }
        .onReceive(NotificationCenter.default.publisher(for: .playerToggle)) { _ in audio.togglePlayback() }
        .onReceive(NotificationCenter.default.publisher(for: .playerSkipBack)) { _ in audio.skip(-5) }
        .onReceive(NotificationCenter.default.publisher(for: .playerSkipForward)) { _ in audio.skip(5) }
        .onReceive(NotificationCenter.default.publisher(for: .playerToggleZH)) { _ in showTranslation.toggle() }
        .sheet(isPresented: $showTranslationSheet) {
            TranslationSheet(spaceId: spaceId, store: store) {
                transcript = store.loadTranscript(spaceId: spaceId)
            }
        }
    }

    private func loadSpace() {
        transcript = store.loadTranscript(spaceId: spaceId)
        if let url = store.findAudio(spaceId: spaceId) {
            audio.load(url: url, title: transcript?.metadata.title ?? "")
        }
        follower.isFollowing = true
    }

    // MARK: - Active segment

    private var activeSegmentId: Int? {
        guard let segs = transcript?.segments else { return nil }
        let adj = audio.currentTime - subtitleOffset
        for seg in segs.reversed() {
            if adj >= seg.start { return seg.id }
        }
        return nil
    }

    // MARK: - Filtered segments

    private var filteredSegments: [Segment] {
        guard let segs = transcript?.segments else { return [] }
        if searchText.isEmpty { return segs }
        let q = searchText.lowercased()
        return segs.filter {
            $0.text.lowercased().contains(q) ||
            ($0.zh ?? "").lowercased().contains(q)
        }
    }

    // MARK: - Subtitle list

    private var subtitleList: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filteredSegments) { seg in
                            SegmentRow(
                                segment: seg,
                                isActive: seg.id == activeSegmentId,
                                isPast: activeSegmentId != nil && seg.id < activeSegmentId!,
                                showTranslation: showTranslation,
                                isCalibrating: isCalibrating
                            )
                            .id(seg.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if isCalibrating {
                                    subtitleOffset = audio.currentTime - seg.start
                                    isCalibrating = false
                                } else {
                                    audio.seek(to: seg.start)
                                    if !audio.isPlaying { audio.play() }
                                    follower.isFollowing = true
                                }
                            }
                        }
                    }
                    .padding()
                    // Extra bottom padding so the last segment can scroll to the 1/3 position
                    .padding(.bottom, 200)
                }
                .onChange(of: activeSegmentId) { _, newId in
                    if let id = newId,
                       searchText.isEmpty,
                       !isCalibrating,
                       follower.isFollowing {
                        withAnimation(.easeInOut(duration: 0.6)) {
                            proxy.scrollTo(id, anchor: UnitPoint(x: 0, y: 0.33))
                        }
                    }
                }

                // Floating "return to current" button
                if !follower.isFollowing && activeSegmentId != nil {
                    Button {
                        follower.returnToCurrent()
                        if let id = activeSegmentId {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                proxy.scrollTo(id, anchor: UnitPoint(x: 0, y: 0.33))
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.down.to.line")
                            Text("Return to current")
                        }
                        .font(.caption)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.easeOut(duration: 0.2), value: follower.isFollowing)
                }
            }
        }
    }

    // MARK: - Controls

    private var controlsBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(formatTime(audio.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 45, alignment: .trailing)

                Slider(
                    value: Binding(
                        get: { audio.currentTime },
                        set: { audio.seek(to: $0) }
                    ),
                    in: 0...max(audio.duration, 0.01)
                )
                .tint(Theme.accent)

                Text(formatTime(audio.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 45, alignment: .leading)
            }

            HStack(spacing: 12) {
                Button("-15s") { audio.skip(-15) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .font(.caption)

                Button {
                    audio.togglePlayback()
                } label: {
                    Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                }
                .buttonStyle(.plain)

                Button("+15s") { audio.skip(15) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .font(.caption)

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: audio.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Slider(value: Binding(
                        get: { Double(audio.volume) },
                        set: { audio.volume = Float($0) }
                    ), in: 0...1)
                    .frame(width: 70)
                }

                Picker("", selection: $audio.rate) {
                    Text("0.5x").tag(Float(0.5))
                    Text("0.75x").tag(Float(0.75))
                    Text("1.0x").tag(Float(1.0))
                    Text("1.25x").tag(Float(1.25))
                    Text("1.5x").tag(Float(1.5))
                    Text("2.0x").tag(Float(2.0))
                }
                .frame(width: 75)

                HStack(spacing: 4) {
                    Button { subtitleOffset -= 0.5 } label: {
                        Image(systemName: "minus").font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Text(String(format: "%+.1fs", subtitleOffset))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(subtitleOffset != 0 ? Theme.accent : Color.secondary)
                        .frame(width: 40)

                    Button { subtitleOffset += 0.5 } label: {
                        Image(systemName: "plus").font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func formatTime(_ s: Double) -> String {
        guard s.isFinite else { return "0:00" }
        let total = Int(s)
        let h = total / 3600, m = (total % 3600) / 60, sec = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }
}

// MARK: - Segment row

struct SegmentRow: View {
    let segment: Segment
    let isActive: Bool
    let isPast: Bool
    let showTranslation: Bool
    var isCalibrating: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(formatTime(segment.start))
                .font(.caption.monospacedDigit())
                .foregroundStyle(isActive ? Theme.accent : Color.secondary)
                .frame(width: 45, alignment: .trailing)
                .padding(.top, hasFurigana ? 12 : 0)

            VStack(alignment: .leading, spacing: 3) {
                FuriganaText(tokens: segment.tokens)

                if showTranslation, let zh = segment.zh, !zh.isEmpty {
                    Text(zh)
                        .font(.subheadline)
                        .foregroundStyle(Theme.chinese)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isActive ? Theme.activeBg : Color.clear)
        )
        .opacity(isPast && !isActive && !isCalibrating ? 0.4 : 1)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isCalibrating ? Theme.accent.opacity(0.2) : Color.clear, lineWidth: 1)
        )
    }

    private var hasFurigana: Bool {
        segment.tokens.contains { $0.reading != nil }
    }

    private func formatTime(_ s: Double) -> String {
        let total = Int(s)
        let m = total / 60, sec = total % 60
        return String(format: "%d:%02d", m, sec)
    }
}
