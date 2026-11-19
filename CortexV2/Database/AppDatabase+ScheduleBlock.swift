//
//  AppDatabase+ScheduleBlock.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import GRDB

extension AppDatabase {
    
    func saveBlock(_ block: ScheduleBlock) throws {
        try dbPool.write { db in
            try block.save(db)
        }
    }
    
    func saveBlocks(_ blocks: [ScheduleBlock]) throws {
        try dbPool.write { db in
            for block in blocks {
                try block.save(db)
            }
        }
    }
    
    func deleteBlock(_ block: ScheduleBlock) throws {
        try dbPool.write { db in
            try block.delete(db)
        }
    }
    
    func getBlocks(forDate date: Date) throws -> [ScheduleBlock] {
        let startOfDay = Calendar.current.startOfDay(for: date)
        guard let endOfDay = Calendar.current.date(byAdding: .day, value: 1, to: startOfDay) else {
            return []
        }
        
        return try dbPool.read { db in
            try ScheduleBlock
                .filter(Column("date") >= startOfDay && Column("date") < endOfDay)
                .order(Column("startMinutes").asc)
                .fetchAll(db)
        }
    }
    
    func updateBlockStatus(id: UUID, status: BlockStatus) throws {
        try dbPool.write { db in
            if var block = try ScheduleBlock.fetchOne(db, key: id) {
                block.status = status
                try block.update(db)
            }
        }
    }
    
    /// Clears only task blocks for a day (keeps routines intact for replan_today)
    func deleteTaskBlocks(forDate date: Date) throws {
        let startOfDay = Calendar.current.startOfDay(for: date)
        guard let endOfDay = Calendar.current.date(byAdding: .day, value: 1, to: startOfDay) else {
            return
        }
        
        try dbPool.write { db in
            try ScheduleBlock
                .filter(Column("date") >= startOfDay && Column("date") < endOfDay)
                .filter(Column("taskId") != nil)
                .deleteAll(db)
        }
    }
    
    func getAllBlocks() throws -> [ScheduleBlock] {
        try dbPool.read { db in
            try ScheduleBlock
                .order(Column("date").desc, Column("startMinutes").asc)
                .fetchAll(db)
        }
    }
}
