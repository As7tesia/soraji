import SwiftUI
import AppKit

struct TranslationSheet: View {
    let spaceId: String
    var store: SpaceStore
    var onMerge: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pastedText = ""
    @State private var statusMessage = ""
    @State private var prompt = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Chinese Translations")
                .font(.headline)

            Text("Copy the prompt below, paste into a chatbot, then paste the response JSON here.")
                .font(.caption)
                .foregroundStyle(.secondary)

            // Prompt area
            GroupBox {
                ScrollView {
                    Text(prompt)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 100)
            } label: {
                HStack {
                    Text("Prompt")
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(prompt, forType: .string)
                        statusMessage = "Copied to clipboard"
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            // Paste area
            GroupBox("Paste translation JSON") {
                TextEditor(text: $pastedText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(height: 150)
            }

            // Actions
            HStack {
                if !statusMessage.isEmpty {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button("Merge") { merge() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(pastedText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 600)
        .onAppear {
            prompt = store.translationPrompt(spaceId: spaceId) ?? ""
        }
    }

    private func merge() {
        let raw = pastedText.trimmingCharacters(in: .whitespaces)
        guard let data = raw.data(using: .utf8) else {
            statusMessage = "Invalid text"
            return
        }

        do {
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                statusMessage = "Expected a JSON object"
                return
            }

            let translations: [String: String]
            if let t = json["translations"] as? [String: String] {
                translations = t
            } else if let direct = json as? [String: String] {
                translations = direct
            } else {
                statusMessage = "Expected {\"translations\": {\"0\": \"...\", ...}}"
                return
            }

            let count = store.mergeTranslations(spaceId: spaceId, translations: translations)
            statusMessage = "Merged \(count) translations"
            onMerge()

            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                dismiss()
            }
        } catch {
            statusMessage = "JSON parse error: \(error.localizedDescription)"
        }
    }
}
