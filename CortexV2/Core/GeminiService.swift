//
//  GeminiService.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import OSLog

/// Holds token usage and telemetry for a single user message turn (including any multi-step tool calls).
struct GeminiTurnTelemetry {
    var interactionId: String?
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var thoughtTokens: Int = 0
    var totalTokens: Int = 0
    var latencyMs: Int = 0
    var toolCallsExecuted: [String] = []
    var isError: Bool = false
}

/// Handles talking to Google's Gemini API, running local functions ("tools") inside `CortexEngine`,
/// and recording detailed OSLog + SQLite token & latency telemetry.
final class GeminiService {
    private let engine: CortexEngine
    private let db: AppDatabase
    private let model = "gemini-3.5-flash-lite"
    private let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!
    
    /// Native Apple unified logger (visible in Xcode Console & macOS Console.app)
    private let logger = Logger(subsystem: "com.randila.CortexV2", category: "GeminiService")
    
    /// Stores the ID of the last response from Gemini so the AI remembers the conversation history.
    private var lastInteractionId: String?
    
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
    }
    
    /// Clears the conversation memory if you want to start a fresh chat.
    func resetConversation() {
        logger.info("Resetting Gemini conversation memory (previous ID: \(self.lastInteractionId ?? "none", privacy: .public))")
        lastInteractionId = nil
    }
    
    // MARK: - 1. Main Chat Loop (With Token & Latency Logging)
    
    /// Sends the user's message to Gemini, executes any requested tools, and logs full token usage to SQLite & OSLog.
    func sendMessage(_ userPrompt: String) async throws -> String {
        let (_, reply) = try await sendMessageWithTelemetry(userPrompt)
        return reply
    }
    
    /// Same as `sendMessage(_:)`, but also returns `GeminiTurnTelemetry` so the UI can display token badges on chat bubbles.
    func sendMessageWithTelemetry(_ userPrompt: String) async throws -> (telemetry: GeminiTurnTelemetry, reply: String) {
        let turnStart = Date()
        var telemetry = GeminiTurnTelemetry()
        
        guard !apiKey.isEmpty else {
            let msg = "Missing Gemini API Key. Open Settings (Cmd + ,) and paste your Google AI Studio key."
            telemetry.isError = true
            return (telemetry, msg)
        }
        
        logger.info("➡️ Sending user prompt to Gemini (\(self.model, privacy: .public)): '\(userPrompt, privacy: .public)'")
        
        // Step 1: Send the user's text to Gemini, linking to `lastInteractionId` for conversation memory
        var response = try await sendRequestToGemini(
            input: userPrompt,
            previousInteractionId: lastInteractionId
        )
        
        accumulateUsage(from: response, into: &telemetry)
        
        if let newId = response["id"] as? String {
            lastInteractionId = newId
            telemetry.interactionId = newId
        }
        
        // Step 2: Check if Gemini asked to call any tools.
        var remainingToolRounds = 5
        while remainingToolRounds > 0 {
            remainingToolRounds -= 1
            
            let toolCalls = extractToolCalls(from: response)
            if toolCalls.isEmpty {
                break
            }
            
            // Step 3: Run each tool Gemini asked for and collect the results
            var toolResultsPayload: [[String: Any]] = []
            for call in toolCalls {
                let argsDescription = call.arguments.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
                let callSummary = "\(call.name)(\(argsDescription))"
                telemetry.toolCallsExecuted.append(callSummary)
                
                logger.info("🛠️ Executing tool: \(callSummary, privacy: .public)")
                let outputText = runLocalTool(name: call.name, args: call.arguments)
                logger.info("🛠️ Tool result for \(call.name, privacy: .public): \(outputText, privacy: .public)")
                
                toolResultsPayload.append([
                    "type": "function_result",
                    "name": call.name,
                    "call_id": call.id,
                    "result": [["type": "text", "text": outputText]]
                ])
            }
            
            // Step 4: Send the tool outputs back to Gemini so it can write a human reply
            response = try await sendRequestToGemini(
                input: toolResultsPayload,
                previousInteractionId: lastInteractionId
            )
            
            accumulateUsage(from: response, into: &telemetry)
            
            if let newId = response["id"] as? String {
                lastInteractionId = newId
                telemetry.interactionId = newId
            }
        }
        
        // Step 5: Pull the plain text reply out of Gemini's JSON response
        let replyText = extractReplyText(from: response)
        if replyText.hasPrefix("API Error:") || replyText.hasPrefix("Failed to parse") {
            telemetry.isError = true
        }
        
        telemetry.latencyMs = Int(Date().timeIntervalSince(turnStart) * 1000)
        
        logger.info("""
        ✅ Gemini turn complete in \(telemetry.latencyMs)ms | \
        Tokens: in=\(telemetry.inputTokens) out=\(telemetry.outputTokens) \
        thought=\(telemetry.thoughtTokens) total=\(telemetry.totalTokens) | \
        Tools=\(telemetry.toolCallsExecuted.joined(separator: "; "), privacy: .public)
        """)
        
        // Step 6: Persist log entry into SQLite (`aiInteractionLog` table)
        let logEntry = AIInteractionLog(
            interactionId: telemetry.interactionId,
            model: model,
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
        
        return (telemetry, replyText)
    }
    
    // MARK: - 2. Parsing Token Usage & Responses
    
    /// Extracts token counts from Gemini's `"usage"` (or `"usageMetadata"`) dictionary and adds them to the turn's telemetry.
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
    
    /// A simple struct representing one tool call requested by Gemini.
    private struct ToolCallRequest {
        let id: String
        let name: String
        let arguments: [String: Any]
    }
    
    /// Finds all `"function_call"` steps inside Gemini's JSON response.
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
    
    /// Pulls the final human-readable message out of Gemini's JSON response.
    private func extractReplyText(from json: [String: Any]) -> String {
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
        
        logger.warning("⚠️ Unrecognized Gemini response structure: \(String(describing: json), privacy: .public)")
        return "Done."
    }
    
    // MARK: - 3. Networking (HTTP POST to Gemini)
    
    private func buildSystemInstruction() -> String {
        let now = Date()
        
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "EEEE, yyyy-MM-dd 'at' HH:mm"
        let currentDateTimeString = dateFormatter.string(from: now)
        
        let snapshot = (try? engine.getDashboardSnapshot(for: now)) ?? "Database snapshot unavailable."
        
        return """
        You are Cortex, a strict personal traffic controller. Keep replies short and direct.
        Always enforce the engine's guardrails (maximum \(engine.maxActiveTracksLimit) active tracks).
        
        CURRENT DATE & LOCAL TIME:
        \(currentDateTimeString)
        (Use this exact date to calculate relative deadlines like "tomorrow" or "next Friday" in YYYY-MM-DD format.)
        
        LIVE DATABASE SNAPSHOT:
        \(snapshot)
        """
    }
    
    private func sendRequestToGemini(
        input: Any,
        previousInteractionId: String?
    ) async throws -> [String: Any] {
        var requestBody: [String: Any] = [
            "model": model,
            "system_instruction": buildSystemInstruction(),
            "input": input,
            "tools": toolDeclarations
        ]
        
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
    
    // MARK: - 4. Running Local Swift Tools
    
    private func runLocalTool(name: String, args: [String: Any]) -> String {
        do {
            switch name {
            case "get_dashboard_snapshot":
                return try engine.getDashboardSnapshot(for: Date())
                
            case "activate_track":
                let trackName = args["name"] as? String ?? "Untitled"
                let priority = intValue(from: args["priority"]) ?? 1
                try engine.activateTrack(name: trackName, priority: priority)
                return "Success: Activated track '\(trackName)'."
                
            case "pause_track":
                let trackName = args["name"] as? String ?? ""
                let updated = try engine.setTrackStatus(name: trackName, status: .paused)
                return "Success: Paused track '\(updated.name)'."
                
            case "get_free_slots":
                let slots = try engine.getFreeSlots(for: Date())
                if slots.isEmpty { return "No free slots left today." }
                return slots.map { formatSlot($0) }.joined(separator: ", ")
                
            case "get_survival_task":
                if let task = try engine.getSurvivalTask(for: Date()) {
                    return "Survival mode active. Single priority: \(task.title) (\(task.estimatedMinutes) mins)."
                }
                return "Survival mode active. No pending tasks found."
                
            case "set_daily_mode":
                let modeStr = (args["mode"] as? String ?? "normal").lowercased()
                let mode: DailyMode = (modeStr == "survival") ? .survival : .normal
                try engine.setDailyMode(mode, for: Date())
                if mode == .survival, let topTask = try engine.pickTopSurvivalTask() {
                    return "Switched to SURVIVAL mode. Single priority task: '\(topTask.title)' (\(topTask.estimatedMinutes)m)."
                }
                return "Switched daily mode to '\(mode.rawValue)'."
                
            case "add_task":
                let title = args["title"] as? String ?? "Untitled Task"
                let trackName = args["track_name"] as? String ?? ""
                let minutes = intValue(from: args["estimated_minutes"]) ?? 30
                let isHard = args["is_hard_deadline"] as? Bool ?? false
                
                var deadline: Date? = nil
                if let dateString = args["deadline_date"] as? String {
                    let formatter = DateFormatter()
                    formatter.dateFormat = "yyyy-MM-dd"
                    deadline = formatter.date(from: dateString)
                }
                
                let task = try engine.addTask(
                    title: title,
                    trackName: trackName,
                    estimatedMinutes: minutes,
                    deadline: deadline,
                    isHardDeadline: isHard
                )
                return "Success: Added '\(task.title)' (\(task.estimatedMinutes)m) to '\(trackName)'."
                
            case "complete_task":
                let title = args["title"] as? String ?? ""
                if let completed = try engine.completeTask(title: title) {
                    return "Success: Marked '\(completed.title)' as done."
                }
                return "Could not find a pending task matching '\(title)'."
                
            case "add_routine":
                let name = args["name"] as? String ?? "Routine"
                let startTime = args["start_time"] as? String ?? "09:00"
                let endTime = args["end_time"] as? String ?? "10:00"
                let isMovable = args["is_movable"] as? Bool ?? false
                
                var days: [Int] = []
                if let rawArray = args["days_of_week"] as? [Any] {
                    days = rawArray.compactMap { intValue(from: $0) }
                }
                
                let routine = try engine.addRoutine(
                    name: name,
                    daysOfWeek: days,
                    startTime: startTime,
                    endTime: endTime,
                    isMovable: isMovable
                )
                return "Success: Added routine '\(routine.name)' (\(startTime)-\(endTime)) on days \(routine.daysOfWeek)."
                
            case "schedule_block":
                let startTime = args["start_time"] as? String ?? ""
                let endTime = args["end_time"] as? String ?? ""
                let taskTitle = args["task_title"] as? String
                
                let result = try engine.scheduleBlock(
                    startTime: startTime,
                    endTime: endTime,
                    taskTitle: taskTitle,
                    date: Date()
                )
                if let linked = result.linkedTaskTitle {
                    return "Success: Scheduled '\(linked)' today from \(startTime) to \(endTime)."
                }
                return "Success: Blocked time today from \(startTime) to \(endTime)."
                
            default:
                return "Unknown tool: \(name)"
            }
        } catch CortexError.invalidTimeFormat(let value) {
            return "BLOCKED: Invalid time format '\(value)'. Please use 24-hour HH:mm format (e.g. '09:00' or '14:30')."
        } catch CortexError.invalidTimeRange(let start, let end) {
            return "BLOCKED: End time '\(end)' must be after start time '\(start)'."
        } catch CortexError.trackNotFound(let available) {
            let list = available.isEmpty ? "none" : available.joined(separator: ", ")
            return "BLOCKED: Track not found. Available tracks: \(list). Ask the user which track to use or activate one first."
        } catch CortexError.maxActiveTracksReached(let limit, let current) {
            let names = current.map { $0.name }.joined(separator: ", ")
            return "BLOCKED: Max \(limit) active tracks reached. Currently active: \(names). Ask the user which one to pause using pause_track."
        } catch {
            return "Error: \(error.localizedDescription)"
        }
    }
    
    // MARK: - 5. Tool Menu Sent to Gemini
    
    private var toolDeclarations: [[String: Any]] {
        [
            [
                "type": "function",
                "name": "get_dashboard_snapshot",
                "description": "Returns a full summary of current mode, active/paused tracks, pending tasks, and total free time.",
                "parameters": ["type": "object", "properties": [:]]
            ],
            [
                "type": "function",
                "name": "activate_track",
                "description": "Activates or creates a focus track. Enforces the max active tracks rule.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string", "description": "Name of the track (e.g. Law Exam)"],
                        "priority": ["type": "integer", "description": "Priority 1 (highest) to 5"]
                    ],
                    "required": ["name"]
                ]
            ],
            [
                "type": "function",
                "name": "pause_track",
                "description": "Pauses an active track to free up an active track slot.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string", "description": "Name of the active track to pause"]
                    ],
                    "required": ["name"]
                ]
            ],
            [
                "type": "function",
                "name": "get_free_slots",
                "description": "Returns today's exact free time windows after subtracting routines and scheduled blocks.",
                "parameters": ["type": "object", "properties": [:]]
            ],
            [
                "type": "function",
                "name": "get_survival_task",
                "description": "Switches today to survival mode and returns only the single most urgent task from active tracks.",
                "parameters": ["type": "object", "properties": [:]]
            ],
            [
                "type": "function",
                "name": "set_daily_mode",
                "description": "Switches today's mode between 'normal' and 'survival' (e.g. when recovering from survival mode back to normal).",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "mode": [
                            "type": "string",
                            "description": "Either 'normal' or 'survival'"
                        ]
                    ],
                    "required": ["mode"]
                ]
            ],
            [
                "type": "function",
                "name": "add_task",
                "description": "Creates a new TodoTask under an existing Track.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string", "description": "Short task title"],
                        "track_name": ["type": "string", "description": "Name of the existing track (e.g. Law Exam)"],
                        "estimated_minutes": ["type": "integer", "description": "Estimated duration in minutes"],
                        "is_hard_deadline": ["type": "boolean", "description": "True if the deadline is immovable"],
                        "deadline_date": ["type": "string", "description": "Optional deadline in YYYY-MM-DD format"]
                    ],
                    "required": ["title", "track_name", "estimated_minutes"]
                ]
            ],
            [
                "type": "function",
                "name": "complete_task",
                "description": "Marks a pending task as done by its title.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string", "description": "Title of the task to mark complete"]
                    ],
                    "required": ["title"]
                ]
            ],
            [
                "type": "function",
                "name": "add_routine",
                "description": "Adds a recurring weekly routine (like classes, work, gym) which automatically subtracts from free time slots.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string", "description": "Name of the routine (e.g. Morning Lecture, Gym)"],
                        "start_time": ["type": "string", "description": "Start time in 24-hour HH:mm format (e.g. 09:00)"],
                        "end_time": ["type": "string", "description": "End time in 24-hour HH:mm format (e.g. 12:00)"],
                        "days_of_week": [
                            "type": "array",
                            "items": ["type": "integer"],
                            "description": "Days of the week as integers: 1=Sun, 2=Mon, 3=Tue, 4=Wed, 5=Thu, 6=Fri, 7=Sat. E.g. [2,3,4,5,6] for Mon-Fri."
                        ],
                        "is_movable": ["type": "boolean", "description": "True if this routine can be moved in emergencies"]
                    ],
                    "required": ["name", "start_time", "end_time", "days_of_week"]
                ]
            ],
            [
                "type": "function",
                "name": "schedule_block",
                "description": "Schedules a time block for today (optionally linked to an existing TodoTask) and subtracts it from today's free slots.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "start_time": ["type": "string", "description": "Start time in 24-hour HH:mm format (e.g. 14:00)"],
                        "end_time": ["type": "string", "description": "End time in 24-hour HH:mm format (e.g. 15:00)"],
                        "task_title": ["type": "string", "description": "Optional title of an existing pending task to assign to this block"]
                    ],
                    "required": ["start_time", "end_time"]
                ]
            ]
        ]
    }
    
    /// Safely converts a JSON value (Int, Double/NSNumber, or numeric String) into a Swift Int.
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
    
    private func formatSlot(_ slot: FreeSlot) -> String {
        let startHour = slot.startMinutes / 60
        let startMinute = slot.startMinutes % 60
        let endHour = slot.endMinutes / 60
        let endMinute = slot.endMinutes % 60
        return String(format: "%02d:%02d-%02d:%02d (%dm)", startHour, startMinute, endHour, endMinute, slot.durationMinutes)
    }
}
