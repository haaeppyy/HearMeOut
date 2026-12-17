import SwiftUI
import AVFoundation

/// The per-call detail sheet: who it was, how it went, and the redial and
/// save-contact actions.
struct CallDetailView: View {
    let call: RecentCall
    let history: [RecentCall]
    let profileName: String
    let messagesForCall: (UUID) -> [CallMessageRecord]
    let redial: () -> Void
    let saveContact: (Contact) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var contact: Contact?
    @State private var isAddingContact = false
    @State private var isShowingContactCard = false
    @State private var showsSavedItem = false
    @State private var selectedSavedConversationID: UUID?
    @State private var audioPlayer: AVAudioPlayer?
    @State private var isPlayingRecording = false
    @State private var recordingErrorMessage: String?

    init(call: RecentCall, history: [RecentCall], profileName: String, messagesForCall: @escaping (UUID) -> [CallMessageRecord], redial: @escaping () -> Void, saveContact: @escaping (Contact) -> Void) {
        self.call = call
        self.history = history
        self.profileName = profileName
        self.messagesForCall = messagesForCall
        self.redial = redial
        self.saveContact = saveContact
        _contact = State(initialValue: call.contact)
    }

    /// The top summary reflects the call record the user opened.
    private var latestCall: RecentCall { call }

    private var savedConversations: [RecentCall] {
        let calls = history.contains(where: { $0.id == call.id }) ? history : history + [call]
        return calls.filter(\.savedConversation).sorted { $0.date > $1.date }
    }

    private var hasSavedItem: Bool { latestCall.recordingDuration != nil }

    private var actionSize: CGFloat { 48 }

