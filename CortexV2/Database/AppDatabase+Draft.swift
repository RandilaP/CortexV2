//
//  AppDatabase+Draft.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import GRDB

extension AppDatabase {
    
    func saveDraft(_ draft: Draft) throws {
        var updated = draft
        updated.updatedAt = Date()
        
        try dbPool.write { db in
            try updated.save(db)
        }
    }
    
    func deleteDraft(_ draft: Draft) throws {
        try dbPool.write { db in
            try draft.delete(db)
        }
    }
    
    func getAllDrafts() throws -> [Draft] {
        try dbPool.read { db in
            try Draft
                .order(Column("createdAt").desc)
                .fetchAll(db)
        }
    }
    
    func getDrafts(forTaskId taskId: UUID) throws -> [Draft] {
        try dbPool.read { db in
            try Draft
                .filter(Column("taskId") == taskId)
                .order(Column("createdAt").desc)
                .fetchAll(db)
        }
    }
    
    func updatePostDraft(id: UUID, postDraft: String) throws {
        try dbPool.write { db in
            if var draft = try Draft.fetchOne(db, key: id) {
                draft.postDraft = postDraft
                draft.updatedAt = Date()
                try draft.update(db)
            }
        }
    }
}
