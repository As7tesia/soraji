import SwiftUI

struct ProcessingView: View {
    let job: TranscriptionJob

    @State private var elapsed: TimeInterval = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 16) {
            Spacer()

            if case .error(let msg) = job.status {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)

                Text("Error")
                    .font(.headline)

                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            } else {
                ProgressView()
                    .controlSize(.large)

                Text(statusText)
                    .font(.body)
                    .foregroundStyle(.secondary)

                Text(formatElapsed(elapsed))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity)
        .onReceive(timer) { _ in
            elapsed = Date().timeIntervalSince(job.startedAt)
        }
    }

    private var statusText: String {
        switch job.status {
        case .downloading: return "Downloading audio..."
        case .transcribing: return "Transcribing with Whisper..."
        case .done: return "Done"
        case .error: return ""
        }
    }

    private func formatElapsed(_ t: TimeInterval) -> String {
        let m = Int(t) / 60
        let s = Int(t) % 60
        return String(format: "%d:%02d", m, s)
    }
}
