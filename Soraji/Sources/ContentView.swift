import SwiftUI
import AppKit

struct ContentView: View {
    var store: SpaceStore
    @State private var selectedSpaceId: String?
    @State private var urlInput = ""

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .onAppear { installSpaceBarMonitor() }
    }

    /// Intercepts bare space bar for play/pause, but lets it through when typing in a text field.
    private func installSpaceBarMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 49 else { return event } // 49 = space bar
            // Don't intercept when typing in a text field
            if let firstResponder = event.window?.firstResponder,
               firstResponder is NSTextView {
                return event
            }
            NotificationCenter.default.post(name: .playerToggle, object: nil)
            return nil // consume
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $selectedSpaceId) {
            // Home / new space — always at the top
            Section {
                Label("New Space", systemImage: "plus.circle")
                    .foregroundStyle(selectedSpaceId == nil ? .primary : .secondary)
                    .contentShape(Rectangle())
                    .onTapGesture { selectedSpaceId = nil }
            }

            // Library
            Section("Library") {
                ForEach(store.spaces) { space in
                    SpaceRow(space: space)
                        .tag(space.id as String?)
                        .contextMenu {
                            Button("Delete", role: .destructive) {
                                if selectedSpaceId == space.id { selectedSpaceId = nil }
                                store.deleteSpace(spaceId: space.id)
                            }
                        }
                }

                // In-progress jobs
                ForEach(inProgressJobIds, id: \.self) { jobId in
                    if let job = store.activeJobs[jobId] {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(job.title ?? jobId)
                                    .lineLimit(1)
                                Text(statusLabel(job.status))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                        }
                        .tag(jobId as String?)
                    }
                }
            }
        }
        .navigationTitle("Soraji")
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 260, max: 350)
    }

    private var inProgressJobIds: [String] {
        store.activeJobs.keys
            .filter { id in
                let job = store.activeJobs[id]!
                return job.status != .done && !store.spaces.contains { $0.id == id }
            }
            .sorted()
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if let id = selectedSpaceId,
           let job = store.activeJobs[id],
           job.status != .done {
            ProcessingView(job: job)
        } else if let id = selectedSpaceId,
                  store.spaces.contains(where: { $0.id == id }) {
            PlayerView(spaceId: id, store: store)
        } else {
            newSpaceView
        }
    }

    // MARK: - New space

    private var newSpaceView: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 2) {
                Text("空字")
                    .font(.system(size: 72, weight: .ultraLight))
                    .foregroundStyle(.primary.opacity(0.6))
                Text("Soraji")
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                TextField("Paste X Space URL...", text: $urlInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3)
                    .frame(maxWidth: 560)
                    .onSubmit { startFromURL() }

                Button("Start") { startFromURL() }
                    .controlSize(.large)
                    .disabled(urlInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.top, 36)

            Button("or choose a local audio file") {
                if let path = store.pickLocalFile() {
                    let id = store.startProcessing(source: path)
                    selectedSpaceId = id
                }
            }
            .buttonStyle(.link)
            .foregroundStyle(.tertiary)
            .padding(.top, 14)

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func startFromURL() {
        let url = urlInput.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty else { return }
        let id = store.startProcessing(source: url)
        selectedSpaceId = id
        urlInput = ""
    }

    // MARK: - Helpers

    private func statusLabel(_ status: JobStatus) -> String {
        switch status {
        case .downloading: return "Downloading..."
        case .transcribing: return "Transcribing..."
        case .done: return "Done"
        case .error(let msg): return "Error: \(msg)"
        }
    }
}

// MARK: - Space row

struct SpaceRow: View {
    let space: SpaceInfo

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(space.title)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text(formatDuration(space.duration))
                    Text("·")
                    Text("\(space.segmentCount) seg")
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }

            Spacer()

            if space.hasTranslation {
                Circle()
                    .fill(Theme.chinese.opacity(0.7))
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.vertical, 2)
    }

    private func formatDuration(_ s: Double) -> String {
        let total = Int(s)
        let h = total / 3600, m = (total % 3600) / 60, sec = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }
}
