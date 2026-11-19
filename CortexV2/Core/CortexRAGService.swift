//
//  CortexRAGService.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import NaturalLanguage

/// Shared Local Retrieval-Augmented Generation (RAG) & Context Compression service.
/// - Used by **both** Apple's On-Device `FoundationModels` and Google's `GeminiService`.
/// - Combines:
///   1. **Apple `NLEmbedding`** on-device sentence vectors (cosine similarity)
///   2. **Keyword BM25-style overlap** for exact entity names (track/task titles)
///   3. **Ultra-Compact Single-Line DSL** (~65% fewer tokens than verbose multi-line snapshots)
final class CortexRAGService {
    private let db: AppDatabase
    private let engine: CortexEngine
    private let sentenceEmbedding = NLEmbedding.sentenceEmbedding(for: .english)
    
    init(db: AppDatabase = .shared, engine: CortexEngine = CortexEngine()) {
        self.db = db
        self.engine = engine
    }
    
    // MARK: - 1. Storing Shared Memories (Written by Both Local Model & Gemini)
    
    /// Stores a distilled fact, user preference, or action summary into SQLite so both models share memory
    /// without needing expensive multi-turn conversation history (`previous_interaction_id`).
    func recordSharedMemory(category: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        
        let kws = extractKeywords(from: trimmed).joined(separator: " ")
        let vectorJSON = encodeVector(computeEmbedding(for: trimmed))
        
        let chunk = MemoryChunk(
            category: category,
            content: String(trimmed.prefix(240)),
            keywords: kws,
            embeddingJSON: vectorJSON
        )
        try? db.saveMemoryChunk(chunk)
    }
    
    // MARK: - 2. Retrieving Ultra-Compact RAG Context for Prompts
    
    /// Builds a token-minified context string containing only:
    /// - Current mode & active/paused tracks
    /// - Top-K relevant pending tasks (scored by semantic + keyword relevance to `query`, plus top priority tasks)
    /// - Today's active blocks & free slots in compact `HH:mm-HH:mm` notation
    /// - Top-K relevant shared memory chunks from past turns
    func buildCompactRAGContext(for query: String, date: Date = Date(), maxTasks: Int = 6, maxMemories: Int = 3) -> String {
        let mode = (try? db.getDailyState(forDate: date)?.mode) ?? .normal
        let allTracks = (try? db.getAllTracks()) ?? []
        let activeTracks = allTracks.filter { $0.status == .active }
        let pausedTracks = allTracks.filter { $0.status != .active }
        let allTasks = (try? db.getAllTasks()) ?? []
        let pendingTasks = allTasks.filter { $0.status != .done }
        let weekday = Calendar.current.component(.weekday, from: date)
        let routines = (try? db.getRoutines(forWeekday: weekday)) ?? []
        let blocks = ((try? db.getBlocks(forDate: date)) ?? []).filter { $0.status == .scheduled }
        let freeSlots = (try? engine.getFreeSlots(for: date)) ?? []
        
        let trackNameById = Dictionary(uniqueKeysWithValues: allTracks.map { ($0.id, $0.name) })
        let taskTitleById = Dictionary(uniqueKeysWithValues: allTasks.map { ($0.id, $0.title) })
        
        var parts: [String] = []
        
        // 1. Mode & Track Guardrail Summary (Single Line)
        let actStr = activeTracks.isEmpty
            ? "none"
            : activeTracks.map { "\($0.name)(P\($0.priority))" }.joined(separator: ",")
        var trackLine = "MODE:\(mode.rawValue) | ACTIVE_TRACKS(\(activeTracks.count)/\(engine.maxActiveTracksLimit)):\(actStr)"
        if !pausedTracks.isEmpty {
            let pauseStr = pausedTracks.map { $0.name }.joined(separator: ",")
            trackLine += " | PAUSED:\(pauseStr)"
        }
        parts.append(trackLine)
        
        // 2. RAG-Ranked Pending Tasks (Only inject the most relevant + highest priority tasks to save tokens!)
        if pendingTasks.isEmpty {
            parts.append("TASKS:none")
        } else {
            let rankedTasks = rankTasks(pendingTasks, trackNameById: trackNameById, forQuery: query, limit: maxTasks)
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            let taskItems = rankedTasks.map { t -> String in
                let trk = trackNameById[t.trackId] ?? "?"
                var item = "[\(trk)]\(t.title)(\(t.estimatedMinutes)m"
                if let d = t.deadline {
                    item += ",due:\(df.string(from: d))"
                }
                if t.isHardDeadline {
                    item += ",HARD"
                }
                item += ")"
                return item
            }.joined(separator: "; ")
            let omitted = max(0, pendingTasks.count - rankedTasks.count)
            let suffix = omitted > 0 ? " (+\(omitted) more)" : ""
            parts.append("TASKS(\(pendingTasks.count)):\(taskItems)\(suffix)")
        }
        
        // 3. Compact Today's Busy & Free Windows
        var busyItems: [String] = []
        for r in routines {
            busyItems.append("\(r.name)@\(engine.formatMinutes(r.startMinutes))-\(engine.formatMinutes(r.endMinutes))")
        }
        for b in blocks {
            let label = b.taskId.flatMap { taskTitleById[$0] } ?? "Block"
            busyItems.append("\(label)@\(engine.formatMinutes(b.startMinutes))-\(engine.formatMinutes(b.endMinutes))")
        }
        if !busyItems.isEmpty {
            parts.append("BUSY_TODAY:\(busyItems.joined(separator: ","))")
        }
        
        let totalFree = freeSlots.reduce(0) { $0 + $1.durationMinutes }
        let freeStr = freeSlots.prefix(4).map {
            "\(engine.formatMinutes($0.startMinutes))-\(engine.formatMinutes($0.endMinutes))(\($0.durationMinutes)m)"
        }.joined(separator: ",")
        parts.append("FREE_TODAY(\(totalFree)m):\(freeStr.isEmpty ? "none" : freeStr)")
        
        // 4. Shared Semantic Memory Chunks (Retrieved via Hybrid NLEmbedding + Keyword Search)
        let topMemories = retrieveRelevantMemories(for: query, limit: maxMemories)
        if !topMemories.isEmpty {
            let memLine = topMemories.map { $0.content }.joined(separator: " | ")
            parts.append("SHARED_MEM:\(memLine)")
        }
        
        return parts.joined(separator: "\n")
    }
    
