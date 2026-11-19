//
//  ActionPlan.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation

// MARK: - 1. What an AI model is allowed to propose

/// The complete list of changes a model may *propose*.
/// Models never touch the database directly: they return a plan, `PlanValidator` checks it
/// against real data, and `PlanExecutor` applies only the steps that passed validation.
enum PlanOpKind: String, CaseIterable {
    case addTask = "add_task"
    case completeTask = "complete_task"
    case deleteTask = "delete_task"
    case scheduleBlock = "schedule_block"
    case autoSchedule = "auto_schedule"
    case addRoutine = "add_routine"
    case createTrack = "create_track"
    case pauseTrack = "pause_track"
    case setMode = "set_mode"
    
    var symbolName: String {
        switch self {
        case .addTask: return "plus.circle"
        case .completeTask: return "checkmark.circle"
        case .deleteTask: return "trash"
        case .scheduleBlock, .autoSchedule: return "calendar.badge.clock"
        case .addRoutine: return "repeat"
        case .createTrack: return "folder.badge.plus"
        case .pauseTrack: return "pause.circle"
        case .setMode: return "flame"
        }
    }
}

/// One raw operation exactly as a model proposed it (not trusted yet).
struct PlanOperation {
    var kind: PlanOpKind
    var title: String = ""
    var track: String = ""
    var minutes: Int = 0
    var deadline: String = ""
    var hardDeadline: Bool = false
    var start: String = ""
    var end: String = ""
    var days: [Int] = []
    var mode: String = ""
    var priority: Int = 2
}

/// Everything a planner model returns for one user message.
struct PlannerOutput {
    var summary: String = ""
    var operations: [PlanOperation] = []
    /// When non-empty, Cortex asks this question and changes nothing.
    var clarification: String = ""
    /// Plain answer for questions that need no changes.
    var answer: String = ""
    /// Operation names the model invented that Cortex doesn't support (e.g. "manage_track").
    var unsupportedKinds: [String] = []
}

// MARK: - 2. Validated steps & proposals

/// A single checked step. `issue != nil` means it failed validation and will never be applied.
struct ValidatedStep: Identifiable {
    let id = UUID()
    var kind: PlanOpKind
    var description: String
    var issue: String? = nil
    var warnings: [String] = []
    
    // Resolved values the executor uses (never re-interpreted from model text).
    var taskTitle: String = ""
    var existingTaskId: UUID? = nil
    var trackName: String = ""
    var minutes: Int = 0
    var deadline: Date? = nil
    var hardDeadline: Bool = false
    var startMinutes: Int = 0
    var endMinutes: Int = 0
    var days: [Int] = []
    var mode: DailyMode = .normal
    var createsTrack: Bool = false
    var priority: Int = 2
    
    var isValid: Bool { issue == nil }
}

/// A validated plan waiting for the user to tap Apply (or say "yes").
struct PendingPlan: Identifiable {
    let id = UUID()
    let userPrompt: String
    let summary: String
    let steps: [ValidatedStep]
    
    var validSteps: [ValidatedStep] { steps.filter { $0.isValid } }
    var invalidSteps: [ValidatedStep] { steps.filter { !$0.isValid } }
}

/// Decides when Cortex must ask before changing anything (Settings → "Ask before changes").
enum ConfirmationPolicy: String, CaseIterable, Identifiable {
    case always
    case smart
    case never
    
    static let storageKey = "confirm_changes_policy"
    
    var id: String { rawValue }
    
    var label: String {
        switch self {
        case .always: return "Always"
        case .smart: return "For bigger changes"
        case .never: return "Never"
        }
    }
    
    static var current: ConfirmationPolicy {
        ConfirmationPolicy(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .smart
    }
    
    func requiresConfirmation(_ plan: PendingPlan) -> Bool {
        let valid = plan.validSteps
        guard !valid.isEmpty else { return false }
        switch self {
        case .always:
            return true
        case .never:
            return false
        case .smart:
            // One simple, clean change is applied right away. Anything bigger, destructive,
            // partially invalid, or with assumptions (warnings) is shown first.
            if valid.count > 1 || !plan.invalidSteps.isEmpty { return true }
            return valid.contains { step in
                step.kind == .deleteTask || step.kind == .addRoutine || !step.warnings.isEmpty
            }
        }
    }
}

extension String {
    /// Whitespace-trimmed copy of the string.
    var trimmedText: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 3. Validator (checks every proposed step against real data)

final class PlanValidator {
    private let db: AppDatabase
    private let engine: CortexEngine
    /// Breathing room left after each auto-scheduled block.
    private let bufferMinutes = 10
    
