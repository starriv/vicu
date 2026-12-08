import Foundation
import Observation

/// One question and its answer in the assistant's transcript.
struct AssistantTurn: Identifiable, Equatable {
    enum State: Equatable {
        case streaming
        case done(AssistantOutcome)
        /// The answer stopped before it finished; what arrived is kept.
        case interrupted
        /// The user stopped the answer.
        case stopped
    }

    let id = UUID()
    /// What the user sees as their question: a task's title, a follow-up, or typed text.
    let prompt: String
    let input: AssistantAnswerRequest.Input
    var context: AssistantContext?
    var answer = AssistantAnswer()
    var state: State = .streaming
}

/// Why the assistant cannot be used at all right now.
enum AssistantUnavailability: Equatable {
    /// Turned off by operators, for everyone or for this account.
    case turnedOff
    /// The app has no `vicu-server` session; the assistant needs one.
    case signInRequired
    /// The configuration could not be loaded.
    case loadFailed
}

/// A notice shown above the composer after a request the server would not take.
enum AssistantNotice: Equatable {
    case dailyLimitReached(resetsAt: Date?)
    case rateLimited
    case answerInProgress
    case conversationExpired
    case positionsUnavailable
    case freeQuestionDisabled
}

/// Drives one presentation of Vicu Assistant: the scope, its preset tasks, and the transcript.
@MainActor
@Observable
final class AssistantStore {
    private(set) var scope: AssistantScope
    private(set) var config: AssistantConfig?
    private(set) var isLoadingConfig = false
    private(set) var unavailability: AssistantUnavailability?
    private(set) var turns: [AssistantTurn] = []
    private(set) var followups: [AssistantFollowup] = []
    private(set) var notice: AssistantNotice?
    /// Counts answers that finished, for a completion haptic.
    private(set) var completedAnswers = 0

    @ObservationIgnored private let service: any VicuAssistantServicing
    @ObservationIgnored private let account: @MainActor () -> VicuAccountTargetDTO?
    @ObservationIgnored private let locale: @MainActor () -> Locale
    @ObservationIgnored private var conversationID: String?
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var configTask: Task<Void, Never>?
    @ObservationIgnored private var configGeneration = 0
    @ObservationIgnored private var activeTurnID: UUID?
    @ObservationIgnored private var previousFollowups: [AssistantFollowup] = []

    init(
        scope: AssistantScope,
        service: any VicuAssistantServicing,
        account: @escaping @MainActor () -> VicuAccountTargetDTO?,
        locale: @escaping @MainActor () -> Locale
    ) {
        self.scope = scope
        self.service = service
        self.account = account
        self.locale = locale
    }

    var isStreaming: Bool {
        turns.last?.state == .streaming
    }

    var remainingToday: Int? {
        config?.remainingToday
    }

    var isFreeQuestionAllowed: Bool {
        config?.isFreeQuestionAllowed ?? false
    }

    var isOutOfRequests: Bool {
        if case .dailyLimitReached = notice { return true }
        return config.map { $0.isEnabled && $0.remainingToday <= 0 } ?? false
    }

    var maxQuestionCharacters: Int {
        let limit = config?.maxQuestionCharacters ?? 0
        return limit > 0 ? limit : 200
    }

    var canRetryLast: Bool {
        guard let last = turns.last,
              last.state != .streaming,
              unavailability == nil,
              !isOutOfRequests
        else {
            return false
        }
        if case .followup = last.input {
            if last.state == .interrupted || last.state == .stopped {
                return conversationID != nil
            }
            return isFreeQuestionAllowed && last.prompt.unicodeScalars.count <= maxQuestionCharacters
        }
        return true
    }

    /// Loads what the assistant offers for the current scope, then runs `task` when one was asked for.
    func start(task: String?) {
        configGeneration += 1
        let generation = configGeneration
        configTask?.cancel()
        unavailability = nil
        configTask = Task { [weak self] in
            guard let self else { return }
            await self.loadConfig(generation: generation)
            guard !Task.isCancelled,
                  self.configGeneration == generation,
                  let task,
                  self.unavailability == nil
            else {
                return
            }
            let title = self.config?.tasks.first { $0.task == task }?.title
            // A task the server no longer offers for this scope is not run blind.
            guard let title else { return }
            self.send(.task(task), prompt: title)
        }
    }