    var body: some View {
        ZStack {
            Color(uiColor: .systemGray6).ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ContactCallAvatar(contact: contact, fallbackName: call.displayLabel, size: 112)
                        .frame(width: 112, height: 112)
                        .padding(.top, 70)
                    Text(contact?.name ?? call.displayLabel)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(call.isMissedIncomingCall ? .red : .black)
                        .padding(.top, 18)
                    if let contact {
                        Text(contact.phoneNumber)
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                            .padding(.top, 5)
                    }

                    HStack(spacing: 40) {
                        detailAction(symbol: "square.and.arrow.down.fill", title: "Saved Calls") {
                            selectedSavedConversationID = nil
                            showsSavedItem = true
                        }
                        detailAction(symbol: "phone.fill", title: "Call", action: redialCall)
                        detailAction(symbol: "person.crop.circle.badge.plus", title: "Add Contact") {
                            isAddingContact = true
                        }
                    }
                    .padding(.top, 22)

                    callSummaryCard
                        .padding(.top, 24)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Call History")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                        callHistoryCard
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 20)
                    .padding(.bottom, 36)
                }
            }
            CircleActionButton(symbol: "chevron.left") { dismiss() }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 28)
                .padding(.top, 14)

            if isAddingContact {
                NewContactView(
                    initialPhoneNumber: contact?.phoneNumber ?? call.phoneNumber,
                    cancel: { isAddingContact = false },
                    save: { newContact in
                        saveContact(newContact)
                        contact = newContact
                        isAddingContact = false
                    }
                )
                .transition(.move(edge: .trailing))
            }

            if isShowingContactCard, let contact {
                contactCardOverlay(contact)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            if showsSavedItem {
                savedItemOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: isAddingContact)
        .animation(.easeInOut(duration: 0.22), value: isShowingContactCard)
        .animation(.easeInOut(duration: 0.22), value: showsSavedItem)
        .onDisappear { audioPlayer?.stop() }
        .alert("Recording unavailable", isPresented: Binding(
            get: { recordingErrorMessage != nil },
            set: { if !$0 { recordingErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { recordingErrorMessage = nil }
        } message: {
            Text(recordingErrorMessage ?? "This recording could not be opened.")
        }
    }

    private var callSummaryCard: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(latestCall.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.system(size: 14, weight: .regular))
                Spacer()
                Text(latestCall.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 14, weight: .regular))
            }
            if latestCall.isMissedIncomingCall {
                Text("Missed")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            } else {
                HStack(spacing: 5) {
                    Image(systemName: latestCall.historyDirectionSymbol)
                    Text(latestCall.historyDirectionLabel)
                    if latestCall.didConnect == true {
                        Text("·")
                        Text(durationText(for: latestCall.duration))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11, weight: .regular))
                .padding(.top, 4)
            }

            if hasSavedItem {
                Divider().padding(.top, 13)
                HStack(spacing: 10) {
                    if let recordingDuration = latestCall.recordingDuration {
                        savedContentAction(symbol: "record.circle", title: "Call recording", duration: recordingDuration)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                .padding(.top, 7)
            }
        }
        .padding(.horizontal, 20)
        .frame(width: 353, height: hasSavedItem ? 149 : 84)
        .background(Color(uiColor: .systemGray5).opacity(0.88), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
    }

    private var callHistoryCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(sortedHistory.enumerated()), id: \.element.id) { index, entry in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                            .font(.system(size: 14, weight: .regular))
                        if entry.isMissedIncomingCall {
                            Text("Missed")
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(.red)
                        } else {
                            HStack(spacing: 5) {
                                Image(systemName: entry.historyDirectionSymbol)
                                Text(entry.historyDirectionLabel)
                                if entry.didConnect == true {
                                    Text("·")
                                    Text(durationText(for: entry.duration))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .font(.system(size: 11, weight: .regular))
                        }
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 5) {
                        Text(entry.date.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 14, weight: .regular))
                        if entry.recordingDuration != nil {
                            Label("Saved Call", systemImage: "record.circle")
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 12)
                if index < sortedHistory.count - 1 { Divider() }
            }
        }
        .padding(.horizontal, 20)
        .frame(width: 353)
        .background(Color(uiColor: .systemGray5).opacity(0.88), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func detailAction(symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(.black)
                    .frame(width: actionSize, height: actionSize)
                    .background(Color(uiColor: .systemGray4).opacity(0.55), in: Circle())
                Text(title)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.black)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .frame(width: actionSize)
        }
        .buttonStyle(.plain)
    }

    private func savedContentAction(symbol: String, title: String, duration: TimeInterval?) -> some View {
        Button { toggleRecordingPlayback() } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 14, weight: .regular)).foregroundStyle(.primary)
                Spacer(minLength: 4)
                if let duration {
                    Text(humanDuration(duration))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .regular)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func contactCardOverlay(_ contact: Contact) -> some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea().onTapGesture { isShowingContactCard = false }
            VStack(spacing: 14) {
                ContactCallAvatar(contact: contact, fallbackName: contact.name, size: 72)
                Text(contact.name).font(.system(size: 20, weight: .semibold))
                Text(contact.phoneNumber).font(.system(size: 15)).foregroundStyle(.secondary)
                Button("Done") { isShowingContactCard = false }
                    .font(.system(size: 14, weight: .medium))
                    .padding(.top, 4)
            }
            .padding(24)
            .frame(width: 280)
            .background(Color(uiColor: .systemGray6), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    @ViewBuilder
    private var savedItemOverlay: some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea().onTapGesture { showsSavedItem = false }
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    if selectedSavedConversationID != nil {
                        Button {
                            selectedSavedConversationID = nil
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 15, weight: .medium))
                        }
                        .buttonStyle(.plain)
                    }
                    Text(selectedSavedConversation.map(conversationTitle) ?? "Saved Calls")
                        .font(.system(size: 18, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    Button { showsSavedItem = false } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .medium))
                    }
                    .buttonStyle(.plain)
                }

                if let conversation = selectedSavedConversation {
                    let messages = messagesForCall(conversation.id)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            if !conversation.transcript.isEmpty {
                                ForEach(conversation.transcript) { segment in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(speakerName(for: segment, in: conversation))
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                        Text(segment.text)
                                            .font(.system(size: 15))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            } else {
                                ForEach(messages) { message in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(speakerName(for: message, in: conversation))
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                        Text(message.body)
                                            .font(.system(size: 15))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                        }
                    }
                } else if savedConversations.isEmpty {
                    Text("No saved conversations yet.")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(savedConversations.enumerated()), id: \.element.id) { index, conversation in
                                Button {
                                    selectedSavedConversationID = conversation.id
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(conversation.date.formatted(date: .abbreviated, time: .omitted))
                                                .font(.system(size: 15, weight: .medium))
                                                .foregroundStyle(.primary)
                                            Text(conversation.date.formatted(date: .omitted, time: .shortened))
                                                .font(.system(size: 13))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 12)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if index < savedConversations.count - 1 { Divider() }
                            }
                        }
                    }
                }

            }
            .padding(20)
            .frame(width: 320, height: 420, alignment: .leading)
            .background(Color(uiColor: .systemGray6), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private var selectedSavedConversation: RecentCall? {
        guard let selectedSavedConversationID else { return nil }
        return savedConversations.first { $0.id == selectedSavedConversationID }
    }

    private func conversationTitle(_ conversation: RecentCall) -> String {
        "\(conversation.date.formatted(date: .abbreviated, time: .omitted)) · \(conversation.date.formatted(date: .omitted, time: .shortened))"
    }

    private func speakerName(for segment: TranscriptSegment, in conversation: RecentCall) -> String {
        switch segment.speaker {
        case .me:
            let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "You" : name
        case .them:
            return conversation.contact?.name ?? conversation.displayLabel
        case .unknown:
            return "Unknown"
        }
    }

    private func speakerName(for message: CallMessageRecord, in conversation: RecentCall) -> String {
        switch message.speaker {
        case .me:
            let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "You" : name
        case .them:
            return conversation.contact?.name ?? conversation.displayLabel
        case .unknown: return "Unknown"
        }
    }

    private func durationText(for duration: TimeInterval) -> String {
        let seconds = max(0, Int(duration))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private var sortedHistory: [RecentCall] {
        let calls = history.contains(where: { $0.id == call.id }) ? history : history + [call]
        return calls.sorted { $0.date > $1.date }
    }

    private func toggleRecordingPlayback() {
        if isPlayingRecording {
            audioPlayer?.pause()
            isPlayingRecording = false
            return
        }
        if let audioPlayer {
            isPlayingRecording = audioPlayer.play()
            return
        }
        guard let path = latestCall.recordingFilePath else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
            audioPlayer = player
            isPlayingRecording = player.play()
        } catch {
            recordingErrorMessage = error.localizedDescription
        }
    }

    private func humanDuration(_ duration: TimeInterval) -> String {
        let seconds = max(0, Int(duration))
        let minutes = seconds / 60
        let remainder = seconds % 60
        if minutes == 0 { return "\(remainder) sec" }
        return remainder == 0 ? "\(minutes) min" : "\(minutes) min \(remainder) sec"
    }

    private func redialCall() {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: redial)
    }
}
