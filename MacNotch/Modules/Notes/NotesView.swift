// NotesView.swift
// Quick notes, save to Apple Notes via AppleScript (public/scriptable API).

import SwiftUI

struct NotesView: View {
    @State private var noteText = ""
    @State private var savedMessage: String?
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack {
                Text("Quick Note")
                    .font(.notch(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    saveToAppleNotes()
                } label: {
                    HStack(spacing: 4) {
                        if isSaving {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "square.and.arrow.up")
                        }
                        Text("Save to Notes")
                    }
                    .font(.notch(size: 11))
                    .foregroundStyle(.yellow)
                }
                .buttonStyle(.plain)
                .disabled(noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            // Text editor
            ZStack(alignment: .topLeading) {
                if noteText.isEmpty {
                    Text("Type a quick note…")
                        .font(.notch(size: 13))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.3)))
                        .padding(8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $noteText)
                    .font(.notch(size: 13))
                    .foregroundStyle(.white)
                    .scrollContentBackground(.hidden)
                    .background(Color.clear)
                    .padding(4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .padding(.horizontal, 12)

            // Footer
            HStack {
                Text("\(noteText.count) characters")
                    .font(.notch(size: 10))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.3)))
                Spacer()
                if let msg = savedMessage {
                    Text(msg)
                        .font(.notch(size: 11))
                        .foregroundStyle(.green.opacity(0.8))
                        .transition(.opacity)
                }
                Button("Clear") { noteText = "" }
                    .font(.notch(size: 11))
                    .foregroundStyle(.red.opacity(0.6))
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func saveToAppleNotes() {
        guard !noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isSaving = true

        let escapedText = appleScriptStringExpression(noteText)

        let script = """
        tell application "Notes"
            tell account "iCloud"
                make new note at folder "Notes" with properties {body:\(escapedText)}
            end tell
        end tell
        """

        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary?
            if let scriptObj = NSAppleScript(source: script) {
                scriptObj.executeAndReturnError(&error)
            }
            DispatchQueue.main.async {
                isSaving = false
                if error == nil {
                    savedMessage = "Saved to Notes ✓"
                    noteText = ""
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        savedMessage = nil
                    }
                } else {
                    savedMessage = "Save failed — check Notes permission"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        savedMessage = nil
                    }
                }
            }
        }
    }

    private func appleScriptStringExpression(_ value: String) -> String {
        let normalized = value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\0", with: "")
        let lines = normalized.components(separatedBy: "\n")
        var expressions: [String] = []

        for (lineIndex, line) in lines.enumerated() {
            let segments = line.components(separatedBy: "\t")
            for (segmentIndex, segment) in segments.enumerated() {
                let escaped = segment
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                expressions.append("\"\(escaped)\"")
                if segmentIndex < segments.count - 1 { expressions.append("tab") }
            }
            if lineIndex < lines.count - 1 { expressions.append("linefeed") }
        }

        return expressions.joined(separator: " & ")
    }
}
