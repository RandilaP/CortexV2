//
//  GeminiService.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation

/// Handles talking to Google's Gemini API and letting Gemini run local functions ("tools")
/// inside `CortexEngine`.
final class GeminiService {
    private let apiKey: String
    private let engine: CortexEngine
    private let model = "gemini-3.5-flash-lite"
    private let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!
    
    /// Stores the ID of the last response from Gemini so the AI remembers the conversation history.
    private var lastInteractionId: String?
    
    init(apiKey: String, engine: CortexEngine = CortexEngine()) {
        self.apiKey = apiKey
        self.engine = engine
    }
    
    /// Clears the conversation memory if you want to start a fresh chat.
    func resetConversation() {
        lastInteractionId = nil
    }
    
    // MARK: - 1. Main Chat Loop
    
    /// Sends the user's message to Gemini.
    /// If Gemini decides it needs to call one or more tools (like adding a task or checking free slots),
    /// we run those tools locally and send the results back to Gemini until it gives a final text reply.
    func sendMessage(_ userPrompt: String) async throws -> String {
        // Step 1: Send the user's text to Gemini, linking to `lastInteractionId` for conversation memory
        var response = try await sendRequestToGemini(
            input: userPrompt,
            previousInteractionId: lastInteractionId
        )
        
        // Save the interaction ID from Gemini so future turns remember this chat
        if let newId = response["id"] as? String {
            lastInteractionId = newId
        }
        
        // Step 2: Check if Gemini asked to call any tools.
        // We loop up to 5 times in case Gemini chains multiple tool calls one after another.
        var remainingToolRounds = 5
        while remainingToolRounds > 0 {
            remainingToolRounds -= 1
            
            let toolCalls = extractToolCalls(from: response)
            if toolCalls.isEmpty {
                // Gemini didn't ask for any tools — we have our final answer!
                break
            }
            
            // Step 3: Run each tool Gemini asked for and collect the results
            var toolResultsPayload: [[String: Any]] = []
            for call in toolCalls {
                let outputText = runLocalTool(name: call.name, args: call.arguments)
                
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
            
            if let newId = response["id"] as? String {
                lastInteractionId = newId
            }
        }
        
        // Step 5: Pull the plain text reply out of Gemini's JSON response
        return extractReplyText(from: response)
    }
    
    // MARK: - 2. Parsing Gemini's Response
    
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
    ///
    /// Why you were seeing `"Done."` before:
    /// In the Gemini Interactions API (`Api-Revision: 2026-05-20`), the model's reply inside `steps`
    /// has `"type": "model_output"` and stores its text inside a nested `"content"` array:
    /// ```json
    /// {
    ///   "type": "model_output",
    ///   "content": [
    ///     { "type": "text", "text": "Here is your plan..." }
    ///   ]
    /// }
    /// ```
    /// The old code was looking for a step with `"type": "text"`, which doesn't exist at the top level of `steps`,
    /// so it always fell through to the fallback `"Done."`!
    private func extractReplyText(from json: [String: Any]) -> String {
        // 1. Check top-level output_text if present
        if let text = json["output_text"] as? String, !text.isEmpty {
            return text
        }
        
        // 2. Look inside `steps` for `"model_output"` (or `"text"`) steps
        if let steps = json["steps"] as? [[String: Any]] {
            // Walk backwards from the last step to find the latest model output
            for step in steps.reversed() {
                let stepType = step["type"] as? String
                
                // Standard Interactions API format: step.type == "model_output" -> step.content -> [{type: "text", text: "..."}]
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
                
                // Fallback if a step directly has a "text" field (and isn't an internal "thought" step)
                if stepType != "thought",
                   let directText = step["text"] as? String,
                   !directText.isEmpty {
                    return directText
                }
            }
        }
        
        // 3. Fallback for legacy `outputs` array format just in case
        if let outputs = json["outputs"] as? [[String: Any]],
           let lastText = outputs.last(where: { ($0["type"] as? String) == "text" })?["text"] as? String,
           !lastText.isEmpty {
            return lastText
        }
        
        print("Unrecognized Gemini response structure:", json)
        return "Done."
    }
    
    // MARK: - 3. Networking (HTTP POST to Gemini)
    
    private func sendRequestToGemini(
        input: Any,
        previousInteractionId: String?
    ) async throws -> [String: Any] {
        var requestBody: [String: Any] = [
            "model": model,
            "system_instruction": """
            You are Cortex, a strict personal traffic controller. Keep replies short and direct. \
            Always enforce the engine's guardrails (maximum 2 active tracks).
            """,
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
        
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ["output_text": "Failed to parse response from Gemini."]
        }
        
        if let error = json["error"] as? [String: Any],
           let message = error["message"] as? String {
            return ["output_text": "API Error: \(message)"]
        }
        
        return json
    }
    
    // MARK: - 4. Running Local Swift Tools
    
    /// Matches the tool name Gemini asked for and calls the corresponding method on `CortexEngine`.
    private func runLocalTool(name: String, args: [String: Any]) -> String {
        do {
            switch name {
            case "activate_track":
                let trackName = args["name"] as? String ?? "Untitled"
                let priority = args["priority"] as? Int ?? 1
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
                
            case "add_task":
                let title = args["title"] as? String ?? "Untitled Task"
                let trackName = args["track_name"] as? String ?? ""
                let minutes = args["estimated_minutes"] as? Int ?? 30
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
                
            default:
                return "Unknown tool: \(name)"
            }
        } catch CortexError.trackNotFound(let available) {
            let list = available.isEmpty ? "none" : available.joined(separator: ", ")
            return "BLOCKED: Track not found. Available tracks: \(list). Ask the user which track to use or activate one first."
        } catch CortexError.maxActiveTracksReached(let current) {
            let names = current.map { $0.name }.joined(separator: ", ")
            return "BLOCKED: Max 2 active tracks reached. Currently active: \(names). Ask the user which one to pause using pause_track."
        } catch {
            return "Error: \(error.localizedDescription)"
        }
    }
    
    // MARK: - 5. Tool Menu Sent to Gemini
    
    /// Tells Gemini what functions exist in our app and what parameters they expect.
    private var toolDeclarations: [[String: Any]] {
        [
            [
                "type": "function",
                "name": "activate_track",
                "description": "Activates or creates a focus track. Enforces the max 2 active tracks rule.",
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
                "description": "Pauses an active track to free up one of the 2 active track slots.",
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
                "description": "Switches today to survival mode and returns only the single most urgent task.",
                "parameters": ["type": "object", "properties": [:]]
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
            ]
        ]
    }
    
    private func formatSlot(_ slot: FreeSlot) -> String {
        let startHour = slot.startMinutes / 60
        let startMinute = slot.startMinutes % 60
        let endHour = slot.endMinutes / 60
        let endMinute = slot.endMinutes % 60
        return String(format: "%02d:%02d-%02d:%02d (%dm)", startHour, startMinute, endHour, endMinute, slot.durationMinutes)
    }
}
