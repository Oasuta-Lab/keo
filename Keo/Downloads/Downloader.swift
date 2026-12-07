import Photos
import SwiftUI

@MainActor
final class Downloader: ObservableObject {
    enum Destination { case photos, share }

    struct SharePayload: Identifiable {
        let id = UUID()
        let urls: [URL]
    }

    @Published private(set) var job: DownloadJob?
    /// Cleared by the sheet when it goes away, whichever way it goes: that is when the copies
    /// have been handed over and can leave the device.
    @Published var share: SharePayload? {
        didSet {
            guard let gone = oldValue, gone.id != share?.id else { return }
            gone.urls.forEach { TemporaryDownloads.discard($0) }
        }
    }
    @Published var error: String?

    private var task: Task<Void, Never>?

    var isRunning: Bool { job != nil }

    init() {
        TemporaryDownloads.sweep()
    }

    /// `companions` are the hidden videos of Live Photos, by still: Photos gets the pair back.
    func save(_ items: [Item], companions: [Item.ID: Item] = [:],
              from client: FreeboxClient, to destination: Destination) {
        let plan = ExportPlan(items, companions: companions, toPhotos: destination == .photos)
        guard !plan.entries.isEmpty, task == nil else { return }
        task = Task { await run(plan, client: client, destination: destination) }
    }

    func cancel() {
        task?.cancel()
    }

    private func run(_ plan: ExportPlan, client: FreeboxClient, destination: Destination) async {
        defer {
            job = nil
            task = nil
        }

        if destination == .photos {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                error = "Keo n'a pas l'autorisation d'ajouter des photos. "
                      + "Réglages → Keo → Photos → Ajouter uniquement."
                return
            }
        }

        job = DownloadJob(total: plan.entries.count, completed: 0, currentName: "",
                          currentFraction: 0)
        var downloaded: [URL] = []

        for entry in plan.entries {
            if Task.isCancelled { break }
            let item = entry.item
            job?.currentName = item.name
            job?.currentFraction = 0
            // A Live Photo's two files share one step of the bar, the still first.
            let stillPortion = entry.pairedVideo == nil ? 1.0 : 0.5

            var fetched: [URL] = []
            do {
                let file = try await client.download(item.path) { [weak self] fraction in
                    Task { @MainActor in
                        self?.job?.currentFraction = fraction * stillPortion
                    }
                }
                fetched.append(file)
                switch destination {
                case .photos:
                    var video: URL?
                    if let paired = entry.pairedVideo {
                        let clip = try await client.download(paired.path) { [weak self] fraction in
                            Task { @MainActor in
                                self?.job?.currentFraction = 0.5 + fraction * 0.5
                            }
                        }
                        fetched.append(clip)
                        video = clip
                    }
                    try await Self.addToPhotos(file, pairedVideo: video, named: item.name,
                                               isVideo: item.kind == .video)
                    fetched.forEach { TemporaryDownloads.discard($0) }
                case .share:
                    downloaded.append(file)
                }
            } catch is CancellationError {
                fetched.forEach { TemporaryDownloads.discard($0) }
                break
            } catch {
                fetched.forEach { TemporaryDownloads.discard($0) }
                self.error = "\(item.name) : \(error.localizedDescription)"
                break
            }

            job?.completed += 1
        }

        if destination == .share, !downloaded.isEmpty, !Task.isCancelled {
            share = SharePayload(urls: downloaded)
        } else {
            downloaded.forEach { TemporaryDownloads.discard($0) }
        }
    }

    /// `nonisolated` and `static`, and that is the whole point.
    ///
    /// `performChanges` runs its block on `com.apple.PHPhotoLibrary.transaction.high`. As an
    /// instance method of this `@MainActor` class, the block inherited main-actor isolation,
    /// so Swift 6 inserted an isolation check that trapped the moment Photos called it —
    /// `dispatch_assert_queue_fail`, every single save. Nothing crosses in but `Sendable`
    /// values, so there is nothing for the actor to protect here.
    ///
    /// Photos copies rather than moves (`shouldMoveFile` off) so a refused pair can be retried
    /// as the still alone: the two halves are matched on Apple's identifier, and a pair Keo
    /// matched by name only is refused by Photos. Losing the movement beats losing the photo.
    nonisolated private static func addToPhotos(_ file: URL, pairedVideo: URL?, named name: String,
                                                isVideo: Bool) async throws {
        func add(withVideo video: URL?) async throws {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = name
                request.addResource(with: isVideo ? .video : .photo, fileURL: file,
                                    options: options)
                if let video {
                    request.addResource(with: .pairedVideo, fileURL: video, options: nil)
                }
            }
        }
        guard let pairedVideo else { return try await add(withVideo: nil) }
        do {
            try await add(withVideo: pairedVideo)
        } catch {
            try await add(withVideo: nil)
        }
    }
}

// MARK: - Views

struct DownloadBar: View {
    @ObservedObject var downloader: Downloader

    var body: some View {
        if let job = downloader.job {
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    Text(job.currentName)
                        .font(.footnote)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text("\(job.position) / \(job.total)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                    // "Arrêter" and not "Annuler": the undo banner can be on screen at the same
                    // time, and two buttons reading "Annuler" with opposite meanings is
                    // a trap. Stopping a download is also what this actually does.
                    Button("Arrêter") { downloader.cancel() }
                        .font(.footnote)
                }
                ProgressView(value: job.fraction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            // A card in the same floating family as the action bar, not a slab glued
            // underneath it.
            // Same family as the undo banner and the chips: floating, hence
            // `.ultraThinMaterial` and not an edge bar's background.
            .background(.ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.card,
                                             style: .continuous))
        }
    }
}

/// The system share sheet, presented by UIKit from where this sits, never as the content of a
/// SwiftUI `.sheet`.
///
/// Wrapped in a `.sheet` over the viewer's full-screen cover, the activity controller made the
/// cover's content disappear the moment it showed, and the cover came back as a new viewer when
/// it closed: open on the photo it was first opened on, its page fetching the original again.
/// The info panel, plain SwiftUI in the same kind of sheet, never did. Presented the way UIKit
/// expects it, the viewer underneath is left alone.
///
/// Clears the payload once the sheet is done, whichever way it was closed: that is what lets
/// the downloaded copies go.
struct SharePresenter: UIViewControllerRepresentable {
    @Binding var payload: Downloader.SharePayload?

    final class Coordinator {
        var shown: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        let coordinator = context.coordinator
        guard let payload else {
            if coordinator.shown != nil, host.presentedViewController is UIActivityViewController {
                coordinator.shown = nil
                host.dismiss(animated: true)
            }
            return
        }
        guard coordinator.shown != payload.id else { return }
        coordinator.shown = payload.id
        let binding = $payload
        let sheet = UIActivityViewController(activityItems: payload.urls,
                                             applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in
            MainActor.assumeIsolated {
                guard coordinator.shown == payload.id else { return }
                coordinator.shown = nil
                binding.wrappedValue = nil
            }
        }
        sheet.popoverPresentationController?.sourceView = host.view
        // Not from inside an update pass: UIKit refuses to present from a controller that is
        // still being laid out.
        DispatchQueue.main.async {
            guard coordinator.shown == payload.id, host.presentedViewController == nil else { return }
            host.present(sheet, animated: true)
        }
    }
}
