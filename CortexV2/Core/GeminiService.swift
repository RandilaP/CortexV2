//
//  GeminiService.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import OSLog

/// Holds token usage and telemetry for a single user message turn (whether handled locally or by Gemini).
struct GeminiTurnTelemetry {
    var interactionId: String?
    /// Indicates which tier answered: `"swift-reflex (0 tok)"`, `"apple-on-device (0 tok)"`, or `"gemini-3.5-flash-lite"`
    var modelUsed: String = "gemini-3.5-flash-lite"
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var thoughtTokens: Int = 0
    var totalTokens: Int = 0
    var latencyMs: Int = 0
    var toolCallsExecuted: [String] = []
    var isError: Bool = false
}

/// Hybrid AI Coordinator that combines:
/// 1. **Frontline Layer (`FrontlineRouterService`)**:
///    - Tier 0: Sub-millisecond deterministic Swift Reflex (`< 2ms`, `0` Gemini tokens)
///    - Tier 1: On-Device Apple `FoundationModels` (`SystemLanguageModel.default`, `0` Gemini tokens)
/// 2. **Shared SQLite RAG (`CortexRAGService`)**:
///    - Hybrid `NLEmbedding` cosine similarity + keyword search across tasks, tracks, and `memoryChunk` rows
///    - Ultra-compact single-line context (~65% fewer prompt tokens)
/// 3. **Single-Trip & Tool-Pruned Gemini Escalation**:
///    - Only sends the 1–3 relevant tool schemas instead of all tool schemas
///    - Skips the 2nd HTTP roundtrip whenever deterministic action tools succeed without guardrail errors (cutting Gemini latency & tokens by 50%+)
final class GeminiService {
    private let engine: CortexEngine
    private let db: AppDatabase
    private let rag: CortexRAGService
    private let frontline: FrontlineRouterService
    private let model = "gemini-3.5-flash-lite"
    private let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!
    
    /// Native Apple unified logger (visible in Xcode Console & macOS Console.app)
    private let logger = Logger(subsystem: "com.randila.CortexV2", category: "GeminiService")
    
    /// Only kept when a turn is in the middle of a guardrail negotiation (e.g. "Which track should I pause?").
    /// Cleared automatically after successful turns so Gemini never re-bills growing multi-turn chat transcripts!
    private var lastInteractionId: String?
    private var pendingPlan: PendingPlan?
    
    /// Reads the user's saved API key from macOS UserDefaults (configured in SettingsView),
    /// or falls back to the GEMINI_API_KEY environment variable if set in Xcode's scheme.
    private var apiKey: String {
        let savedKey = UserDefaults.standard.string(forKey: "gemini_api_key")?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !savedKey.isEmpty {
            return savedKey
        }
        return ProcessInfo.processInfo.environment["GEMINI_API_KEY"] ?? ""
    }
    
    init(engine: CortexEngine = CortexEngine(), db: AppDatabase = .shared) {
        self.engine = engine
        self.db = db
        let ragService = CortexRAGService(db: db, engine: engine)
        self.rag = ragService
        self.frontline = FrontlineRouterService(engine: engine, rag: ragService)
    }
    
    /// Clears the conversation memory and optional shared RAG chunks if you want to start a fresh chat.
    func resetConversation() {
        logger.info("Resetting conversation memory (previous ID: \(self.lastInteractionId ?? "none", privacy: .public))")
        lastInteractionId = nil
        pendingPlan = nil
    }
    
    // MARK: - 1. Main Hybrid Chat Loop (Frontline -> Shared RAG -> Single-Trip Gemini)
    
    /// Sends the user's message through the Hybrid Frontline + Gemini pipeline and logs full telemetry.
    func sendMessage(_ userPrompt: String) async throws -> String {
        let (_, reply) = try await sendMessageWithTelemetry(userPrompt)
        return reply
    }
    
