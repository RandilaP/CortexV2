//
//  AppDatabase+Track.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import GRDB


extension AppDatabase {
    
    func saveTrack(_ track: Track) throws {
        try dbPool.write { db in
            try track.save(db)
        }
    }
    
    func deleteTrack(_ track: Track) throws {
        try dbPool.write { db in
            try track.delete(db)
        }
    }
    
    func deleteAllTracks() throws {
        try dbPool.write { db in
            try Track.deleteAll(db)
        }
    }
    
    func getAllTracks() throws -> [Track] {
        try dbPool.read { db in
            try Track.fetchAll(db)
        }
    }
    
    func getTrack(withId id: UUID) throws -> Track? {
        try dbPool.read { db in
            try Track.fetchOne(db, key: id)
        }
    }
    
    func updateTrackStatus(forId id: UUID, status: Track..Status) throws {
        try dbPool.write { db in
            try Track.updateAll(db, id: id, status: status)
        }
    }
}