    // MARK: - 3. Hybrid Vector + Keyword Retrieval Math
    
    /// Retrieves the top-K relevant `MemoryChunk` rows from SQLite using hybrid cosine similarity + keyword overlap.
    func retrieveRelevantMemories(for query: String, limit: Int = 3) -> [MemoryChunk] {
        guard let allChunks = try? db.getAllMemoryChunks(), !allChunks.isEmpty else {
            return []
        }
        
        let queryKeywords = Set(extractKeywords(from: query))
        let queryVector = computeEmbedding(for: query)
        
        let scored: [(chunk: MemoryChunk, score: Double)] = allChunks.enumerated().map { idx, chunk in
            // 1. Recency bias (most recent 2 turns always stay warm)
            let recencyScore = idx < 2 ? 0.35 : max(0.0, 0.20 - Double(idx) * 0.01)
            
            // 2. Keyword overlap score
            let chunkKeywords = Set(chunk.keywords.split(separator: " ").map(String.init))
            let overlapCount = queryKeywords.intersection(chunkKeywords).count
            let keywordScore = queryKeywords.isEmpty ? 0 : Double(overlapCount) / Double(max(queryKeywords.count, 1)) * 0.55
            
            // 3. NLEmbedding Cosine Similarity score
            var vectorScore = 0.0
            if let qVec = queryVector,
               let cVec = decodeVector(chunk.embeddingJSON) {
                vectorScore = max(0, cosineSimilarity(qVec, cVec)) * 0.60
            }
            
            return (chunk, recencyScore + keywordScore + vectorScore)
        }
        
        return scored
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { $0.chunk }
    }
    
    private func rankTasks(_ tasks: [TodoTask], trackNameById: [UUID: String], forQuery query: String, limit: Int) -> [TodoTask] {
        guard tasks.count > limit else { return tasks }
        
        let queryKeywords = Set(extractKeywords(from: query))
        let queryVector = computeEmbedding(for: query)
        
        let scored = tasks.map { task -> (task: TodoTask, score: Double) in
            let text = "\(trackNameById[task.trackId] ?? "") \(task.title)"
            let taskKeywords = Set(extractKeywords(from: text))
            let overlap = Double(queryKeywords.intersection(taskKeywords).count) * 0.6
            
            var vecSim = 0.0
            if let qVec = queryVector, let tVec = computeEmbedding(for: text) {
                vecSim = max(0, cosineSimilarity(qVec, tVec)) * 0.5
            }
            
            let urgencyBonus = (task.isHardDeadline ? 0.45 : 0.0) + (task.deadline != nil ? 0.2 : 0.0)
            return (task, overlap + vecSim + urgencyBonus)
        }
        
        return scored
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { $0.task }
    }
    
    // MARK: - 4. Embedding & Keyword Helpers
    
    private func extractKeywords(from text: String) -> [String] {
        let stopWords: Set<String> = [
            "the", "a", "an", "to", "for", "in", "on", "at", "of", "and", "or",
            "is", "are", "am", "i", "my", "me", "please", "can", "you", "it", "with"
        ]
        return text
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 && !stopWords.contains($0) }
    }
    
    private func computeEmbedding(for text: String) -> [Double]? {
        guard let embedding = sentenceEmbedding else { return nil }
        return embedding.vector(for: text)
    }
    
    private func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0
        var normA = 0.0
        var normB = 0.0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        let denom = sqrt(normA) * sqrt(normB)
        return denom > 0 ? (dot / denom) : 0
    }
    
    private func encodeVector(_ vector: [Double]?) -> String? {
        guard let vector else { return nil }
        let rounded = vector.prefix(64).map { ( $0 * 1000 ).rounded() / 1000 }
        guard let data = try? JSONEncoder().encode(Array(rounded)) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    
    private func decodeVector(_ json: String?) -> [Double]? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([Double].self, from: data)
    }
}