    func reloadConfig() {
        start(task: nil)
    }

    /// Cancels both any pending config fetch and any active stream when the presentation disappears.
    func close() {
        configGeneration += 1
        configTask?.cancel()
        configTask = nil
        isLoadingConfig = false
        stop()
    }

    /// Returns to the scope/task launch view while keeping the loaded config.
    func resetToTasks() {
        stop()
        turns = []
        followups = []
        previousFollowups = []
        notice = nil
        conversationID = nil
        if config == nil {
            reloadConfig()
        }
    }

    /// Switches to another scope. The transcript belongs to the scope it was written in, so it is cleared.
    func select(scope newScope: AssistantScope) {
        guard !newScope.isSameSubject(as: scope) else { return }
        stop()
        scope = newScope
        turns = []
        followups = []
        previousFollowups = []
        notice = nil
        conversationID = nil
        config = nil
        start(task: nil)
    }

    func run(_ task: AssistantTaskOption) {
        send(.task(task.task), prompt: task.title)
    }

    func ask(_ followup: AssistantFollowup) {
        send(.followup(id: followup.id), prompt: followup.text)
    }

    /// Sends a typed question. Returns `false` when it was not sent, so the caller keeps the draft.
    @discardableResult
    func ask(question: String) -> Bool {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.count <= maxQuestionCharacters, isFreeQuestionAllowed else {
            return false
        }
        return send(.question(trimmed), prompt: trimmed)
    }

    /// Asks the last question again, replacing an answer that was interrupted, stopped, or completed.
    func retryLast() {
        guard canRetryLast, let last = turns.last else { return }
        var input = last.input
        // When a follow-up answer finished and was saved, regenerating must re-ask its text rather
        // than reusing the previous turn's follow-up id; when it was cut short, the id is still valid.
        if case .followup = input, last.state != .interrupted, last.state != .stopped {
            input = .question(last.prompt)
        }
        turns.removeLast()
        send(input, prompt: last.prompt)
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        activeTurnID = nil
        if let index = turns.indices.last, turns[index].state == .streaming {
            turns[index].state = .stopped
        }
    }

