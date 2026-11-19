//
//  AppDatabase+DailyState.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import GRDB

extension AppDatabase {
    
    /// Normalizes the date to start-of-day so each calendar day has one unique DailyState
    func saveDailyState(_ state: DailyState) throws {
        var normalized = state
        normalized.date = Calendar.current.startOfDay(for: state.date)
        
        try dbPool.write { db in
            try normalized.save(db)
        }
    }
    
    func getDailyState(forDate date: Date) throws -> DailyState? {
        let startOfDay = Calendar.current.startOfDay(for: date)
        return try dbPool.read { db in
            try DailyState
                .filter(Column("date") == startOfDay)
                .fetchOne(db)
        }
    }
    
    func setDailyMode(_ mode: DailyMode, forDate date: Date, defaultAvailableMinutes: Int = 480) throws {
        let startOfDay = Calendar.current.startOfDay(for: date)
        try dbPool.write { db in
            if var existing = try DailyState.filter(Column("date") == startOfDay).fetchOne(db) {
                existing.mode = mode
                try existing.update(db)
            } else {
                let newState = DailyState(
                    date: startOfDay,
                    mode: mode,
                    availableMinutes: defaultAvailableMinutes
                )
                try newState.insert(db)
            }
        }
    }
    
    func deleteDailyState(_ state: DailyState) throws {
        try dbPool.write { db in
            try state.delete(db)
        }
    }
    
    func getAllDailyStates() throws -> [DailyState] {
        try dbPool.read { db in
            try DailyState
                .order(Column("date").desc)
                .fetchAll(db)
        }
    }
}
