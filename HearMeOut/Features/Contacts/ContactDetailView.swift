import SwiftUI
import UIKit

/// The contact detail sheet: photo, quick actions, phone, extra details and
/// the call history for that contact.
struct ContactDetailView: View {
    let contact: Contact
    let callHistory: [RecentCall]
    let close: () -> Void
    let update: (Contact) -> Void
    let delete: (Contact) -> Void
    let startAudioCall: (Contact) -> Void
    @State private var isEditing = false
    @State private var shareFile: ContactShareFile?

    private var additionalDetailRows: [(label: String, value: String)] {
        contact.details
            .filter {
                !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !["First name", "Last name", "Company"].contains($0.key) &&
                $0.value != contact.phoneNumber
            }
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { ($0.key, $0.value) }
    }

    var body: some View {
        ZStack {
            Color(uiColor: .systemGray6).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    ContactAvatar(contact: contact, size: 194)
                        .padding(.top, 86)
                    Text(contact.name)
                        .font(.system(size: 30, weight: .semibold))
                        .padding(.top, 32)

                    HStack(spacing: 40) {
                        ContactQuickAction(symbol: "square.and.arrow.up.fill", title: "Share", action: shareContact)
                        ContactQuickAction(symbol: contact.isFavorite ? "heart.fill" : "heart", title: "Favourite") {
                            var revised = contact
                            revised.isFavorite.toggle()
                            update(revised)
                        }
                        ContactQuickAction(symbol: "phone.fill", title: "Call") { startAudioCall(contact) }
                    }
                    .padding(.top, 28)

                    VStack(alignment: .leading, spacing: 0) {
                        Divider()
                        Text("Phone")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.top, 24)
                        Text(contact.phoneNumber)
                            .font(.system(size: 20, weight: .medium))
                            .padding(.top, 8)
                            .padding(.bottom, 24)

                        if !additionalDetailRows.isEmpty {
                            Divider()
                            ForEach(additionalDetailRows, id: \.label) { row in
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(row.label)
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    Text(row.value)
                                        .font(.system(size: 20, weight: .medium))
                                }
                                .padding(.vertical, 19)
                            }
                        }
                        if !callHistory.isEmpty {
                            Divider()
                            Text("Call History")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.top, 24)
                                .padding(.bottom, 16)
                            ContactCallHistory(entries: callHistory)
                        }
                    }
                    .padding(.horizontal, 36)
                    .padding(.top, 40)
                    .padding(.bottom, 36)
                }
            }
            ZStack {
                ContactDetailActionButton(symbol: "chevron.left", action: close)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ContactDetailEditButton { isEditing = true }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 21)
            .padding(.top, 22)
            .frame(height: 72, alignment: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if isEditing {
                NewContactView(
                    contactToEdit: contact,
                    cancel: { isEditing = false },
                    save: { update($0); isEditing = false },
                    deleteContact: { delete(contact) },
                    blockContact: {
                        var revised = contact
                        revised.isBlocked = true
                        update(revised)
                        isEditing = false
                    }
                )
                .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: isEditing)
        .sheet(item: $shareFile, onDismiss: removeTemporaryShareFile) { shareFile in
            ContactActivityView(items: [shareFile.url])
        }
    }

    private func shareContact() {
        let nameParts = contact.name.split(separator: " ", maxSplits: 1).map(String.init)
        let firstName = nameParts.first ?? contact.name
        let lastName = nameParts.dropFirst().first ?? ""
        let note = contact.details
            .filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.value != contact.phoneNumber }
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { "\($0.key): \($0.value)" }
            .joined(separator: "\n")
        let lines = [
            "BEGIN:VCARD",
            "VERSION:3.0",
            "N:\(escapeVCard(lastName));\(escapeVCard(firstName));;;",
            "FN:\(escapeVCard(contact.name))",
            "TEL;TYPE=CELL:\(escapeVCard(contact.phoneNumber))"
        ] + (note.isEmpty ? [] : ["NOTE:\(escapeVCard(note))"]) + ["END:VCARD", ""]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).vcf")
        do {
            try lines.joined(separator: "\r\n").write(to: url, atomically: true, encoding: .utf8)
            // Present from a single identifiable item so SwiftUI creates the
            // activity controller only after the vCard is ready.
            shareFile = ContactShareFile(url: url)
        } catch {
            shareFile = nil
        }
    }

    private func escapeVCard(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    private func removeTemporaryShareFile() {
        guard let shareFile else { return }
        try? FileManager.default.removeItem(at: shareFile.url)
        self.shareFile = nil
    }
}

/// Shared top-bar controls used by both contact detail cards.
struct ContactDetailActionButton: View {
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: symbol == "checkmark" ? 24 : 22, weight: .medium))
                .foregroundStyle(.black)
                .frame(width: 50, height: 50)
                .background(.ultraThinMaterial, in: Circle())
                .overlay { Circle().stroke(.white.opacity(0.9), lineWidth: 0.8) }
        }
        .buttonStyle(.plain)
    }
}

struct ContactDetailEditButton: View {
    let action: () -> Void

    var body: some View {
        Button("Edit", action: action)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(.black)
            .frame(width: 72, height: 50)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay { Capsule().stroke(.white.opacity(0.9), lineWidth: 0.8) }
            .buttonStyle(.plain)
    }
}

private struct ContactShareFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// One of the round quick-action buttons under the contact's name.
private struct ContactQuickAction: View {
    let symbol: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(.black)
                    .frame(width: 48, height: 48)
                    .background(Color(uiColor: .systemGray5).opacity(0.85), in: Circle())
                Text(title).font(.system(size: 14)).foregroundStyle(.black)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Real calls for the contact, using the compact history card layout.
private struct ContactCallHistory: View {
    let entries: [RecentCall]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                HStack {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                            .font(.system(size: 18, weight: .medium))
                        if entry.isMissedIncomingCall {
                            Text("Missed")
                                .font(.system(size: 15))
                                .foregroundStyle(.red)
                        } else {
                            Label(summary(for: entry), systemImage: entry.historyDirectionSymbol)
                                .font(.system(size: 15))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 17, weight: .medium))
                }
                .padding(.vertical, 12)
                if index < entries.count - 1 { Divider() }
            }
        }
        .padding(.horizontal, 26)
        .background(Color(uiColor: .systemGray5).opacity(0.86), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func summary(for call: RecentCall) -> String {
        guard call.didConnect == true else { return call.historyDirectionLabel }
        let minutes = max(1, Int((call.duration / 60).rounded()))
        return "\(call.historyDirectionLabel) · \(minutes) mins"
    }
}


/// Presents the system share sheet for a generated vCard file.
private struct ContactActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
