import SwiftUI
import AVKit

struct ClipsSheet: View {
    @ObservedObject var storageManager: StorageManager
    let mode: StorageMode
    let onDismiss: () -> Void

    @State private var clips: [RecordedClip] = []
    @State private var playingURL: URL?

    var body: some View {
        NavigationView {
            Group {
                if clips.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "video.slash")
                            .font(.system(size: 40))
                            .foregroundColor(.secondary)
                        Text("No videos found in this folder")
                            .foregroundColor(.secondary)
                    }
                } else {
                    List(clips) { clip in
                        Button {
                            playingURL = clip.url
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "play.circle.fill")
                                    .font(.title2)
                                    .foregroundColor(.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(clip.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Text("\(Formatters.bytes(clip.sizeBytes)) • \(clip.modifiedDate.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Text(clip.isExternalUSB ? "USB" : "DEV")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(clip.isExternalUSB ? Color.green.opacity(0.25) : Color.gray.opacity(0.25))
                                    .foregroundColor(clip.isExternalUSB ? .green : .secondary)
                                    .cornerRadius(6)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Recorded Clips")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        clips = storageManager.listClips(mode: mode)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDismiss)
                }
            }
            .onAppear {
                clips = storageManager.listClips(mode: mode)
            }
            .sheet(isPresented: Binding(get: { playingURL != nil }, set: { if !$0 { playingURL = nil } })) {
                if let url = playingURL {
                    VideoPlayer(player: AVPlayer(url: url))
                        .ignoresSafeArea()
                }
            }
        }
    }
}