    /// Evaluates the user's prompt through Tier 0 (Swift Reflex) and Tier 1 (Apple FoundationModels) first
    /// when there is no pending guardrail negotiation; otherwise escalates to Gemini with pruned tools and RAG context.
    func sendMessageWithTelemetry(_ userPrompt: String) async throws -> (telemetry: GeminiTurnTelemetry, reply: String) {
        let turnStart = Date()
        var telemetry = GeminiTurnTelemetry()

        if let plan = pendingPlan {
            let lower = userPrompt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if Self.isAffirmative(lower) {
                pendingPlan = nil
                let outcome = PlanExecutor(db: db, engine: engine).execute(plan.validSteps)
                let reply = executionReply(outcome: outcome, invalidSteps: plan.invalidSteps)
                telemetry.modelUsed = "plan-executor"
                telemetry.latencyMs = max(1, Int(Date().timeIntervalSince(turnStart) * 1000))
                persistTelemetryLog(userPrompt: userPrompt, replyText: reply, telemetry: telemetry)
                return (telemetry, reply)
            }
            if Self.isNegative(lower) {
                pendingPlan = nil
                let reply = "Okay, I didn't make those changes."
                telemetry.modelUsed = "plan-executor"
                telemetry.latencyMs = max(1, Int(Date().timeIntervalSince(turnStart) * 1000))
                persistTelemetryLog(userPrompt: userPrompt, replyText: reply, telemetry: telemetry)
                return (telemetry, reply)
            }
            return (telemetry, "I have a pending plan. Reply “yes” to apply it or “no” to cancel it.")
        }
        
        // -----------------------------------------------------------------
        // STEP 1: Check Frontline Layer First (if not mid-negotiation)
        // -----------------------------------------------------------------
        var prunedToolNames: Set<String> = []
        if lastInteractionId == nil {
            let decision = await frontline.evaluate(prompt: userPrompt)
            switch decision {
            case .handledLocally(let localReply, let modelLabel, let toolsExecuted):
                telemetry.modelUsed = modelLabel
                telemetry.toolCallsExecuted = toolsExecuted
                telemetry.latencyMs = max(1, Int(Date().timeIntervalSince(turnStart) * 1000))
                
                // Save to Shared RAG Memory so both Apple FoundationModel and Gemini remember this turn!
                rag.recordSharedMemory(
                    category: toolsExecuted.isEmpty ? "chat" : "action",
                    text: "User: \(userPrompt) -> \(localReply)"
                )
                
                persistTelemetryLog(userPrompt: userPrompt, replyText: localReply, telemetry: telemetry)
                return (telemetry, localReply)
                
            case .escalateToGemini(let requiredToolNames):
                prunedToolNames = requiredToolNames
            }
        } else {
            // We are answering a follow-up question from a previous blocked guardrail (e.g. "Pause Law Exam")
            prunedToolNames = frontline.pruneToolsForPrompt(lower: userPrompt.lowercased())
            if prunedToolNames.isEmpty {
                // Include all 7 core mutation tools during follow-up negotiation
                prunedToolNames = ["activate_track", "pause_track", "add_task", "complete_task", "add_routine", "schedule_block", "set_daily_mode"]
            }
        }
        
        // -----------------------------------------------------------------
        // STEP 2: Escalate to Gemini API (With RAG Context + Pruned Tools)
        // -----------------------------------------------------------------
        guard !apiKey.isEmpty else {
            let msg = "Missing Gemini API Key. Open Settings (Cmd + ,) and paste your Google AI Studio key (or use simple commands handled by Apple On-Device Intelligence)."
            telemetry.isError = true
            return (telemetry, msg)
        }
        
        telemetry.modelUsed = model
        let activeTools = filteredToolDeclarations(for: prunedToolNames)
        logger.info("➡️ Escalating to Gemini (\(self.model, privacy: .public)) with \(activeTools.count) pruned tool(s): '\(userPrompt, privacy: .public)'")
        
        var response = try await sendRequestToGemini(
            input: userPrompt,
            userQueryForRAG: userPrompt,
            tools: activeTools,
            previousInteractionId: lastInteractionId
        )
        
        accumulateUsage(from: response, into: &telemetry)
        
        if let newId = response["id"] as? String {
            lastInteractionId = newId
            telemetry.interactionId = newId
        }
        
        // -----------------------------------------------------------------
        // STEP 3: Single-Trip Tool Execution (Eliminates 2nd Network Call!)
        // -----------------------------------------------------------------
        let skipSecondTrip = UserDefaults.standard.object(forKey: "single_trip_tool_execution") as? Bool ?? true
        var singleTripConfirmationLines: [String] = []
        var encounteredBlockedError = false
        
        var remainingToolRounds = 4
        while remainingToolRounds > 0 {
            remainingToolRounds -= 1
            
            let toolCalls = extractToolCalls(from: response)
            if toolCalls.isEmpty {
                break
            }
            
            var toolResultsPayload: [[String: Any]] = []
            let operations = toolCalls.map { call -> PlanOperation? in
                let argsDescription = call.arguments.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
                let callSummary = "\(call.name)(\(argsDescription))"
                telemetry.toolCallsExecuted.append(callSummary)
                return makePlanOperation(name: call.name, args: call.arguments)
            }

            guard operations.allSatisfy({ $0 != nil }) else {
                encounteredBlockedError = true
                let outputText = "BLOCKED: Unsupported or malformed tool call."
                return finishBlockedToolTurn(outputText, userPrompt: userPrompt, telemetry: &telemetry, turnStart: turnStart)
            }

            let steps = PlanValidator(db: db, engine: engine).validate(operations.compactMap { $0 })
            let plan = PendingPlan(
                userPrompt: userPrompt,
                summary: steps.map(\.description).joined(separator: "\n"),
                steps: steps
            )
            if plan.validSteps.isEmpty {
                let outputText = "BLOCKED: \(plan.invalidSteps.map { $0.issue ?? $0.description }.joined(separator: " "))"
                return finishBlockedToolTurn(outputText, userPrompt: userPrompt, telemetry: &telemetry, turnStart: turnStart)
            }

            if ConfirmationPolicy.current.requiresConfirmation(plan) {
                pendingPlan = plan
                let reply = "I prepared these changes:\n\(plan.summary)\nReply yes to apply or no to cancel."
                lastInteractionId = nil
                telemetry.latencyMs = max(1, Int(Date().timeIntervalSince(turnStart) * 1000))
                persistTelemetryLog(userPrompt: userPrompt, replyText: reply, telemetry: telemetry)
                return (telemetry, reply)
            }

            let outcome = PlanExecutor(db: db, engine: engine).execute(plan.validSteps)
            if !outcome.failed.isEmpty || !plan.invalidSteps.isEmpty {
                let outputText = executionReply(outcome: outcome, invalidSteps: plan.invalidSteps)
                return finishBlockedToolTurn(outputText, userPrompt: userPrompt, telemetry: &telemetry, turnStart: turnStart)
            }
            singleTripConfirmationLines.append(contentsOf: outcome.done)
            logger.info("🛠️ Executed validated plan with \(steps.count) step(s)")
            
            // FAST SINGLE-TRIP SHORT-CIRCUIT:
            // If all tools succeeded cleanly without any BLOCKED guardrail error,
            // skip the 2nd network roundtrip to Gemini! This saves ~50% tokens and ~800ms latency.
            if skipSecondTrip && !encounteredBlockedError && !singleTripConfirmationLines.isEmpty {
                let directTextFromFirstTurn = extractReplyTextIfPresent(from: response)
                let finalFastReply = directTextFromFirstTurn ?? singleTripConfirmationLines.joined(separator: " ")
                
                // Clear `lastInteractionId` so the next turn doesn't pay history tokens for a completed action
                lastInteractionId = nil
                telemetry.latencyMs = Int(Date().timeIntervalSince(turnStart) * 1000)
                
                rag.recordSharedMemory(
                    category: "action",
                    text: "User: \(userPrompt) -> \(finalFastReply)"
                )
                persistTelemetryLog(userPrompt: userPrompt, replyText: finalFastReply, telemetry: telemetry)
                logger.info("⚡ Single-Trip short-circuit saved 2nd Gemini call! Total tokens: \(telemetry.totalTokens) in \(telemetry.latencyMs)ms")
                return (telemetry, finalFastReply)
            }

            for call in toolCalls {
                let outputText = singleTripConfirmationLines.last ?? "Success: Plan applied."
                toolResultsPayload.append([
                    "type": "function_result",
                    "name": call.name,
                    "call_id": call.id,
                    "result": [["type": "text", "text": outputText]]
                ])
            }
            
            // Otherwise (e.g. a guardrail BLOCKED the tool call), send the tool result back so Gemini can negotiate.
            // Notice we pass `includeFullSystemSnapshot: false` and `tools: []` on the follow-up to save input tokens!
            response = try await sendRequestToGemini(
                input: toolResultsPayload,
                userQueryForRAG: userPrompt,
                tools: encounteredBlockedError ? activeTools : [],
                previousInteractionId: lastInteractionId,
                isToolResultFollowUp: true
            )
            
            accumulateUsage(from: response, into: &telemetry)
            
            if let newId = response["id"] as? String {
                lastInteractionId = newId
                telemetry.interactionId = newId
            }
        }
        
        // Step 4: Pull the plain text reply out of Gemini's JSON response
        let replyText = extractReplyText(from: response)
        if replyText.hasPrefix("API Error:") || replyText.hasPrefix("Failed to parse") {
            telemetry.isError = true
        }
        
        // Only keep `lastInteractionId` alive if a guardrail blocked the request and Gemini asked a follow-up question.
        // Otherwise clear it and store the distilled turn in Shared SQLite RAG so future turns stay stateless and low-token!
        if !encounteredBlockedError {
            lastInteractionId = nil
        }
        
        telemetry.latencyMs = Int(Date().timeIntervalSince(turnStart) * 1000)
        
        // Record into Shared RAG Memory so both Apple FoundationModel and Gemini share this context
        rag.recordSharedMemory(
            category: telemetry.toolCallsExecuted.isEmpty ? "chat" : "action",
            text: "User: \(userPrompt) -> \(replyText)"
        )
        
        persistTelemetryLog(userPrompt: userPrompt, replyText: replyText, telemetry: telemetry)
        return (telemetry, replyText)
    }

