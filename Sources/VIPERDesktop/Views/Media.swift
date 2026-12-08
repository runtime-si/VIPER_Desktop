import AVKit
import SwiftUI

/// Polls one feed of the run (a JPEG the engine refreshes) and crossfades as frames arrive.
@MainActor
final class FeedLoader: ObservableObject {
    @Published var image: NSImage?
    @Published var updated = Date.distantPast
    private var task: Task<Void, Never>?
    private var key = ""

    func follow(engine: Engine?, runId: String?, name: String, interval: Double) {
        let next = "\(runId ?? "")/\(name)"
        guard next != key else { return }
        key = next
        task?.cancel()
        image = nil
        guard let engine, let runId else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                if let data = try? await engine.data(engine.feedURL(runId, name), timeout: 8),
                   let img = NSImage(data: data) {
                    self?.image = img
                    self?.updated = Date()
                }
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    func stop() { task?.cancel(); key = "" }
}

struct LiveFeed: View {
    @EnvironmentObject private var model: AppModel
    var name: String
    var interval: Double = 0.25
    @StateObject private var loader = FeedLoader()

    var body: some View {
        ZStack {
            if let image = loader.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .transition(.opacity)
            }
        }
        .onAppear { loader.follow(engine: model.engine, runId: model.runId, name: name, interval: interval) }
        .onChange(of: name) { _, n in loader.follow(engine: model.engine, runId: model.runId, name: n, interval: interval) }
        .onDisappear { loader.stop() }
    }
}

struct FilmPlayer: NSViewRepresentable {
    var url: URL
    var loop = false

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = loop ? .none : .floating
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = !loop
        view.allowsMagnification = true
        load(url, into: view, context: context)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if context.coordinator.url != url { load(url, into: view, context: context) }
    }

    private func load(_ url: URL, into view: AVPlayerView, context: Context) {
        context.coordinator.url = url
        if loop {
            let player = AVQueuePlayer()
            context.coordinator.looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            player.isMuted = true
            view.player = player
            player.play()
        } else {
            context.coordinator.looper = nil
            let player = AVPlayer(url: url)
            player.isMuted = true
            view.player = player
            player.play()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator {
        var url: URL?
        var looper: AVPlayerLooper?
    }
}
