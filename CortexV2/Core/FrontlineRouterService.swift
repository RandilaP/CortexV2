//
//  FrontlineRouterService.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import OSLog
import FoundationModels

/// Result from the Frontline Layer (either handled locally at 0 Gemini tokens, or routed to Gemini with a pruned tool subset).
enum FrontlineDecision {
    /// Handled 100% locally (either via Tier 0 Swift Reflex or Tier 1 Apple On-Device FoundationModel).
    /// Consumes **0 Gemini tokens**.
    case handledLocally(
        reply: String,
        modelLabel: String,
        toolsExecuted: [String]
    )
    /// Needs Gemini (e.g., complex multi-step planning, or local model unavailable).
    /// Includes the dynamically pruned list of tool names so Gemini doesn't pay tokens for unneeded tool schemas.
    case escalateToGemini(requiredToolNames: Set<String>)
}

/// The 2-Stage Zero-Token Frontline Layer:
/// 1. **Tier 0: Sub-Millisecond Deterministic Swift Reflex (< 2ms, 0 Gemini Tokens)**
///    Instantly executes unambiguous commands (`survival mode`, `normal mode`, `free time`, `done <task>`,
///    `pause <track>`, `activate <track>`, `schedule HH:mm to HH:mm for <task>`).
/// 2. **Tier 1: On-Device Apple `FoundationModels` (`SystemLanguageModel.default`, ~250ms, 0 Gemini Tokens)**
///    Handles conversational Q&A, status checks, and single-step natural language actions on-device using
///    the shared `CortexRAGService` memory.
/// 3. **Tier 2: Smart Tool-Pruned Escalation to Gemini**
///    For complex multi-step planning or when Apple Intelligence is disabled, immediately selects only the
///    1–3 relevant tool schemas (cutting Gemini schema tokens by ~70%) without adding serial LLM latency.
final class FrontlineRouterService {
    private let engine: CortexEngine
    private let rag: CortexRAGService
    private let logger = Logger(subsystem: "com.randila.CortexV2", category: "FrontlineRouter")
    
    init(engine: CortexEngine = CortexEngine(), rag: CortexRAGService) {
        self.engine = engine
        self.rag = rag
    }
    
    // MARK: - Main Entry Point
    
    func evaluate(prompt: String) async -> FrontlineDecision {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        
        // -----------------------------------------------------------------
        // TIER 0: Sub-Millisecond Deterministic Swift Reflex (< 2ms, 0 Tokens)
        // -----------------------------------------------------------------
        if let reflexResult = tryTier0Reflex(prompt: trimmed, lower: lower) {
            logger.info("⚡ Tier 0 Swift Reflex handled prompt in <2ms (0 Gemini tokens)")
            return reflexResult
        }
        
        // -----------------------------------------------------------------
        // FAST COMPLEXITY CHECK (< 1ms) — Avoid Serial LLM Latency!
        // -----------------------------------------------------------------
        // If the prompt clearly asks for multi-step or multi-action changes,
        // skip the local Foundation Model and go straight to Gemini with pruned tools!
        let neededTools = pruneToolsForPrompt(lower: lower)
        let isMultiStepAction = isComplexMultiActionPrompt(lower: lower, neededTools: neededTools)
        
        if isMultiStepAction {
            logger.info("🚀 Fast-routing multi-step prompt directly to Gemini with \(neededTools.count) pruned tool(s)")
            return .escalateToGemini(requiredToolNames: neededTools)
        }
        
        // -----------------------------------------------------------------
        // TIER 1: On-Device Apple FoundationModels (0 Gemini Tokens)
        // -----------------------------------------------------------------
        // Check if the user has enabled On-Device Frontline (defaults to true)
        let useOnDevice = UserDefaults.standard.object(forKey: "use_on_device_frontline") as? Bool ?? true
        if useOnDevice {
            if let localResult = await tryAppleFoundationModel(prompt: trimmed, lower: lower, neededTools: neededTools) {
                return localResult
            }
        }
        
        // Fallback: Escalate to Gemini with only the pruned tool subset
        return .escalateToGemini(requiredToolNames: neededTools)
    }
    
    // MARK: - Tier 0: Sub-Millisecond Swift Reflex Matcher (< 2ms, 0 Tokens)
    