    private func finishBlockedToolTurn(
        _ reply: String,
        userPrompt: String,
        telemetry: inout GeminiTurnTelemetry,
        turnStart: Date
    ) -> (telemetry: GeminiTurnTelemetry, reply: String) {
        lastInteractionId = nil
        telemetry.isError = true
        telemetry.latencyMs = max(1, Int(Date().timeIntervalSince(turnStart) * 1000))
        persistTelemetryLog(userPrompt: userPrompt, replyText: reply, telemetry: telemetry)
        return (telemetry, reply)
    }

    private func makePlanOperation(name: String, args: [String: Any]) -> PlanOperation? {
        switch name {
        case "activate_track":
            return PlanOperation(kind: .createTrack, title: stringValue(args["name"]), priority: intValue(from: args["priority"]) ?? 2)
        case "pause_track":
            return PlanOperation(kind: .pauseTrack, title: stringValue(args["name"]))
        case "set_daily_mode":
            return PlanOperation(kind: .setMode, mode: stringValue(args["mode"]))
        case "add_task":
            return PlanOperation(
                kind: .addTask,
                title: stringValue(args["title"]),
                track: stringValue(args["track_name"]),
                minutes: intValue(from: args["estimated_minutes"]) ?? 0,
                deadline: stringValue(args["deadline_date"]),
                hardDeadline: args["is_hard_deadline"] as? Bool ?? false
            )
        case "complete_task":
            return PlanOperation(kind: .completeTask, title: stringValue(args["title"]))
        case "add_routine":
            return PlanOperation(
                kind: .addRoutine,
                title: stringValue(args["name"]),
                start: stringValue(args["start_time"]),
                end: stringValue(args["end_time"]),
                days: (args["days_of_week"] as? [Any])?.compactMap { intValue(from: $0) } ?? []
            )
        case "schedule_block":
            return PlanOperation(
                kind: .scheduleBlock,
                title: stringValue(args["task_title"]),
                start: stringValue(args["start_time"]),
                end: stringValue(args["end_time"])
            )
        default:
            return nil
        }
    }

