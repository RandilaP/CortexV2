//
//  AppDatabase.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import GRDB

final class AppDatabase {
    static let shared = try! AppDatabase()
    let dbPool: DatabasePool
    
    private init() throws {
        let fileManager = FileManager.default
        let applicationSupportURL = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let appDirectoryName = Bundle.main.bundleIdentifier ?? "CortexV2"
        let appDirectoryURL = applicationSupportURL.appendingPathComponent(
            appDirectoryName,
            isDirectory: true
        )
        try fileManager.createDirectory(
            at: appDirectoryURL,
            withIntermediateDirectories: true
        )

        let dbURL = appDirectoryURL.appendingPathComponent("cortex.sqlite")
        dbPool = try DatabasePool(path: dbURL.path)
        try migrator.migrate(dbPool)
    }
    
    /// Creates an isolated, temporary SQLite database in a temporary directory for unit testing.
    /// This guarantees unit tests never touch or overwrite your real app data!
    init(testDatabaseAt customURL: URL? = nil) throws {
        let dbURL = customURL ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("cortex_test_\(UUID().uuidString).sqlite")
        dbPool = try DatabasePool(path: dbURL.path)
        try migrator.migrate(dbPool)
    }
    
    private var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1_initial_schema") { db in
            try db.create(table: "track") { t in
                t.column("id", .blob).primaryKey()
                t.column("name", .text).notNull()
                t.column("status", .text).notNull()
                t.column("priority", .integer).notNull()
            }

            try db.create(table: "todoTask") { t in
                t.column("id", .blob).primaryKey()
                t.column("trackId", .blob).notNull().references("track", onDelete: .cascade)
                t.column("title", .text).notNull()
                t.column("deadline", .datetime)
                t.column("estimatedMinutes", .integer).notNull()
                t.column("status", .text).notNull()
                t.column("isHardDeadline", .boolean).notNull()
            }

            try db.create(table: "dailyState") { t in
                t.column("id", .blob).primaryKey()
                t.column("date", .datetime).notNull().unique()
                t.column("mode", .text).notNull()
                t.column("availableMinutes", .integer).notNull()
            }

            try db.create(table: "routine") { t in
                t.column("id", .blob).primaryKey()
                t.column("name", .text).notNull()
                t.column("daysOfWeek", .text).notNull() // Stored as JSON array
                t.column("startMinutes", .integer).notNull()
                t.column("endMinutes", .integer).notNull()
                t.column("isMovable", .boolean).notNull()
            }

            try db.create(table: "scheduleBlock") { t in
                t.column("id", .blob).primaryKey()
                t.column("date", .datetime).notNull()
                t.column("startMinutes", .integer).notNull()
                t.column("endMinutes", .integer).notNull()
                t.column("routineId", .blob).references("routine", onDelete: .cascade)
                t.column("taskId", .blob).references("todoTask", onDelete: .cascade)
                t.column("status", .text).notNull()
            }

            try db.create(table: "draft") { t in
                t.column("id", .blob).primaryKey()
                t.column("taskId", .blob).notNull().references("todoTask", onDelete: .cascade)
                t.column("rawNote", .text).notNull()
                t.column("postDraft", .text)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
        }
        
        migrator.registerMigration("v2_ai_interaction_logs") { db in
            try db.create(table: "aiInteractionLog") { t in
                t.column("id", .blob).primaryKey()
                t.column("interactionId", .text)
                t.column("model", .text).notNull()
                t.column("userPrompt", .text).notNull()
                t.column("toolCallsSummary", .text)
                t.column("responseText", .text).notNull()
                t.column("inputTokens", .integer).notNull()
                t.column("outputTokens", .integer).notNull()
                t.column("thoughtTokens", .integer).notNull()
                t.column("totalTokens", .integer).notNull()
                t.column("latencyMs", .integer).notNull()
                t.column("isError", .boolean).notNull()
                t.column("createdAt", .datetime).notNull()
            }
        }
        
        migrator.registerMigration("v3_shared_rag_memory") { db in
            try db.create(table: "memoryChunk") { t in
                t.column("id", .blob).primaryKey()
                t.column("category", .text).notNull()
                t.column("content", .text).notNull()
                t.column("keywords", .text).notNull()
                t.column("embeddingJSON", .text)
                t.column("createdAt", .datetime).notNull()
            }
        }

        return migrator
    }
}
