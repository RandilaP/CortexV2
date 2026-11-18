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
    
    private static let appGroupID: String = "group.com.randila.cortex2"
    
    private init() throws {
            guard let containerURL = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: Self.appGroupID
            ) else {
                fatalError("App Group '\(Self.appGroupID)' not configured in Xcode.")
            }

            let dbURL = containerURL.appendingPathComponent("cortex.sqlite")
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

            return migrator
        }
}
