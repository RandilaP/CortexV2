
//
//  AppDatabase+ToDO.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import GRDB

extension AppDatabase {
    
    func saveTask(_ task: TodoTask) throws {
        try dbPool.write { db in
            try task.save(db)
        }
    }
    
    func deleteTask(_ task: TodoTask) throws {
        try dbPool.write { db in
            try task.delete(db)
        }
    }
    
    func getAllTasks() throws -> [TodoTask] {
        try dbPool.read { db in
            try TodoTask.fetchAll(db)
        }
    }
    
    func getTask(withId id: UUID) throws -> TodoTask? {
        try dbPool.read { db in
            try TodoTask.fetchOne(db, key: id)
        }
    }
    
    func getTasks(forTrackId trackId: UUID) throws -> [TodoTask] {
        try dbPool.read { db in
            try TodoTask
                .filter(Column("trackId") == trackId)
                .order(Column("deadline").ascNullsLast)
                .fetchAll(db)
        }
    }
    
    func updateTaskStatus(id: UUID, status: TaskStatus) throws {
        try dbPool.write { db in
            if var task = try TodoTask.fetchOne(db, key: id) {
                task.status = status
                try task.update(db)
            }
        }
    }
}