    init(db: AppDatabase = .shared, engine: CortexEngine) {
        self.db = db
        self.engine = engine
    }
    
    private struct BusyWindow {
        let start: Int
        let end: Int
        let label: String
    }
    
    /// A working copy of today's data. Earlier steps in the same plan update it,
    /// so later steps can refer to tasks/blocks created earlier in the plan.
    private struct Context {
        var tracks: [Track]
        var pendingTasks: [TodoTask]
        var busy: [BusyWindow]
        var freeSlots: [FreeSlot]
        var scheduledTaskIds: Set<UUID>
        var nowMinutes: Int
        var weekday: Int
        var plannedTasks: [String: (title: String, minutes: Int)] = [:]
        var plannedTaskOrder: [String] = []
        var plannedTrackNames: [String: String] = [:]
        var plannedScheduledTitles: Set<String> = []
    }
    
    func validate(_ operations: [PlanOperation], now: Date = Date()) -> [ValidatedStep] {
        var ctx = makeContext(now: now)
        var steps: [ValidatedStep] = []
        
        for op in operations {
            switch op.kind {
            case .addTask:
                steps.append(validateAddTask(op, now: now, ctx: &ctx))
            case .completeTask, .deleteTask:
                steps.append(validateTaskReference(op, ctx: &ctx))
            case .scheduleBlock:
                let start = op.start.trimmedText.lowercased()
                if start.isEmpty || start == "auto" {
                    steps += validateAutoSchedule(op, ctx: &ctx)
                } else {
                    steps.append(validateScheduleBlock(op, ctx: &ctx))
                }
            case .autoSchedule:
                steps += validateAutoSchedule(op, ctx: &ctx)
            case .addRoutine:
                steps.append(validateRoutine(op, ctx: &ctx))
            case .createTrack:
                steps.append(validateCreateTrack(op, ctx: &ctx))
            case .pauseTrack:
                steps.append(validatePauseTrack(op, ctx: &ctx))
            case .setMode:
                steps.append(validateMode(op))
            }
        }
        return steps
    }
    
    // MARK: Context
    
    private func makeContext(now: Date) -> Context {
        let calendar = Calendar.current
        let tracks = (try? db.getAllTracks()) ?? []
        let allTasks = (try? db.getAllTasks()) ?? []
        let pending = allTasks.filter { $0.status != .done }
        let weekday = calendar.component(.weekday, from: now)
        let routines = (try? db.getRoutines(forWeekday: weekday)) ?? []
        let blocks = ((try? db.getBlocks(forDate: now)) ?? []).filter { $0.status == .scheduled }
        let titleById = Dictionary(uniqueKeysWithValues: allTasks.map { ($0.id, $0.title) })
        
        var busy = routines.map { BusyWindow(start: $0.startMinutes, end: $0.endMinutes, label: $0.name) }
        busy += blocks.map { block in
            BusyWindow(
                start: block.startMinutes,
                end: block.endMinutes,
                label: block.taskId.flatMap { titleById[$0] } ?? "Time block"
            )
        }
        
        let comps = calendar.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        
        return Context(
            tracks: tracks,
            pendingTasks: pending,
            busy: busy,
            freeSlots: (try? engine.getFreeSlots(for: now, respectCurrentTime: true)) ?? [],
            scheduledTaskIds: Set(blocks.compactMap { $0.taskId }),
            nowMinutes: nowMinutes,
            weekday: weekday
        )
    }
    
    // MARK: Tasks
    
