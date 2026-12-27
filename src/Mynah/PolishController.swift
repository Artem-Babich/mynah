// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import MynahCore
import MynahEngine

/// Downloads (if missing; after the speech model, with enough free space) and loads the polish model (R58; always on
/// since 0.7.4, `apply(enabled: true)` at launch). Welcome and Settings show its state. Every change waits for the previous one, so quick on/off/on never races on the model.
@MainActor
final class PolishController {
    private static let directory = PolishModel.directory(support: AppPaths.support)
    let polisher = TextPolisher(directory: PolishController.directory)
    private let report: (PolishState) -> Void
    private var task: Task<Void, Never>?
    private var generation = 0
    private(set) var state: PolishState = .off {
        didSet {
            guard state != oldValue else { return }
            report(state)
            if state == .ready { warm() }
        }
    }
    /// The instruction and style switch (R58, 2026-12-26); its prompt is evaluated ahead of the next dictation.
    private var style = PolishStyle.default

    /// The speech model is ready or failed: a missing polish model may download now (0.7.3: dictation comes first).
    var speechModelSettled = false {
        didSet { if speechModelSettled, !oldValue, state == .waiting { apply(enabled: true) } }
    }

    init(report: @escaping (PolishState) -> Void) { self.report = report }


    /// «Retry» in Welcome and Settings: after a failed download or a full disk.
    func retry() {
        if state.canRetry { apply(enabled: true) }
    }

    func apply(enabled: Bool) {
        guard PolishSupport.isSupportedHere else { state = .unsupported; return }
        if enabled, state != .off, state != .waiting, !state.canRetry { return }  // already loading or ready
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
        let installed = ModelInstaller.isInstalled(PolishModel.file, in: Self.directory)
        if PolishDownload.start(installed: installed, speechModelSettled: speechModelSettled, freeBytes: nil)
            == .waitForSpeechModel {
            state = .waiting
            return
        }
        state = .loading
        task = Task { [weak self] in
            await previous?.value  // a cancelled download has deleted its partial file by now, so free space is real
            let installed = await polisher.isInstalled
            if case .noSpace(let needed, let available) = PolishDownload.start(
                installed: installed, speechModelSettled: true, freeBytes: installed ? nil : Self.freeBytes()) {
                Log.info("polish download not started: \(available) bytes free, \(needed) needed")
                self?.update(.noSpace(needed: needed, available: available), generation)
                return
            }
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
                self?.update(.failed(L.downloadError(error)), generation)
            }
        }
    }

    /// A new instruction or style switch: its prompt is put into the model's cache now (~0.2 s), not at the next
    /// dictation.
    func setStyle(_ style: PolishStyle) {
        guard style != self.style else { return }
        self.style = style
        warm()
    }

    /// A recording started (R60): the earlier text in its window is put into the model's cache now (~0.1–0.3 s while
    /// the user speaks), so neither the live passes nor the stop wait for it.
    /// Returns the evaluation to cancel when recording stops before it finished (`PolishContextGate`).
    @discardableResult
    func warm(style: PolishStyle, gate: PolishContextGate) -> Task<Void, Never>? {
        let context = gate.context
        guard state == .ready, !context.isEmpty else { gate.ready(); return nil }
        let polisher = polisher
        return Task {
            let t0 = Date()
            do {
                try await polisher.warm(style, context: context)
                gate.ready()
                Log.info(String(format: "polish context ready in %.2fs", Date().timeIntervalSince(t0)))
            } catch is CancellationError {
                Log.info(String(format: "polish context dropped at stop after %.2fs", Date().timeIntervalSince(t0)))
            } catch {
                gate.ready()  // the first pass evaluates it again
                Log.info("polish context failed: \(error)")
            }
        }
    }

    private func warm() {
        guard state == .ready else { return }
        let (polisher, style) = (polisher, style)
        Task {
            let t0 = Date()
            do {
                try await polisher.warm(style)
                Log.info(String(format: "polish instruction ready in %.2fs", Date().timeIntervalSince(t0)))
            } catch {
                Log.info("polish instruction failed: \(error)")  // the next polish evaluates it again
            }
        }
    }

    /// Free space for important downloads on the home volume; nil when it cannot be read.
    nonisolated private static func freeBytes() -> Int64? {
        try? AppPaths.support.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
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
    var isFailure: Bool { canRetry }
}
