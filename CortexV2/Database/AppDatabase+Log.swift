//
//  AppDatabase+Log.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import GRDB

extension AppDatabase {
    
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
}