    private func validateAddTask(_ op: PlanOperation, now: Date, ctx: inout Context) -> ValidatedStep {
        let title = op.title.trimmedText
        var step = ValidatedStep(kind: .addTask, description: "Add “\(title)”")
        guard !title.isEmpty else {
            step.description = "Add task"
            step.issue = "The task has no title."
            return step
        }
        
        let key = title.lowercased()
        if ctx.pendingTasks.contains(where: { $0.title.lowercased() == key }) || ctx.plannedTasks[key] != nil {
            step.issue = "You already have a pending task with this name."
            return step
        }
        
        var minutes = op.minutes
        if minutes <= 0 {
            minutes = 30
            step.warnings.append("No duration given, so I used 30 min.")
        }
        minutes = min(max(minutes, 5), 480)
        
        var trackName = op.track.trimmedText
        if trackName.isEmpty { trackName = "General" }
        if let existing = findTrack(trackName, in: ctx) {
            trackName = existing.name
        } else if let planned = ctx.plannedTrackNames[trackName.lowercased()] {
            trackName = planned
        } else {
            step.createsTrack = true
            step.warnings.append("Creates a new track “\(trackName)”.")
            ctx.plannedTrackNames[trackName.lowercased()] = trackName
        }
        
        var deadline: Date? = nil
        let rawDeadline = op.deadline.trimmedText
        if !rawDeadline.isEmpty {
            if let parsed = Self.parseDate(rawDeadline) {
                if parsed < Calendar.current.startOfDay(for: now) {
                    step.issue = "The deadline \(rawDeadline) is in the past."
                    return step
                }
                deadline = parsed
            } else {
                step.warnings.append("Ignored an unreadable deadline (“\(rawDeadline)”).")
            }
        }
        
        var detail = "\(minutes) min · \(trackName)"
        if let deadline {
            detail += " · due \(Self.shortDate(deadline))"
            if op.hardDeadline { detail += " (hard)" }
        }
        step.description = "Add “\(title)” — \(detail)"
        step.taskTitle = title
        step.trackName = trackName
        step.minutes = minutes
        step.deadline = deadline
        step.hardDeadline = op.hardDeadline && deadline != nil
        
        ctx.plannedTasks[key] = (title, minutes)
        ctx.plannedTaskOrder.append(key)
        return step
    }
    
    private func validateTaskReference(_ op: PlanOperation, ctx: inout Context) -> ValidatedStep {
        let verb = op.kind == .completeTask ? "Complete" : "Delete"
        let raw = op.title.trimmedText
        var step = ValidatedStep(kind: op.kind, description: "\(verb) “\(raw)”")
        
        switch resolveTask(raw, in: ctx) {
        case .existing(let task):
            step.description = "\(verb) “\(task.title)”"
            step.taskTitle = task.title
            step.existingTaskId = task.id
            ctx.pendingTasks.removeAll { $0.id == task.id }
        case .planned:
            step.issue = "That task is only being created in this same plan."
        case .ambiguous(let names):
            step.issue = "Which one? It matches: \(names.prefix(4).joined(separator: ", "))."
        case .notFound:
            step.issue = raw.isEmpty ? "No task was named." : "There's no pending task called “\(raw)”."
        }
        return step
    }
    
    // MARK: Timeline
    
    private func validateScheduleBlock(_ op: PlanOperation, ctx: inout Context) -> ValidatedStep {
        let label = op.title.trimmedText
        var step = ValidatedStep(
            kind: .scheduleBlock,
            description: "Schedule “\(label.isEmpty ? "Focus block" : label)”"
        )
        
        guard let start = try? engine.parseTimeToMinutes(op.start) else {
            step.issue = "“\(op.start)” isn't a valid start time (use HH:mm)."
            return step
        }
        let end: Int
        if let parsedEnd = try? engine.parseTimeToMinutes(op.end) {
            end = parsedEnd
        } else if op.minutes > 0 {
            end = min(start + op.minutes, 24 * 60 - 1)
        } else {
            step.issue = "No end time or duration was given."
            return step
        }
        guard end > start else {
            step.issue = "The end time must be after the start time."
            return step
        }
        if start < ctx.nowMinutes - 5 {
            step.issue = "\(fmt(start)) has already passed today."
            return step
        }
        if let clash = ctx.busy.first(where: { start < $0.end && end > $0.start }) {
            step.issue = "Overlaps “\(clash.label)” (\(fmt(clash.start))–\(fmt(clash.end)))."
            return step
        }
        if start < engine.configuredWakeMinutes || end > engine.configuredSleepMinutes {
            step.warnings.append("This is outside your waking hours.")
        }
        
        if !label.isEmpty {
            switch resolveTask(label, in: ctx) {
            case .existing(let task):
                step.existingTaskId = task.id
                step.taskTitle = task.title
                if ctx.scheduledTaskIds.contains(task.id) {
                    step.warnings.append("“\(task.title)” is already on today's timeline.")
                }
                ctx.scheduledTaskIds.insert(task.id)
            case .planned(let title, _):
                step.taskTitle = title
                ctx.plannedScheduledTitles.insert(title.lowercased())
            case .ambiguous(let names):
                step.issue = "Which task? It matches: \(names.prefix(4).joined(separator: ", "))."
                return step
            case .notFound:
                step.issue = "There's no task called “\(label)”. Add it as a task first."
                return step
            }
        }
        
        let name = step.taskTitle.isEmpty ? "Focus block" : step.taskTitle
        step.description = "Schedule “\(name)” \(fmt(start))–\(fmt(end))"
        step.startMinutes = start
        step.endMinutes = end
        ctx.busy.append(BusyWindow(start: start, end: end, label: name))
        consume(start, end, ctx: &ctx)
        return step
    }
    