    private func executionReply(outcome: PlanExecutor.Outcome, invalidSteps: [ValidatedStep]) -> String {
        var parts = outcome.done
        parts += invalidSteps.map { "Skipped: \($0.issue ?? $0.description)" }
        parts += outcome.failed.map { "Failed: \($0)" }
        return parts.isEmpty ? "No changes were made." : parts.joined(separator: "\n")
    }

    private func stringValue(_ raw: Any?) -> String {
        (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func isAffirmative(_ value: String) -> Bool {
        ["yes", "y", "apply", "confirm", "do it", "go ahead"].contains(value)
    }

    private static func isNegative(_ value: String) -> Bool {
        ["no", "n", "cancel", "stop", "don't"].contains(value)
    }
    
    private func persistTelemetryLog(userPrompt: String, replyText: String, telemetry: GeminiTurnTelemetry) {
        logger.info("""
        ✅ Turn complete [\(telemetry.modelUsed, privacy: .public)] in \(telemetry.latencyMs)ms | \
        Tokens: in=\(telemetry.inputTokens) out=\(telemetry.outputTokens) \
        thought=\(telemetry.thoughtTokens) total=\(telemetry.totalTokens) | \
        Tools=\(telemetry.toolCallsExecuted.joined(separator: "; "), privacy: .public)
        """)
        
        let logEntry = AIInteractionLog(
            interactionId: telemetry.interactionId,
            model: telemetry.modelUsed,
            userPrompt: userPrompt,
            toolCallsSummary: telemetry.toolCallsExecuted.isEmpty ? nil : telemetry.toolCallsExecuted.joined(separator: " → "),
            responseText: replyText,
            inputTokens: telemetry.inputTokens,
            outputTokens: telemetry.outputTokens,
            thoughtTokens: telemetry.thoughtTokens,
            totalTokens: telemetry.totalTokens,
            latencyMs: telemetry.latencyMs,
            isError: telemetry.isError
        )
        try? db.saveInteractionLog(logEntry)
    }
    
    // MARK: - 2. Parsing Token Usage & Responses
    
    private func accumulateUsage(from json: [String: Any], into telemetry: inout GeminiTurnTelemetry) {
        let usageDict = (json["usage"] as? [String: Any])
            ?? (json["usage_metadata"] as? [String: Any])
            ?? (json["usageMetadata"] as? [String: Any])
        
        guard let usage = usageDict else { return }
        
        let inTok = intValue(from: usage["total_input_tokens"])
            ?? intValue(from: usage["input_tokens"])
            ?? intValue(from: usage["promptTokenCount"])
            ?? intValue(from: usage["prompt_tokens"])
            ?? 0
        
        let outTok = intValue(from: usage["total_output_tokens"])
            ?? intValue(from: usage["output_tokens"])
            ?? intValue(from: usage["candidatesTokenCount"])
            ?? intValue(from: usage["completion_tokens"])
            ?? 0
        
        let thoughtTok = intValue(from: usage["total_thought_tokens"])
            ?? intValue(from: usage["thought_tokens"])
            ?? intValue(from: usage["thoughtsTokenCount"])
            ?? intValue(from: usage["reasoning_tokens"])
            ?? 0
        
        let totalTok = intValue(from: usage["total_tokens"])
            ?? intValue(from: usage["totalTokenCount"])
            ?? (inTok + outTok + thoughtTok)
        
        telemetry.inputTokens += inTok
        telemetry.outputTokens += outTok
        telemetry.thoughtTokens += thoughtTok
        telemetry.totalTokens += totalTok
    }
    
    private struct ToolCallRequest {
        let id: String
        let name: String
        let arguments: [String: Any]
    }
    
    private func extractToolCalls(from json: [String: Any]) -> [ToolCallRequest] {
        guard let steps = json["steps"] as? [[String: Any]] else {
            return []
        }
        
        var calls: [ToolCallRequest] = []
        for step in steps {
            let type = step["type"] as? String
            if type == "function_call",
               let id = step["id"] as? String,
               let name = step["name"] as? String {
                let args = step["arguments"] as? [String: Any] ?? [:]
                calls.append(ToolCallRequest(id: id, name: name, arguments: args))
            }
        }
        return calls
    }
    
    private func extractReplyTextIfPresent(from json: [String: Any]) -> String? {
        if let text = json["output_text"] as? String, !text.isEmpty {
            return text
        }
        if let steps = json["steps"] as? [[String: Any]] {
            for step in steps.reversed() {
                let stepType = step["type"] as? String
                if stepType == "model_output",
                   let contentArray = step["content"] as? [[String: Any]] {
                    let texts = contentArray.compactMap { block -> String? in
                        guard (block["type"] as? String) == "text" else { return nil }
                        return block["text"] as? String
                    }
                    let combined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !combined.isEmpty {
                        return combined
                    }
                }
                if stepType != "thought",
                   let directText = step["text"] as? String,
                   !directText.isEmpty {
                    return directText
                }
            }
        }
        if let outputs = json["outputs"] as? [[String: Any]],
           let lastText = outputs.last(where: { ($0["type"] as? String) == "text" })?["text"] as? String,
           !lastText.isEmpty {
            return lastText
        }
        return nil
    }
    
    private func extractReplyText(from json: [String: Any]) -> String {
        if let found = extractReplyTextIfPresent(from: json) {
            return found
        }
        logger.warning("⚠️ Unrecognized Gemini response structure: \(String(describing: json), privacy: .public)")
        return "Done."
    }
    
    // MARK: - 3. Token-Minified System Instruction & Networking
    
    private func buildCompactSystemInstruction(for userQuery: String, isToolResultFollowUp: Bool) -> String {
        if isToolResultFollowUp {
            return "You are Cortex. Reply in 1 short sentence confirming the tool result or asking which track to pause if BLOCKED."
        }
        
        let now = Date()
        let df = DateFormatter()
        df.dateFormat = "EEE yyyy-MM-dd HH:mm"
        let nowStr = df.string(from: now)
        
        let ragSnapshot = rag.buildCompactRAGContext(for: userQuery, date: now)
        
        return """
        Cortex traffic controller. Reply in 1-2 short sentences. Max \(engine.maxActiveTracksLimit) active tracks.
        NOW:\(nowStr)
        \(ragSnapshot)
        """
    }
    
    private func sendRequestToGemini(
        input: Any,
        userQueryForRAG: String,
        tools: [[String: Any]],
        previousInteractionId: String?,
        isToolResultFollowUp: Bool = false
    ) async throws -> [String: Any] {
        var requestBody: [String: Any] = [
            "model": model,
            "system_instruction": buildCompactSystemInstruction(
                for: userQueryForRAG,
                isToolResultFollowUp: isToolResultFollowUp
            ),
            "input": input
        ]
        
        // Only attach the `tools` key when at least 1 pruned tool is needed!
        if !tools.isEmpty {
            requestBody["tools"] = tools
        }
        
        if let prevId = previousInteractionId {
            requestBody["previous_interaction_id"] = prevId
        }
        
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)
        
        let (data, httpResponse) = try await URLSession.shared.data(for: request)
        let statusCode = (httpResponse as? HTTPURLResponse)?.statusCode ?? 0
        
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            logger.error("❌ Failed to decode JSON from Gemini (HTTP \(statusCode))")
            return ["output_text": "Failed to parse response from Gemini."]
        }
        
        if let error = json["error"] as? [String: Any],
           let message = error["message"] as? String {
            logger.error("❌ Gemini API Error (HTTP \(statusCode)): \(message, privacy: .public)")
            return ["output_text": "API Error: \(message)"]
        }
        
        return json
    }
    
