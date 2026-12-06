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

    public init(microphone: PermissionStatus, accessibility: Bool, model: ModelStatus,
                speechModel: SpeechModel = .default) {
        self.microphone = microphone
        self.accessibility = accessibility
        self.model = model
        self.speechModel = speechModel
    }

    /// Step 3 offers the same list as the menu and Settings.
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

    public var canTry: Bool { microphone == .granted && accessibility && model == .ready }

    public static func shouldShowAtLaunch(completed: Bool, microphone: PermissionStatus, accessibility: Bool) -> Bool {
        !completed || microphone != .granted || !accessibility
    }
}
