// NotesView.swift
// Quick notes, save to Apple Notes via AppleScript (public/scriptable API).

import SwiftUI

struct NotesView: View {
    @State private var noteText = ""
    @State private var savedMessage: String?
    @State private var isSaving = false

    private var tint: Color { NotchTab.notes.accent }
    private var isEmpty: Bool { noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                IconBadge(systemName: "note.text", tint: tint)
                Text("Quick Note")
                    .font(.notch(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                if let msg = savedMessage {
                    Label(msg, systemImage: "checkmark.circle.fill")
                        .font(.notch(size: 11, weight: .semibold))
                        .foregroundStyle(NotchTab.system.accent)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
                Spacer()
                Button { noteText = "" } label: {
                    SecondaryCircleLabel(systemName: "trash", size: 28)
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(noteText.isEmpty)
                .help("Clear note")
                .accessibilityLabel("Clear note")

                Button {
                    saveToAppleNotes()
                } label: {
                    HStack(spacing: 6) {
                        if isSaving {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "square.and.arrow.down.fill")
                        }
                        Text("Save to Notes")
                    }
                    .font(.notch(size: 12, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(Capsule().fill(Color.white))
                    .shadow(color: tint.opacity(isEmpty ? 0 : 0.5), radius: 8)
                    .opacity(isEmpty ? 0.5 : 1)
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(isEmpty || isSaving)
            }

            ZStack(alignment: .topLeading) {
                if noteText.isEmpty {
                    Text("Jot something down…")
                        .font(.notch(size: 14))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.45)))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $noteText)
                    .font(.notch(size: 14))
                    .foregroundStyle(.white)
                    .scrollContentBackground(.hidden)
                    .background(Color.clear)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .notchCard(tint: tint, padding: 10)
            .overlay(alignment: .bottomTrailing) {
                Text("\(noteText.count)")
                    .font(.notch(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
                    .padding(10)
                    .accessibilityLabel("\(noteText.count) characters")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .animation(AnimationConstants.snappy, value: savedMessage)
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