    /// Fits one task (or, with an empty title, the most urgent unscheduled tasks)
    /// into today's real free slots, leaving a short buffer between blocks.
    private func validateAutoSchedule(_ op: PlanOperation, ctx: inout Context) -> [ValidatedStep] {
        let raw = op.title.trimmedText
        var targets: [(title: String, id: UUID?, minutes: Int)] = []
        
        if raw.isEmpty {
            let unscheduled = orderedByUrgency(ctx.pendingTasks, tracks: ctx.tracks)
                .filter { !ctx.scheduledTaskIds.contains($0.id) }
            targets = unscheduled.prefix(5).map { ($0.title, $0.id, $0.estimatedMinutes) }
            for key in ctx.plannedTaskOrder where !ctx.plannedScheduledTitles.contains(key) && targets.count < 6 {
                if let planned = ctx.plannedTasks[key] {
                    targets.append((planned.title, nil, planned.minutes))
                }
            }
            if targets.isEmpty {
                return [ValidatedStep(
                    kind: .scheduleBlock,
                    description: "Fit tasks into today",
                    issue: "There's nothing left to schedule today."
                )]
            }
        } else {
            switch resolveTask(raw, in: ctx) {
            case .existing(let task):
                targets = [(task.title, task.id, op.minutes > 0 ? op.minutes : task.estimatedMinutes)]
            case .planned(let title, let minutes):
                targets = [(title, nil, op.minutes > 0 ? op.minutes : minutes)]
            case .ambiguous(let names):
                return [ValidatedStep(
                    kind: .scheduleBlock,
                    description: "Schedule “\(raw)”",
                    issue: "Which task? It matches: \(names.prefix(4).joined(separator: ", "))."
                )]
            case .notFound:
                return [ValidatedStep(
                    kind: .scheduleBlock,
                    description: "Schedule “\(raw)”",
                    issue: "There's no task called “\(raw)”. Add it as a task first."
                )]
            }
        }
        
        var steps: [ValidatedStep] = []
        for target in targets {
            let wanted = min(max(target.minutes, 15), 180)
            var step = ValidatedStep(kind: .scheduleBlock, description: "Schedule “\(target.title)”")
            guard let window = allocate(wanted, ctx: &ctx) else {
                step.issue = "No free time left today for “\(target.title)”."
                steps.append(step)
                continue
            }
            step.description = "Schedule “\(target.title)” \(fmt(window.start))–\(fmt(window.end))"
            step.taskTitle = target.title
            step.existingTaskId = target.id
            step.startMinutes = window.start
            step.endMinutes = window.end
            let fitted = window.end - window.start
            if fitted < wanted {
                step.warnings.append("Only \(fitted) of \(wanted) min fit today.")
            }
            if let id = target.id {
                if ctx.scheduledTaskIds.contains(id) {
                    step.warnings.append("Already on today's timeline — this adds another session.")
                }
                ctx.scheduledTaskIds.insert(id)
            } else {
                ctx.plannedScheduledTitles.insert(target.title.lowercased())
            }
            ctx.busy.append(BusyWindow(start: window.start, end: window.end, label: target.title))
            steps.append(step)
        }
        return steps
    }
    
