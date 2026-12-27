// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public enum PermissionStatus: Equatable, Sendable { case notDetermined, denied, granted }
public enum ModelStatus: Equatable, Sendable { case loading(Double), ready, failed(String) }
public enum StepState: Equatable, Sendable { case locked, active, inProgress(Double), done, failed(String) }

/// The Welcome window: permissions one at a time (Microphone → Accessibility), model progress,
/// then "try it". Pure state — the app feeds it live statuses.
public struct OnboardingChecklist: Equatable, Sendable {
    public var microphone: PermissionStatus
    public var accessibility: Bool
    public var model: ModelStatus
    /// The model step 3 is about (the `speechModel` setting, R53).
    public private(set) var speechModel: SpeechModel
    /// The text polish model, the 4th item (0.7.4); the same state Settings → General shows.
    public var polish: PolishState

    public init(microphone: PermissionStatus, accessibility: Bool, model: ModelStatus,
                speechModel: SpeechModel = .default, polish: PolishState = .off) {
        self.microphone = microphone
        self.accessibility = accessibility
        self.model = model
        self.speechModel = speechModel
        self.polish = polish
    }

    /// Step 3 offers the same list as Settings.
    public static let modelChoices = SpeechModel.allCases

    /// Picking another model in step 3 starts the step over for it (its download begins from 0).
    public mutating func choose(_ newModel: SpeechModel) {
        guard newModel != speechModel else { return }
        speechModel = newModel
        model = .loading(0)
    }

    public func modelHint(_ language: AppLanguage) -> String {
        if case .failed(let message) = model { return L.f(.stepModelFailed, language, message) }
        return L.f(.stepModelHint, language, speechModel.downloadMB)
    }

    public var microphoneStep: StepState { microphone == .granted ? .done : .active }

    public var accessibilityStep: StepState {
        if accessibility { return .done }
        return microphone == .granted ? .active : .locked
    }

    public var modelStep: StepState {
        switch model {
        case .loading(let p): return .inProgress(p)
        case .ready: return .done
        case .failed(let message): return .failed(message)
        }
    }

    /// A failed speech model download offers «Retry» in Welcome (0.7.4).
    public var modelCanRetry: Bool { model.canRetry }

    /// The 4th item (0.7.4): «Text polish model».
    public static func polishTitle(_ language: AppLanguage) -> String { L.t(.stepPolishTitle, language) }

    /// nil = no polish item (Intel Macs). Never blocks the other steps or «try it».
    public var polishStep: StepState? {
        switch polish {
        case .unsupported: return nil
        case .off, .waiting: return .inProgress(0)  // .off: only for a moment at launch (polish has no switch)
        case .downloading(let p): return .inProgress(p)
        case .loading: return .inProgress(1)
        case .ready: return .done
        case .failed(let message): return .failed(message)
        case .noSpace: return .failed("")  // the row shows `polishHint`
        }
    }

    /// What it does and its size, like the speech model's item; while waiting for the speech model, an error or a full
    /// disk: that instead.
    public func polishHint(_ language: AppLanguage) -> String {
        switch polish {
        case .waiting, .failed, .noSpace: return polish.detail(language) ?? ""
        case .off, .downloading, .loading, .ready, .unsupported:
            return L.f(.stepPolishHint, language, L.gigabytes(Int64(PolishModel.file.compressedBytes), language))
        }
    }

    public var canTry: Bool { microphone == .granted && accessibility && model == .ready }

    public static func shouldShowAtLaunch(completed: Bool, microphone: PermissionStatus, accessibility: Bool) -> Bool {
        !completed || microphone != .granted || !accessibility
    }
}

/// The speech model's line under the picker in Settings → General (0.7.8): the same words as the menu status and Welcome.
extension ModelStatus {
    public func settingsDetail(_ language: AppLanguage) -> String? {
        switch self {
        case .ready: return nil
        case .loading(let p):
            return p > 0 && p < 1 ? L.f(.loadingModelPercent, language, Int(p * 100)) : L.t(.loadingModel, language)
        case .failed(let message): return L.f(.stepModelFailed, language, message)
        }
    }

    public var canRetry: Bool { if case .failed = self { return true } else { return false } }
}
