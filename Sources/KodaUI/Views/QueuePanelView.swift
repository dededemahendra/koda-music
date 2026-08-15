import SwiftUI
import KodaCore

/// Right-hand drawer: what is playing, then what follows it.
///
/// Rows are addressed by their index in `model.queue`, which is play order, because that
/// is what the queue edit commands take. Reordering is drop-on-a-row rather than
/// `List`'s onMove, which does not exist on a LazyVStack.
struct QueuePanel: View {
    @EnvironmentObject private var model: AppModel
    let dismiss: () -> Void

    @State private var dropTargetIndex: Int?

    private var currentIndex: Int { model.currentQueueIndex }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.gapTight) {
                Text("Queue")
                    .font(.kodaTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text("\(model.queue.count)")
                    .font(.kodaNumericSmall)
                    .foregroundStyle(Theme.textTertiary)
                Spacer(minLength: 0)
                IconButton(symbol: "xmark", size: 10, help: "Close queue", action: dismiss)
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 44)

            Hairline()

            if model.queue.isEmpty {
                EmptyStateView(
                    symbol: "list.bullet",
                    title: "The queue is empty",
                    message: "Play an album or a track and it will fill up here."
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if currentIndex >= 0, currentIndex < model.queue.count {
                            label("NOW PLAYING")
                            row(at: currentIndex)
                        }

                        if currentIndex + 1 < model.queue.count {
                            label("NEXT UP")
                            ForEach((currentIndex + 1)..<model.queue.count, id: \.self) { index in
                                row(at: index)
                            }
                        }

                        // Tail target so a row can be dropped after the last one.
                        Color.clear
                            .frame(height: 40)
                            .dropDestination(for: String.self) { payloads, _ in
                                payloads.contains { move($0, before: model.queue.count) }
                            }
                    }
                    .padding(.bottom, 12)
                }
                .scrollIndicators(.never)
            }
        }
        .frame(width: Theme.queueWidth)
        .frame(maxHeight: .infinity)
        .background(Theme.elevated)
        .overlay(alignment: .leading) { Hairline(vertical: true) }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.kodaLabel)
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, 14)
            .padding(.top, Theme.gapWide)
            .padding(.bottom, Theme.gapTight)
    }

    @ViewBuilder
    private func row(at index: Int) -> some View {
        let track = model.queue[index]
        QueueRow(track: track, isCurrent: index == currentIndex) {
            model.play(track, in: model.queue)
        }
        .overlay(alignment: .top) {
            if dropTargetIndex == index {
                Rectangle().fill(Theme.accent).frame(height: 2)
            }
        }
        .draggable(TrackDrag.encode(queuePosition: index))
        .dropDestination(for: String.self) { payloads, _ in
            dropTargetIndex = nil
            return payloads.contains { move($0, before: index) }
        } isTargeted: { targeted in
            dropTargetIndex = targeted ? index : nil
        }
        .contextMenu {
            Button("Play") { model.play(track, in: model.queue) }
            Divider()
            Button("Remove from queue", role: .destructive) {
                model.removeFromQueue(orderedIndices: IndexSet(integer: index))
            }
        }
    }

    /// The queue's own drag carries a position, not a track id: the same track may sit
    /// in the queue twice and the two entries are different rows.
    private func move(_ payload: String, before index: Int) -> Bool {
        guard let from = TrackDrag.decodeQueuePosition(payload),
              from >= 0, from < model.queue.count
        else { return false }
        model.moveInQueue(orderedIndices: IndexSet(integer: from), to: index)
        return true
    }
}
