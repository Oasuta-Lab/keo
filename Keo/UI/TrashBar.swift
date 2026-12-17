import SwiftUI

/// « Envoyer dans la corbeille », at the foot of the pile: the one gesture that changes the
/// NAS, so it only shows when the box answers, and asks exactly once.
///
/// In the accent, filled, rather than the system's destructive red on grey: that red read at
/// 2.94:1 on a light page and nothing about the gesture destroys. The opaque fill keeps the
/// label at the accent's own contrast with `OnAccent` (above 6:1 in both appearances),
/// whatever light the page underneath has taken.
///
/// One confirmation for the whole batch, never one per photo: an alert per file teaches to
/// tap through without reading. It says how many, how heavy, where they go, and what is worth
/// knowing — favourites, notes, Live videos travelling with their photo.
struct TrashBar: View {
    let client: FreeboxClient
    @EnvironmentObject private var undoer: Undoer

    @State private var reachable = false
    @State private var proposal: Proposal?
    @State private var running = false
    @State private var failure: String?

    struct Proposal {
        let plan: TrashPlan
        let message: String
    }

    var body: some View {
        // A stack, not a `Group`: a `Group` hands its modifiers to its children, and while
        // the box has not answered there is no child — so the probe below never ran and the
        // button never appeared, which is exactly what the first test on the iPhone showed.
        VStack(spacing: 0) {
            Color.clear.frame(height: 0)
            if reachable {
                Button { prepare() } label: {
                    HStack(spacing: 8) {
                        if running {
                            ProgressView().tint(Color("OnAccent"))
                        } else {
                            Image(systemName: "trash")
                        }
                        Text(running ? "Envoi en cours…" : "Envoyer dans la corbeille")
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color("OnAccent"))
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(.accentColor)
                .disabled(running)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .task {
            reachable = await client.answers()
            trace("trash door reachable=\(reachable)")
        }
        .confirmationDialog("Envoyer dans la Corbeille Keo ?",
                            isPresented: Binding(get: { proposal != nil },
                                                 set: { if !$0 { proposal = nil } }),
                            titleVisibility: .visible, presenting: proposal) { proposal in
            Button(proposal.plan.fileCount > 1
                       ? "Envoyer les \(proposal.plan.fileCount.formatted()) fichiers"
                       : "Envoyer le fichier",
                   role: .destructive) { run(proposal.plan) }
            Button("Annuler", role: .cancel) {}
        } message: { proposal in
            Text(proposal.message)
        }
        .alert("Corbeille Keo", isPresented: Binding(get: { failure != nil },
                                                     set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    private func prepare() {
        Task {
            let store = IndexStore.shared
            guard let pile = try? await store.discards(),
                  let namesakes = try? await store.trashNamesakes(of: pile) else { return }
            let plan = TrashPlan.make(pile: pile, namesakes: namesakes, at: Date())
            guard !plan.isEmpty else {
                failure = "Rien dans la pile ne peut aller dans la corbeille."
                return
            }
            let marks = (try? await store.marks(among: plan.files)) ?? (favourites: 0, notes: 0)
            var message = TrashPlan.confirmation(fileCount: plan.fileCount, bytes: plan.bytes,
                                                 favourites: marks.favourites, notes: marks.notes,
                                                 liveVideos: plan.liveVideos)
            if !plan.refused.isEmpty {
                message += "\n\n" + Plural.count(plan.refused.count, "fichier est déjà",
                                                  "fichiers sont déjà")
                    + " dans la corbeille et reste dans la pile."
            }
            proposal = Proposal(plan: plan, message: message)
        }
    }

    /// « Annuler » on the banner: the whole batch, back where it was. What cannot go back
    /// stays in the trash, and the next banner says which and why.
    static func putBack(_ placed: [TrashPlan.Move], client: FreeboxClient,
                        undoer: Undoer) async {
        do {
            let outcome = try await TrashBatch.shared.restore(placed, client: client,
                                                              log: { trace($0) })
            await undoer.notify(outcome.stopped.map { outcome.summary + " · arrêté : " + $0 }
                                ?? outcome.summary)
        } catch {
            trace("restore batch FAILED \(error)")
            await undoer.notify("Rien n'est revenu : " + error.localizedDescription)
        }
    }

    private func undoing(_ placed: [TrashPlan.Move]) -> (@Sendable () async -> Void)? {
        guard !placed.isEmpty else { return nil }
        let client = client
        let undoer = undoer
        return { await TrashBar.putBack(placed, client: client, undoer: undoer) }
    }

    private func run(_ plan: TrashPlan) {
        running = true
        Task {
            do {
                let outcome = try await TrashBatch.shared.run(plan, client: client,
                                                              log: { trace($0) })
                undoer.notify(outcome.summary, revert: undoing(outcome.placed))
                if let stopped = outcome.stopped, outcome.unsettled > 0 {
                    failure = "Le lot n'a pas pu être vérifié (\(stopped)). Keo regardera au "
                        + "prochain lancement ce qui est arrivé dans la corbeille."
                } else if let stopped = outcome.stopped {
                    failure = "Le lot s'est arrêté en route : \(stopped)"
                } else if outcome.unsettled > 0 {
                    failure = "La Freebox n'a pas pu être relue après le déplacement. "
                        + "Keo vérifiera au prochain lancement ce qui est dans la corbeille."
                }
            } catch {
                trace("trash batch FAILED \(error)")
                failure = "Rien n'a été déplacé. " + error.localizedDescription
            }
            running = false
        }
    }
}