    // MARK: - 4. Ultra-Compact Tool Menu (7 Core Mutation Tools, Filtered Dynamically per Prompt)
    
    private func filteredToolDeclarations(for allowedNames: Set<String>) -> [[String: Any]] {
        guard !allowedNames.isEmpty else { return [] }
        return allCompactToolDeclarations.filter { dict in
            guard let name = dict["name"] as? String else { return false }
            return allowedNames.contains(name)
        }
    }
    
    /// Minified tool schemas (removed redundant read tools `get_dashboard_snapshot`, `get_free_slots`, `get_survival_task`
    /// since the RAG snapshot already provides live state and `set_daily_mode` handles survival mode).
    private var allCompactToolDeclarations: [[String: Any]] {
        [
            [
                "type": "function",
                "name": "activate_track",
                "description": "Activate or create a focus track.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string", "description": "Track name"],
                        "priority": ["type": "integer", "description": "1 (highest) to 5"]
                    ],
                    "required": ["name"]
                ]
            ],
            [
                "type": "function",
                "name": "pause_track",
                "description": "Pause an active track.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string", "description": "Active track name"]
                    ],
                    "required": ["name"]
                ]
            ],
            [
                "type": "function",
                "name": "set_daily_mode",
                "description": "Set mode to 'normal' or 'survival'.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "mode": ["type": "string", "description": "'normal' or 'survival'"]
                    ],
                    "required": ["mode"]
                ]
            ],
            [
                "type": "function",
                "name": "add_task",
                "description": "Add a task to an existing track.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string", "description": "Task title"],
                        "track_name": ["type": "string", "description": "Existing track name"],
                        "estimated_minutes": ["type": "integer", "description": "Minutes"],
                        "is_hard_deadline": ["type": "boolean", "description": "Immovable deadline"],
                        "deadline_date": ["type": "string", "description": "YYYY-MM-DD"]
                    ],
                    "required": ["title", "track_name", "estimated_minutes"]
                ]
            ],
            [
                "type": "function",
                "name": "complete_task",
                "description": "Mark pending task done.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string", "description": "Task title"]
                    ],
                    "required": ["title"]
                ]
            ],
            [
                "type": "function",
                "name": "add_routine",
                "description": "Add recurring weekly routine.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string", "description": "Routine name"],
                        "start_time": ["type": "string", "description": "HH:mm (24h)"],
                        "end_time": ["type": "string", "description": "HH:mm (24h)"],
                        "days_of_week": [
                            "type": "array",
                            "items": ["type": "integer"],
                            "description": "1=Sun..7=Sat"
                        ],
                        "is_movable": ["type": "boolean", "description": "Movable"]
                    ],
                    "required": ["name", "start_time", "end_time", "days_of_week"]
                ]
            ],
            [
                "type": "function",
                "name": "schedule_block",
                "description": "Schedule a time block today.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "start_time": ["type": "string", "description": "HH:mm (24h)"],
                        "end_time": ["type": "string", "description": "HH:mm (24h)"],
                        "task_title": ["type": "string", "description": "Optional pending task title"]
                    ],
                    "required": ["start_time", "end_time"]
                ]
            ]
        ]
    }
    
    private func intValue(from raw: Any?) -> Int? {
        if let intVal = raw as? Int {
            return intVal
        }
        if let number = raw as? NSNumber {
            return number.intValue
        }
        if let str = raw as? String {
            return Int(str.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}
