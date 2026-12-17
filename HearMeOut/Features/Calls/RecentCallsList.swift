import SwiftUI

/// The list of recent calls shown on the Calls tab.
struct RecentCallsList: View {
    let calls: [RecentCall]
    let open: (RecentCall) -> Void
    let redial: (RecentCall) -> Void
    @Binding var selectedCallIDs: Set<UUID>

    @State private var longPressedCallID: UUID?

    private var isSelecting: Bool { !selectedCallIDs.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 16) {
                    ForEach(calls) { call in
                        callRow(call)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 30)
                .padding(.bottom, 18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.18), value: isSelecting)
    }

    private func callRow(_ call: RecentCall) -> some View {
        HStack(spacing: 12) {
            Button {
                if longPressedCallID == call.id {
                    longPressedCallID = nil
                } else if isSelecting {
                    toggleSelection(call)
                } else {
                    open(call)
                }
            } label: {
                HStack(spacing: 12) {
                    if selectedCallIDs.contains(call.id) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.blue, in: Circle())
                    } else {
                        ContactCallAvatar(contact: call.contact, fallbackName: call.displayLabel)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(call.displayLabel)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(call.isMissedIncomingCall ? .red : .black)
                        if !call.isMissedIncomingCall {
                            Label("mobile", systemImage: call.historyDirectionSymbol)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Text(call.date.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isSelecting {
                Button { redial(call) } label: {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.blue)
                        .frame(width: 32, height: 32)
                        .background(Color.blue.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .frame(width: 342, height: 75)
        .background(Color(uiColor: .systemGray5).opacity(0.9), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        // Attach the long press to the whole card, outside the child Button,
        // and recognize it simultaneously so ScrollView/button gestures don't
        // swallow the selection gesture.
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5, maximumDistance: 14)
                .onEnded { _ in
                    longPressedCallID = call.id
                    toggleSelection(call)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        if longPressedCallID == call.id { longPressedCallID = nil }
                    }
                }
        )
    }

    private func toggleSelection(_ call: RecentCall) {
        if selectedCallIDs.contains(call.id) {
            selectedCallIDs.remove(call.id)
        } else {
            selectedCallIDs.insert(call.id)
        }
    }
}
