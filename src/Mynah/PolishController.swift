// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import MynahCore
import MynahEngine

/// Follows the «Text polish» switch (R58): on → download (if missing) and load the model, off → cancel the
/// download or unload. Every change waits for the previous one, so quick on/off/on never races on the model.
@MainActor
final class PolishController {
    let polisher = TextPolisher(directory: PolishModel.directory(support: AppPaths.support))
    private let report: (PolishState) -> Void
    private var task: Task<Void, Never>?
    private var generation = 0
    private(set) var state: PolishState = .off {
        didSet { if state != oldValue { report(state) } }
    }

    init(report: @escaping (PolishState) -> Void) { self.report = report }

    func apply(enabled: Bool) {
        guard PolishSupport.isSupportedHere else { state = .unsupported; return }
        if enabled, state != .off, !isFailed { return }  // already loading or ready
        if !enabled, state == .off { return }
        generation += 1
        let generation = generation
        let previous = task
        previous?.cancel()
        let polisher = polisher
        if !enabled {
            state = .off
            task = Task {
                await previous?.value
                await polisher.unload()
                Log.info("polish model unloaded")
            }
            return
        }
        state = .loading
        task = Task { [weak self] in
            await previous?.value
            let installed = await polisher.isInstalled
            if !installed { self?.update(.downloading(0), generation) }
            do {
                let t0 = Date()
                try await polisher.prepare { p in
                    Task { @MainActor in self?.update(p < 1 ? .downloading(p) : .loading, generation) }
                }
                Log.info(String(format: "polish model %@ ready in %.1fs", PolishModel.file.name, Date().timeIntervalSince(t0)))
                self?.update(.ready, generation)
            } catch {
                if Task.isCancelled { return }  // switched off meanwhile; a cancelled download leaves nothing behind
                Log.info("polish model failed: \(error)")
                self?.update(.failed(error.localizedDescription), generation)
            }
        }
    }

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    /// Ignores progress of a load that was superseded by a newer switch change, and late progress after `.ready`
    /// (progress hops to the main actor in its own task, so it may arrive after the load finished).
    private func update(_ next: PolishState, _ generation: Int) {
        guard generation == self.generation else { return }
        if state == .ready, next != .ready { return }
        state = next
    }

    /// llama.cpp's Metal backend asserts at process exit if a model is still loaded.
    func shutdown() async {
        task?.cancel()
        await task?.value
        await polisher.unload()
    }
}

extension PolishState {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}