    @discardableResult
    private func send(_ input: AssistantAnswerRequest.Input, prompt: String) -> Bool {
        guard !isStreaming, unavailability == nil, !isOutOfRequests else { return false }
        notice = nil
        previousFollowups = followups
        followups = []

        // A task opens a new conversation on the server; the transcript above it stays for reading.
        let continuing: String? = if case .task = input { nil } else { conversationID }
        let request = AssistantAnswerRequest(
            scope: scope,
            input: input,
            conversationID: continuing,
            account: account(),
            locale: locale()
        )
        let turn = AssistantTurn(prompt: prompt, input: input)
        activeTurnID = turn.id
        turns.append(turn)

        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await event in self.service.streamAnswer(request) {
                    self.apply(event, to: turn.id)
                }
                self.finish(turn.id, interruptedBy: nil)
            } catch {
                self.finish(turn.id, interruptedBy: error)
            }
        }
        return true
    }

    private func apply(_ event: AssistantEvent, to turnID: UUID) {
        guard activeTurnID == turnID,
              let index = turns.firstIndex(where: { $0.id == turnID }),
              turns[index].state == .streaming
        else {
            return
        }
        switch event {
        case .context(let context):
            previousFollowups = []
            turns[index].context = context
            if !context.conversationID.isEmpty {
                conversationID = context.conversationID
            }
        case .delta(let text):
            turns[index].answer.append(text: text)
        case .block(let block):
            turns[index].answer.append(block: block)
        case .followups(let items):
            followups = items
        case .done(let done):
            previousFollowups = []
            turns[index].state = .done(done.outcome)
            completedAnswers += 1
            if let config {
                self.config = AssistantConfig(
                    isEnabled: config.isEnabled,
                    isFreeQuestionAllowed: done.isFreeQuestionAllowed,
                    remainingToday: done.remainingToday,
                    resetsAt: config.resetsAt,
                    maxQuestionCharacters: config.maxQuestionCharacters,
                    tasks: config.tasks
                )
            }
        }
    }

    private func finish(_ turnID: UUID, interruptedBy error: Error?) {
        if activeTurnID == turnID {
            streamTask = nil
            activeTurnID = nil
        }
        guard let index = turns.firstIndex(where: { $0.id == turnID }) else { return }
        guard turns[index].state == .streaming else { return }

        guard let error else {
            // The stream closed without a `done` event.
            previousFollowups = []
            turns[index].state = .interrupted
            return
        }
        if case APIClientError.cancelled = error {
            previousFollowups = []
            turns[index].state = .stopped
            return
        }

        // A request the server refused wrote nothing: drop the empty turn and say why.
        let wroteNothing = turns[index].context == nil && turns[index].answer.isEmpty
        if wroteNothing, let refusal = refusal(for: error) {
            turns.remove(at: index)
            switch refusal {
            case .unavailable(let reason):
                previousFollowups = []
                unavailability = reason
            case .notice(let notice):
                self.notice = notice
                if notice == .conversationExpired {
                    conversationID = nil
                    followups = []
                } else {
                    followups = previousFollowups
                }
                previousFollowups = []
                if notice == .freeQuestionDisabled, let config {
                    self.config = AssistantConfig(
                        isEnabled: config.isEnabled,
                        isFreeQuestionAllowed: false,
                        remainingToday: config.remainingToday,
                        resetsAt: config.resetsAt,
                        maxQuestionCharacters: config.maxQuestionCharacters,
                        tasks: config.tasks
                    )
                }
            }
            return
        }
        previousFollowups = []
        turns[index].state = .interrupted
    }

    private enum Refusal {
        case unavailable(AssistantUnavailability)
        case notice(AssistantNotice)
    }

    private func refusal(for error: Error) -> Refusal? {
        guard let serverError = error as? VicuServerError else { return nil }
        if serverError == .unauthenticatedSession {
            return .unavailable(.signInRequired)
        }
        guard case .connectError(let statusCode, let code, _, _, let metadata) = serverError else {
            return nil
        }
        if let reason = serverError.assistantReason {
            switch reason {
            case .paused, .blocked:
                return .unavailable(.turnedOff)
            case .freeQuestionDisabled:
                return .notice(.freeQuestionDisabled)
            case .dailyLimitReached:
                let resetsAt = VicuProtoJSON.parseTimestamp(metadata["resets_at"]) ?? config?.resetsAt
                return .notice(.dailyLimitReached(resetsAt: resetsAt))
            case .answerInProgress:
                return .notice(.answerInProgress)
            case .conversationExpired:
                return .notice(.conversationExpired)
            case .positionsUnavailable:
                return .notice(.positionsUnavailable)
            }
        }
        if code == "resource_exhausted" || statusCode == 429 {
            return .notice(.rateLimited)
        }
        return nil
    }

    private func loadConfig(generation: Int) async {
        isLoadingConfig = true
        defer {
            if configGeneration == generation {
                isLoadingConfig = false
            }
        }
        do {
            let loaded = try await service.fetchConfig(scope: scope, locale: locale())
            guard !Task.isCancelled, configGeneration == generation else { return }
            config = loaded
            unavailability = loaded.isEnabled ? nil : .turnedOff
        } catch {
            guard !Task.isCancelled, configGeneration == generation else { return }
            if case APIClientError.cancelled = error { return }
            if let serverError = error as? VicuServerError, serverError == .unauthenticatedSession {
                unavailability = .signInRequired
            } else if let serverError = error as? VicuServerError, serverError.isUnimplemented {
                // A server that predates the assistant: the feature is off, not broken.
                unavailability = .turnedOff
            } else {
                unavailability = .loadFailed
            }
        }
    }
}