    private func validateRoutine(_ op: PlanOperation, ctx: inout Context) -> ValidatedStep {
        let name = op.title.trimmedText
        var step = ValidatedStep(kind: .addRoutine, description: "Repeat “\(name)”")
        guard !name.isEmpty else {
            step.description = "Add routine"
            step.issue = "The routine has no name."
            return step
        }
        guard let start = try? engine.parseTimeToMinutes(op.start),
              let end = try? engine.parseTimeToMinutes(op.end) else {
            step.issue = "Routines need a start and end time (HH:mm)."
            return step
        }
        guard end > start else {
            step.issue = "The end time must be after the start time."
            return step
        }
        let days = Array(Set(op.days.filter { (1...7).contains($0) })).sorted()
        guard !days.isEmpty else {
            step.issue = "Which days should it repeat on?"
            return step
        }
        if days.contains(ctx.weekday),
           let clash = ctx.busy.first(where: { start < $0.end && end > $0.start }) {
            step.warnings.append("Overlaps “\(clash.label)” today.")
        }
        
        step.description = "Repeat “\(name)” \(fmt(start))–\(fmt(end)) · \(Self.dayNames(days))"
        step.taskTitle = name
        step.startMinutes = start
        step.endMinutes = end
        step.days = days
        if days.contains(ctx.weekday) {
            ctx.busy.append(BusyWindow(start: start, end: end, label: name))
            consume(start, end, ctx: &ctx)
        }
        return step
    }
    
    // MARK: Tracks & mode
    
    private func validateCreateTrack(_ op: PlanOperation, ctx: inout Context) -> ValidatedStep {
        let name = op.title.trimmedText.isEmpty ? op.track.trimmedText : op.title.trimmedText
        var step = ValidatedStep(kind: .createTrack, description: "Create track “\(name)”")
        guard !name.isEmpty else {
            step.description = "Create track"
            step.issue = "The track has no name."
            return step
        }
        if let existing = ctx.tracks.first(where: { $0.name.lowercased() == name.lowercased() }) {
            if existing.status == .active {
                step.issue = "Track “\(existing.name)” already exists."
                return step
            }
            step.description = "Resume track “\(existing.name)”"
            step.trackName = existing.name
            return step
        }
        if ctx.plannedTrackNames[name.lowercased()] != nil {
            step.issue = "This track is already being created in this plan."
            return step
        }
        step.trackName = name
        step.createsTrack = true
        step.priority = min(max(op.priority, 1), 5)
        ctx.plannedTrackNames[name.lowercased()] = name
        return step
    }
    
    private func validatePauseTrack(_ op: PlanOperation, ctx: inout Context) -> ValidatedStep {
        let name = op.title.trimmedText.isEmpty ? op.track.trimmedText : op.title.trimmedText
        var step = ValidatedStep(kind: .pauseTrack, description: "Pause track “\(name)”")
        guard let track = findTrack(name, in: ctx) else {
            step.issue = "There's no track called “\(name)”."
            return step
        }
        guard track.status == .active else {
            step.issue = "“\(track.name)” is already paused."
            return step
        }
        step.description = "Pause track “\(track.name)”"
        step.trackName = track.name
        return step
    }
    
    private func validateMode(_ op: PlanOperation) -> ValidatedStep {
        let raw = op.mode.lowercased()
        var step = ValidatedStep(kind: .setMode, description: "Change mode")
        if raw.contains("surv") {
            step.mode = .survival
            step.description = "Switch to Survival mode"
        } else if raw.contains("norm") {
            step.mode = .normal
            step.description = "Switch back to Normal mode"
        } else {
            step.issue = "Mode must be normal or survival."
        }
        return step
    }
    
    // MARK: Matching helpers
    
    private enum TaskMatch {
        case existing(TodoTask)
        case planned(title: String, minutes: Int)
        case ambiguous([String])
        case notFound
    }
    
    /// Exact match first, then a task created earlier in this plan, then a *unique* partial match.
    /// Multiple partial matches are reported as ambiguous instead of guessing.
    private func resolveTask(_ raw: String, in ctx: Context) -> TaskMatch {
        let key = raw.trimmedText.lowercased()
        guard !key.isEmpty else { return .notFound }
        if let exact = ctx.pendingTasks.first(where: { $0.title.lowercased() == key }) {
            return .existing(exact)
        }
        if let planned = ctx.plannedTasks[key] {
            return .planned(title: planned.title, minutes: planned.minutes)
        }
        guard key.count >= 3 else { return .notFound }
        let partial = ctx.pendingTasks.filter {
            let title = $0.title.lowercased()
            return title.contains(key) || key.contains(title)
        }
        if partial.count == 1 { return .existing(partial[0]) }
        if partial.count > 1 { return .ambiguous(partial.map { $0.title }) }
        return .notFound
    }
    
