//
//  AppDatabase+Routine.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import GRDB

extension AppDatabase {
    
    func saveRoutine(_ routine: Routine) throws {
        try dbPool.write { db in
            try routine.save(db)
        }
    }
    
    func deleteRoutine(_ routine: Routine) throws {
        try dbPool.write { db in
            try routine.delete(db)
        }
    }
    
    func getAllRoutines() throws -> [Routine] {
        try dbPool.read { db in
            try Routine
                .order(Column("startMinutes").asc)
                .fetchAll(db)
        }
    }
    
    func getRoutine(withId id: UUID) throws -> Routine? {
        try dbPool.read { db in
            try Routine.fetchOne(db, key: id)
        }
    }
    
    /// weekday: 1 = Sunday ... 7 = Saturday (matches Calendar.Component.weekday)
    func getRoutines(forWeekday weekday: Int) throws -> [Routine] {
        try getAllRoutines().filter { $0.daysOfWeek.contains(weekday) }
    }
}