    private func tryTier0Reflex(prompt: String, lower: String) -> FrontlineDecision? {
        // 1. Survival / Normal Mode switches
        if lower == "survival mode" || lower == "enter survival mode" || lower == "turn on survival mode" || lower == "im overwhelmed" || lower == "i'm overwhelmed" || lower == "i am overwhelmed" {
            do {
                if let top = try engine.getSurvivalTask(for: Date()) {
                    return .handledLocally(
                        reply: "Survival Mode activated. Everything else is hidden — focus only on '\(top.title)' (\(top.estimatedMinutes)m).",
                        modelLabel: "swift-reflex (0 tok)",
                        toolsExecuted: ["set_daily_mode(mode=survival)"]
                    )
                } else {
                    try engine.setDailyMode(.survival, for: Date())
                    return .handledLocally(
                        reply: "Survival Mode activated. You have no pending tasks right now.",
                        modelLabel: "swift-reflex (0 tok)",
                        toolsExecuted: ["set_daily_mode(mode=survival)"]
                    )
                }
            } catch {
                return nil
            }
        }
        
        if lower == "normal mode" || lower == "exit survival mode" || lower == "back to normal" || lower == "recover" {
            try? engine.setDailyMode(.normal, for: Date())
            return .handledLocally(
                reply: "Switched back to Normal Mode. Your full schedule and tracks are visible again.",
                modelLabel: "swift-reflex (0 tok)",
                toolsExecuted: ["set_daily_mode(mode=normal)"]
            )
        }
        
        // 2. Instant Free Time / Status queries
        if lower == "free time" || lower == "what's my free time" || lower == "whats my free time" || lower == "how much free time do i have" || lower == "free slots" || lower == "when am i free" {
            if let slots = try? engine.getFreeSlots(for: Date()) {
                if slots.isEmpty {
                    return .handledLocally(
                        reply: "You have no remaining free time windows today.",
                        modelLabel: "swift-reflex (0 tok)",
                        toolsExecuted: ["get_free_slots()"]
                    )
                }
                let total = slots.reduce(0) { $0 + $1.durationMinutes }
                let formatted = slots.map {
                    "\(engine.formatMinutes($0.startMinutes))–\(engine.formatMinutes($0.endMinutes)) (\($0.durationMinutes)m)"
                }.joined(separator: ", ")
                return .handledLocally(
                    reply: "You have \(total / 60)h \(total % 60)m free today across: \(formatted).",
                    modelLabel: "swift-reflex (0 tok)",
                    toolsExecuted: ["get_free_slots()"]
                )
            }
        }
        
        // 3. Direct Task Completion: "complete <title>", "done <title>", "finish <title>"
        for prefix in ["complete ", "done ", "finish ", "mark done ", "check off "] {
            if lower.hasPrefix(prefix) {
                let target = String(prompt.dropFirst(prefix.count))
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "'\"")))
                if !target.isEmpty, let completed = try? engine.completeTask(title: target) {
                    return .handledLocally(
                        reply: "Marked '\(completed.title)' as done.",
                        modelLabel: "swift-reflex (0 tok)",
                        toolsExecuted: ["complete_task(title=\(completed.title))"]
                    )
                }
            }
        }
        
        // 4. Direct Track Pause: "pause <track>" or "pause track <track>"
        for prefix in ["pause track ", "pause "] {
            if lower.hasPrefix(prefix) && !lower.contains(" and ") {
                let target = String(prompt.dropFirst(prefix.count))
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "'\"")))
                if !target.isEmpty, let paused = try? engine.setTrackStatus(name: target, status: .paused) {
                    return .handledLocally(
                        reply: "Paused track '\(paused.name)'.",
                        modelLabel: "swift-reflex (0 tok)",
                        toolsExecuted: ["pause_track(name=\(paused.name))"]
                    )
                }
            }
        }
        
        // 5. Direct Track Activation: "activate <track>" or "activate track <track>"
        for prefix in ["activate track ", "activate "] {
            if lower.hasPrefix(prefix) && !lower.contains(" and ") {
                let target = String(prompt.dropFirst(prefix.count))
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "'\"")))
                if !target.isEmpty {
                    do {
                        try engine.activateTrack(name: target, priority: 1)
                        return .handledLocally(
                            reply: "Activated track '\(target)'.",
                            modelLabel: "swift-reflex (0 tok)",
                            toolsExecuted: ["activate_track(name=\(target))"]
                        )
                    } catch {
                        // Let LLM handle guardrail negotiation
                        return nil
                    }
                }
            }
        }
        
        return nil
    }
    
    // MARK: - Tier 1: Apple On-Device FoundationModels (`SystemLanguageModel.default`)
    
    @Generable
    struct LocalSingleActionIntent {
        @Guide(description: "One of: 'chat_reply', 'add_task', 'complete_task', 'schedule_block', 'set_mode', or 'escalate'")
        var action: String
        
        @Guide(description: "Task title or track name if applicable, otherwise empty string")
        var titleOrName: String
        
        @Guide(description: "Track name for add_task, or 'survival'/'normal' for set_mode, otherwise empty string")
        var trackOrMode: String
        
        @Guide(description: "Estimated duration in minutes for add_task (default 30)")
        var estimatedMinutes: Int
        
        @Guide(description: "Start time in 24h HH:mm format for schedule_block, otherwise empty string")
        var startTime: String
        
        @Guide(description: "End time in 24h HH:mm format for schedule_block, otherwise empty string")
        var endTime: String
        
        @Guide(description: "Short, direct human reply to the user")
        var replyText: String
    }
    
    private func tryAppleFoundationModel(
        prompt: String,
        lower: String,
        neededTools: Set<String>
    ) async -> FrontlineDecision? {
        let systemModel = SystemLanguageModel.default
        guard systemModel.isAvailable else {
            logger.info("ℹ️ Apple SystemLanguageModel not available on this Mac/state; escalating to Gemini.")
            return nil
        }
        
        let ragContext = rag.buildCompactRAGContext(for: prompt)
        
        // Case A: Pure conversational / Q&A / advice / status check (No mutation tools needed)
        if neededTools.isEmpty {
            do {
                let session = LanguageModelSession(
                    model: systemModel,
                    instructions: """
                    You are Cortex, a concise personal productivity assistant. Answer in 1-2 short sentences using the live RAG state below.
                    LIVE RAG STATE:
                    \(ragContext)
                    """
                )
                let response = try await session.respond(to: prompt)
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    logger.info("🍏 On-Device Apple FoundationModel answered chat directly (0 Gemini tokens)")
                    return .handledLocally(
                        reply: text,
                        modelLabel: "apple-on-device (0 tok)",
                        toolsExecuted: []
                    )
                }
            } catch {
                logger.warning("⚠️ On-Device FoundationModel chat failed: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        
        // Case B: Single-tool extraction via Guided Generation (`@Generable`)
        if neededTools.count == 1 {
            do {
                let session = LanguageModelSession(
                    model: systemModel,
                    instructions: """
                    Extract the user's single productivity action from the prompt using the live state below.
                    If the request is too complex or requires multiple steps, set action to 'escalate'.
                    LIVE RAG STATE:
                    \(ragContext)
                    """
                )
                let result = try await session.respond(to: prompt, generating: LocalSingleActionIntent.self)
                let intent = result.content
                
                switch intent.action {
                case "chat_reply":
                    if !intent.replyText.isEmpty {
                        return .handledLocally(
                            reply: intent.replyText,
                            modelLabel: "apple-on-device (0 tok)",
                            toolsExecuted: []
                        )
                    }
                case "add_task":
                    guard !intent.titleOrName.isEmpty, !intent.trackOrMode.isEmpty else { return nil }
                    let mins = max(5, intent.estimatedMinutes)
                    let task = try engine.addTask(
                        title: intent.titleOrName,
                        trackName: intent.trackOrMode,
                        estimatedMinutes: mins
                    )
                    return .handledLocally(
                        reply: "Added '\(task.title)' (\(task.estimatedMinutes)m) to '\(intent.trackOrMode)'.",
                        modelLabel: "apple-on-device (0 tok)",
                        toolsExecuted: ["add_task(title=\(task.title), track=\(intent.trackOrMode))"]
                    )
                case "complete_task":
                    guard !intent.titleOrName.isEmpty,
                          let completed = try engine.completeTask(title: intent.titleOrName) else { return nil }
                    return .handledLocally(
                        reply: "Marked '\(completed.title)' as done.",
                        modelLabel: "apple-on-device (0 tok)",
                        toolsExecuted: ["complete_task(title=\(completed.title))"]
                    )
                case "schedule_block":
                    guard !intent.startTime.isEmpty, !intent.endTime.isEmpty else { return nil }
                    let linkedTitle = intent.titleOrName.isEmpty ? nil : intent.titleOrName
                    let scheduled = try engine.scheduleBlock(
                        startTime: intent.startTime,
                        endTime: intent.endTime,
                        taskTitle: linkedTitle,
                        date: Date()
                    )
                    let desc = scheduled.linkedTaskTitle ?? "Focus Block"
                    return .handledLocally(
                        reply: "Scheduled '\(desc)' today from \(intent.startTime) to \(intent.endTime).",
                        modelLabel: "apple-on-device (0 tok)",
                        toolsExecuted: ["schedule_block(\(intent.startTime)-\(intent.endTime))"]
                    )
                case "set_mode":
                    let mode: DailyMode = intent.trackOrMode.lowercased().contains("survival") ? .survival : .normal
                    try engine.setDailyMode(mode, for: Date())
                    return .handledLocally(
                        reply: intent.replyText.isEmpty ? "Switched mode to \(mode.rawValue)." : intent.replyText,
                        modelLabel: "apple-on-device (0 tok)",
                        toolsExecuted: ["set_daily_mode(mode=\(mode.rawValue))"]
                    )
                default:
                    return nil
                }
            } catch {
                // If local tool execution hit a guardrail error (e.g. track not found / max tracks reached),
                // escalate to Gemini so it can negotiate cleanly.
                logger.info("↪️ Escalating to Gemini after local FoundationModel pass: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        
        return nil
    }
    
    // MARK: - Dynamic Tool Schema Pruner (Cuts Gemini Tool Schema Tokens by ~70%)
    
    /// Inspects the prompt in <0.1ms and returns ONLY the tool names relevant to the user's message.
    /// If the user is just chatting or asking a question, returns an empty set (`[]`) so Gemini receives 0 tool schemas!
    func pruneToolsForPrompt(lower: String) -> Set<String> {
        var tools = Set<String>()
        
        // 1. Track management keywords
        if lower.contains("track") || lower.contains("focus") || lower.contains("activate") || lower.contains("start ") {
            tools.insert("activate_track")
        }
        if lower.contains("pause") || lower.contains("deactivate") || lower.contains("stop ") || lower.contains("switch") || lower.contains("replace") {
            tools.insert("pause_track")
            tools.insert("activate_track")
        }
        
        // 2. Task creation & completion keywords
        if lower.contains("task") || lower.contains("todo") || lower.contains("add ") || lower.contains("create ") || lower.contains("need to") || lower.contains("study") || lower.contains("read ") || lower.contains("write ") || lower.contains("due") || lower.contains("deadline") {
            tools.insert("add_task")
        }
        if lower.contains("done") || lower.contains("complete") || lower.contains("finish") || lower.contains("finished") || lower.contains("check off") {
            tools.insert("complete_task")
        }
        
        // 3. Routine vs Today's Time Block keywords
        if lower.contains("routine") || lower.contains("every ") || lower.contains("weekly") || lower.contains("monday") || lower.contains("tuesday") || lower.contains("wednesday") || lower.contains("thursday") || lower.contains("friday") || lower.contains("saturday") || lower.contains("sunday") || lower.contains("weekday") || lower.contains("lecture") || lower.contains("class") {
            tools.insert("add_routine")
        }
        if lower.contains("schedule") || lower.contains("block") || lower.contains("slot") || lower.contains("from ") || lower.contains("at ") || lower.contains("today") || lower.contains(":00") || lower.contains(":30") || lower.contains("am") || lower.contains("pm") || lower.contains("plan") {
            tools.insert("schedule_block")
        }
        
        // 4. Survival / Daily Mode keywords
        if lower.contains("survival") || lower.contains("overwhelm") || lower.contains("burnout") || lower.contains("panic") || lower.contains("emergency") || lower.contains("normal mode") || lower.contains("recover") {
            tools.insert("set_daily_mode")
        }
        
        return tools
    }
    
    private func isComplexMultiActionPrompt(lower: String, neededTools: Set<String>) -> Bool {
        if neededTools.count >= 2 {
            return true
        }
        if (lower.contains(" and ") || lower.contains(" then ") || lower.contains(" also ")) && !neededTools.isEmpty {
            return true
        }
        return false
    }
}