    private func findTrack(_ name: String, in ctx: Context) -> Track? {
        let key = name.trimmedText.lowercased()
        guard !key.isEmpty else { return nil }
        if let exact = ctx.tracks.first(where: { $0.name.lowercased() == key }) {
            return exact
        }
        guard key.count >= 3 else { return nil }
        let partial = ctx.tracks.filter { $0.name.lowercased().contains(key) }
        return partial.count == 1 ? partial[0] : nil
    }
    
    private func orderedByUrgency(_ tasks: [TodoTask], tracks: [Track]) -> [TodoTask] {
        let trackById = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        return tasks.sorted { a, b in
            let aActive = trackById[a.trackId]?.status == .active
            let bActive = trackById[b.trackId]?.status == .active
            if aActive != bActive { return aActive }
            if a.isHardDeadline != b.isHardDeadline { return a.isHardDeadline }
            switch (a.deadline, b.deadline) {
            case let (d1?, d2?) where d1 != d2: return d1 < d2
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            let pA = trackById[a.trackId]?.priority ?? 99
            let pB = trackById[b.trackId]?.priority ?? 99
            if pA != pB { return pA < pB }
            return a.estimatedMinutes < b.estimatedMinutes
        }
    }
    
    // MARK: Free-slot allocation
    
    private func allocate(_ minutes: Int, ctx: inout Context) -> (start: Int, end: Int)? {
        if let slot = ctx.freeSlots.first(where: { $0.durationMinutes >= minutes }) {
            let start = slot.startMinutes
            let end = start + minutes
            consume(start, end + bufferMinutes, ctx: &ctx)
            return (start, end)
        }
        if let best = ctx.freeSlots.max(by: { $0.durationMinutes < $1.durationMinutes }),
           best.durationMinutes >= 20 {
            consume(best.startMinutes, best.endMinutes, ctx: &ctx)
            return (best.startMinutes, best.endMinutes)
        }
        return nil
    }
    
    /// Removes `start..<end` from the remaining free slots (dropping leftovers shorter than 15 min).
    private func consume(_ start: Int, _ end: Int, ctx: inout Context) {
        var remaining: [FreeSlot] = []
        for slot in ctx.freeSlots {
            if end <= slot.startMinutes || start >= slot.endMinutes {
                remaining.append(slot)
                continue
            }
            if start - slot.startMinutes >= 15 {
                remaining.append(FreeSlot(startMinutes: slot.startMinutes, endMinutes: start))
            }
            if slot.endMinutes - end >= 15 {
                remaining.append(FreeSlot(startMinutes: end, endMinutes: slot.endMinutes))
            }
        }
        ctx.freeSlots = remaining
    }
    
    // MARK: Formatting
    
    private func fmt(_ minutes: Int) -> String {
        engine.formatMinutes(minutes)
    }
    
    static func parseDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)
    }
    
    static func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE d MMM"
        return formatter.string(from: date)
    }
    
    static func dayNames(_ days: [Int]) -> String {
        if days.count == 7 { return "Every day" }
        if days == [2, 3, 4, 5, 6] { return "Weekdays" }
        if days == [1, 7] { return "Weekends" }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return days.map { names[$0 - 1] }.joined(separator: ", ")
    }
}

// MARK: - 4. Executor (applies validated steps and reports what really happened)

enum PlanExecutionError: LocalizedError {
    case stale(String)
    
    var errorDescription: String? {
        switch self {
        case .stale(let message): return message
        }
    }
}

final class PlanExecutor {
    private let db: AppDatabase
    private let engine: CortexEngine
    
    struct Outcome {
        var done: [String] = []
        var failed: [String] = []
    }
    
    init(db: AppDatabase = .shared, engine: CortexEngine) {
        self.db = db
        self.engine = engine
    }
    
    /// Runs only the valid steps, in order. Each step re-checks live data so an old
    /// proposal can't overwrite something that changed after it was shown.
    func execute(_ steps: [ValidatedStep]) -> Outcome {
        var outcome = Outcome()
        for step in steps where step.isValid {
            do {
                outcome.done.append(try run(step))
            } catch {
                outcome.failed.append("\(step.description): \(Self.friendly(error))")
            }
        }
        return outcome
    }
    
