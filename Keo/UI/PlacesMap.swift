import MapKit
import SwiftUI

/// Asks for the map, from Home or from a photo's info panel. Identifiable so a cover can
/// present it.
struct PlacesRequest: Identifiable {
    let id = UUID()
    /// The photo's spot, when opened from its info panel: the map starts there instead of
    /// fitting the whole library.
    var focus: PhotoFacts.Position?
}

/// The library on a map: clusters by area that come apart with the zoom, a tap opens the
/// photos of one as an ordinary grid.
///
/// Presented as a cover, so it is the root of its own stack: it declares the grid's
/// destinations here, once (`PushTargets`), and publishes its own path. Nothing else in it
/// declares any. The clustering lives in `PlaceClusters`, outside SwiftUI.
///
/// Nothing leaves the phone from here but what MapKit itself asks for its tiles: a cluster
/// is titled by when, not where. Only the info panel names a place (`PlaceNamer`).
struct PlacesMapView: View {
    let client: FreeboxClient
    var focus: PhotoFacts.Position?

    @Environment(\.dismiss) private var dismiss
    @State private var path = NavigationPath()
    @State private var photos: [PlacedPhoto] = []
    @State private var clusters: [PlaceClusters.Cluster] = []
    @State private var camera: MapCameraPosition = .automatic
    @State private var viewport: PlaceClusters.Viewport?
    @State private var loaded = false
    /// The camera is fitted to the photos once, on the first load that has any; after that it
    /// is the reader's.
    @State private var fitted = false
    @State private var reading = PlacePass.Progress()
    /// Photos still waiting for their position, when the box cannot be reached to read them.
    @State private var waiting = 0

    init(client: FreeboxClient, focus: PhotoFacts.Position? = nil) {
        self.client = client
        self.focus = focus
        // Centred on the photo at a neighbourhood's width, and counted as fitted so the first
        // load does not pull the camera back out to the whole library.
        if let focus {
            let region = PlaceClusters.Viewport(latitude: focus.latitude, longitude: focus.longitude,
                                                latitudeSpan: 0.02, longitudeSpan: 0.02)
            _viewport = State(initialValue: region)
            _fitted = State(initialValue: true)
            _camera = State(initialValue: .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: focus.latitude, longitude: focus.longitude),
                span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02))))
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            map
                .navigationTitle("Carte")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Fermer", systemImage: "xmark") { dismiss() }
                    }
                }
                .modifier(PushTargets(client: client, declare: true))
        }
        .environment(\.stackPath, $path)
        .task { await start() }
    }

    private var map: some View {
        Map(position: $camera) {
            ForEach(clusters) { cluster in
                Annotation("", coordinate: CLLocationCoordinate2D(latitude: cluster.latitude,
                                                                  longitude: cluster.longitude)) {
                    Button { open(cluster) } label: {
                        ClusterBubble(cluster: cluster, client: client)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Plural.count(cluster.count, "photo", "photos") + ", "
                                        + PlaceClusters.title(for: cluster.members))
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            let region = context.region
            viewport = PlaceClusters.Viewport(latitude: region.center.latitude,
                                              longitude: region.center.longitude,
                                              latitudeSpan: region.span.latitudeDelta,
                                              longitudeSpan: region.span.longitudeDelta)
            recluster()
        }
        .overlay {
            if loaded, photos.isEmpty, !reading.running {
                ContentUnavailableView {
                    Label("Aucune photo située", systemImage: "map")
                } description: {
                    Text(waiting > 0
                         ? "Les lieux de tes photos se liront sur le NAS au retour à la maison."
                         : "Aucune photo indexée ne porte de coordonnées GPS.")
                        .foregroundStyle(Theme.muted)
                }
                .padding()
                .background(.regularMaterial,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
                .padding(32)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let line = statusLine {
                Text(line)
                    .font(.footnote)
                    .fontDesign(.rounded)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 8)
            }
        }
    }

    /// Only while something is pending: a map that is complete has nothing to say about itself.
    private var statusLine: String? {
        if reading.running, reading.total > 0 {
            return "Lecture des lieux · \(reading.done.formatted()) sur \(reading.total.formatted())"
        }
        if waiting > 0, !photos.isEmpty {
            return Plural.count(waiting, "photo à situer", "photos à situer") + " au retour à la maison"
        }
        return nil
    }

    private func open(_ cluster: PlaceClusters.Cluster) {
        path.append(BrowserSource.results(title: PlaceClusters.title(for: cluster.members),
                                          items: cluster.members))
    }

    private func recluster() {
        guard let viewport else { return }
        let all = photos
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                PlaceClusters.cluster(all, in: viewport)
            }.value
            // A later camera move has already asked for another set.
            guard viewport == self.viewport else { return }
            clusters = found
        }
    }

    private func reload() async {
        photos = (try? await IndexStore.shared.placedPhotos()) ?? []
        if !fitted, let region = PlaceClusters.fitting(photos) {
            fitted = true
            viewport = region
            camera = .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: region.latitude, longitude: region.longitude),
                span: MKCoordinateSpan(latitudeDelta: region.latitudeSpan,
                                       longitudeDelta: region.longitudeSpan)))
        }
        recluster()
        loaded = true
    }

    /// Paints what the index already knows, then lets the reread fill in, refreshing the
    /// clusters each time a batch lands rather than at every photo.
    private func start() async {
        await reload()
        let home = await client.answers()
        if home { await PlacePass.shared.start(client: client) }
        reading = await PlacePass.shared.progress
        var shown = reading.done
        while reading.running, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            reading = await PlacePass.shared.progress
            if reading.done - shown >= 256 || !reading.running {
                shown = reading.done
                await reload()
            }
        }
        waiting = (try? await IndexStore.shared.placelessCount()) ?? 0
    }
}

/// A cluster: its newest photo, with how many it holds.
private struct ClusterBubble: View {
    let cluster: PlaceClusters.Cluster
    let client: FreeboxClient

    var body: some View {
        Thumb(item: cluster.cover, client: client, selected: nil, lookahead: [])
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.white, lineWidth: 2)
            }
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            .overlay(alignment: .topTrailing) {
                if cluster.count > 1 {
                    Text(cluster.count.formatted())
                        .font(.caption2.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(Color("OnAccent"))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.tint, in: Capsule())
                        .offset(x: 8, y: -8)
                }
            }
            .contentShape(Rectangle())
    }
}
