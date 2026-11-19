//
//  AppDatabase+Log.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import GRDB

extension AppDatabase {
    
    // MARK: - AI Interaction Telemetry Logs
    
    func saveInteractionLog(_ log: AIInteractionLog) throws {
        try dbPool.write { db in
            try log.save(db)
        }
    }
    
    func getAllInteractionLogs() throws -> [AIInteractionLog] {
        try dbPool.read { db in
            try AIInteractionLog
                .order(Column("createdAt").desc)
                .fetchAll(db)
        }
    }
    
    func deleteInteractionLog(_ log: AIInteractionLog) throws {
        _ = try dbPool.write { db in
            try log.delete(db)
        }
    }
    
    func clearAllInteractionLogs() throws {
        _ = try dbPool.write { db in
            try AIInteractionLog.deleteAll(db)
        }
    }
    
    // MARK: - Shared RAG Memory Chunks
    
    func saveMemoryChunk(_ chunk: MemoryChunk) throws {
        try dbPool.write { db in
            try chunk.save(db)
            
            // Keep table bounded to the 100 most recent chunks for sub-millisecond vector search
            let count = try MemoryChunk.fetchCount(db)
            if count > 100 {
                let oldest = try MemoryChunk
                    .order(Column("createdAt").asc)
                    .limit(count - 100)
                    .fetchAll(db)
                for old in oldest {
                    try old.delete(db)
                }
            }
        }
    }
    
    func getAllMemoryChunks() throws -> [MemoryChunk] {
        try dbPool.read { db in
            try MemoryChunk
                .order(Column("createdAt").desc)
                .fetchAll(db)
        }
    }
    
    func clearAllMemoryChunks() throws {
        _ = try dbPool.write { db in
            try MemoryChunk.deleteAll(db)
        }
    }
}