    private func run(_ step: ValidatedStep) throws -> String {
        switch step.kind {
        case .addTask:
            let task = try engine.addTask(
                title: step.taskTitle,
                trackName: step.trackName,
                estimatedMinutes: step.minutes,
                deadline: step.deadline,
                isHardDeadline: step.hardDeadline
            )
            return "Added “\(task.title)” to \(step.trackName)"
            
        case .completeTask:
            let task = try pendingTask(id: step.existingTaskId, title: step.taskTitle)
            try db.updateTaskStatus(id: task.id, status: .done)
            for block in try db.getBlocks(forDate: Date()) where block.taskId == task.id && block.status == .scheduled {
                try db.updateBlockStatus(id: block.id, status: .completed)
            }
            return "Completed “\(task.title)”"
            
        case .deleteTask:
            let task = try pendingTask(id: step.existingTaskId, title: step.taskTitle)
            try db.deleteTask(task)
            return "Deleted “\(task.title)”"
            
        case .scheduleBlock, .autoSchedule:
            return try schedule(step)
            
        case .addRoutine:
            let routine = try engine.addRoutine(
                name: step.taskTitle,
                daysOfWeek: step.days,
                startTime: engine.formatMinutes(step.startMinutes),
                endTime: engine.formatMinutes(step.endMinutes)
            )
            return "Added routine “\(routine.name)” (\(PlanValidator.dayNames(routine.daysOfWeek)))"
            
        case .createTrack:
            let track = try engine.activateTrack(name: step.trackName, priority: step.priority)
            return "Track “\(track.name)” is active"
            
        case .pauseTrack:
            let track = try engine.setTrackStatus(name: step.trackName, status: .paused)
            return "Paused “\(track.name)”"
            
        case .setMode:
            try engine.setDailyMode(step.mode, for: Date())
            return step.mode == .survival ? "Survival mode is on" : "Back to Normal mode"
        }
    }
    
    private func pendingTask(id: UUID?, title: String) throws -> TodoTask {
        let pending = try db.getAllTasks().filter { $0.status != .done }
        if let id, let match = pending.first(where: { $0.id == id }) {
            return match
        }
        if let match = pending.first(where: { $0.title.lowercased() == title.lowercased() }) {
            return match
        }
        throw PlanExecutionError.stale("“\(title)” isn't pending anymore.")
    }
    
    private func schedule(_ step: ValidatedStep) throws -> String {
        var taskId = step.existingTaskId
        if taskId == nil, !step.taskTitle.isEmpty {
            // The task may have been created by an earlier step in this same plan.
            taskId = try db.getAllTasks().first {
                $0.status != .done && $0.title.lowercased() == step.taskTitle.lowercased()
            }?.id
        }
        
        let now = Date()
        let start = step.startMinutes
        let end = step.endMinutes
        let weekday = Calendar.current.component(.weekday, from: now)
        if let clash = try db.getRoutines(forWeekday: weekday).first(where: { start < $0.endMinutes && end > $0.startMinutes }) {
            throw PlanExecutionError.stale("That time now overlaps “\(clash.name)”.")
        }
        let liveBlocks = try db.getBlocks(forDate: now).filter { $0.status == .scheduled }
        if liveBlocks.contains(where: { start < $0.endMinutes && end > $0.startMinutes }) {
            throw PlanExecutionError.stale("That time is already taken.")
        }
        
        let block = ScheduleBlock(
            date: Calendar.current.startOfDay(for: now),
            startMinutes: start,
            endMinutes: end,
            routineId: nil,
            taskId: taskId,
            status: .scheduled
        )
        try db.saveBlock(block)
        let name = step.taskTitle.isEmpty ? "Focus block" : step.taskTitle
        return "Scheduled “\(name)” \(engine.formatMinutes(start))–\(engine.formatMinutes(end))"
    }
    
    static func friendly(_ error: Error) -> String {
        switch error {
        case CortexError.invalidTimeFormat(let value):
            return "“\(value)” isn't a valid time."
        case CortexError.invalidTimeRange:
            return "The end time must be after the start time."
        case CortexError.trackNotFound:
            return "That track doesn't exist."
        default:
            return error.localizedDescription
        }
    }
}
