//
//  CortexV2Tests.swift
//  CortexV2Tests
//
//  Created by Randila on 2026-11-19.
//

import Foundation
import Testing
@testable import CortexV2

/// Unit tests for `CortexEngine` using Swift's modern `Testing` framework (`@Test` and `#expect`).
/// Each test creates a fresh temporary `AppDatabase` so your real app data is never touched!
struct CortexV2Tests {

    /// Helper that creates a brand-new, empty SQLite database and `CortexEngine` for each test.
    private func makeTestEngine() throws -> (engine: CortexEngine, db: AppDatabase) {
        let db = try AppDatabase(testDatabaseAt: nil)
        let engine = CortexEngine(db: db)
        return (engine, db)
    }

    // MARK: - 1. Track Guardrail Tests

    @Test("Enforces max active tracks limit and allows activating after pausing")
    func trackLimitGuardrail() throws {
        let (engine, db) = try makeTestEngine()
        
        // Save current user default and force limit = 2 for this test
        let previousLimit = UserDefaults.standard.integer(forKey: "max_active_tracks")
        UserDefaults.standard.set(2, forKey: "max_active_tracks")
        defer { UserDefaults.standard.set(previousLimit, forKey: "max_active_tracks") }

        // 1. Activating 2 tracks should succeed
        try engine.activateTrack(name: "Law Exam", priority: 1)
        try engine.activateTrack(name: "Fitness", priority: 2)

        let activeAfterTwo = try db.getAllTracks().filter { $0.status == .active }
        #expect(activeAfterTwo.count == 2)

        // 2. Re-activating an ALREADY active track ("law exam") should update it, NOT duplicate or throw
        try engine.activateTrack(name: "law exam", priority: 1)
        #expect(try db.getAllTracks().count == 2)

        // 3. Activating a 3rd distinct track should throw CortexError.maxActiveTracksReached
        #expect(throws: CortexError.self) {
            try engine.activateTrack(name: "Side Project", priority: 3)
        }

        // 4. Pausing "Fitness" frees a slot so "Side Project" can now be activated
        _ = try engine.setTrackStatus(name: "Fitness", status: .paused)
        try engine.activateTrack(name: "Side Project", priority: 3)

        let finalActiveNames = try db.getAllTracks()
            .filter { $0.status == .active }
            .map { $0.name }
        #expect(finalActiveNames.contains("Law Exam"))
        #expect(finalActiveNames.contains("Side Project"))
    }

    // MARK: - 2. Free Time Slot Math Tests

    @Test("Subtracts routines and scheduled blocks from waking hours accurately")
    func freeSlotsCalculation() throws {
        let (engine, _) = try makeTestEngine()

        // Use tomorrow's date with respectCurrentTime = false so the math is 100% deterministic
        let testDate = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let weekday = Calendar.current.component(.weekday, from: testDate)

        // Add a morning routine: 09:00 - 12:00 (540 - 720)
        _ = try engine.addRoutine(
            name: "Morning Lecture",
            daysOfWeek: [weekday],
            startTime: "09:00",
            endTime: "12:00"
        )

        // Add an afternoon scheduled block: 14:00 - 15:30 (840 - 930)
        _ = try engine.scheduleBlock(
            startTime: "14:00",
            endTime: "15:30",
            taskTitle: nil,
            date: testDate
        )

        // Calculate free slots between 07:00 (420) and 23:00 (1380)
        let slots = try engine.getFreeSlots(
            for: testDate,
            wakeMinutes: 420,
            sleepMinutes: 1380,
            respectCurrentTime: false
        )

        // Expected 3 free windows:
        // 1) 07:00 - 09:00 (420 - 540, 120m)
        // 2) 12:00 - 14:00 (720 - 840, 120m)
        // 3) 15:30 - 23:00 (930 - 1380, 450m)
        #expect(slots.count == 3)
        #expect(slots[0].startMinutes == 420 && slots[0].endMinutes == 540)
        #expect(slots[1].startMinutes == 720 && slots[1].endMinutes == 840)
        #expect(slots[2].startMinutes == 930 && slots[2].endMinutes == 1380)
    }

    // MARK: - 3. Survival Mode Priority Tests

    @Test("Survival mode picks hard deadlines from active tracks and ignores paused tracks")
    func survivalModePrioritization() throws {
        let (engine, _) = try makeTestEngine()

        try engine.activateTrack(name: "Law Exam", priority: 1)
        try engine.activateTrack(name: "Coding", priority: 2)

        // Add an urgent hard-deadline task under "Coding", then pause "Coding"
        _ = try engine.addTask(
            title: "Paused Track Urgent Task",
            trackName: "Coding",
            estimatedMinutes: 15,
            isHardDeadline: true
        )
        _ = try engine.setTrackStatus(name: "Coding", status: .paused)

        // Add two tasks under active "Law Exam" track (one normal, one hard deadline)
        _ = try engine.addTask(
            title: "Read Optional Notes",
            trackName: "Law Exam",
            estimatedMinutes: 20,
            isHardDeadline: false
        )
        _ = try engine.addTask(
            title: "Submit Mock Exam",
            trackName: "Law Exam",
            estimatedMinutes: 60,
            isHardDeadline: true
        )

        // Survival mode should ignore the paused track and pick "Submit Mock Exam"
        let survivalTask = try engine.getSurvivalTask()
        #expect(survivalTask?.title == "Submit Mock Exam")
    }

    // MARK: - 4. Action Plan Harness Tests

    @Test("Validating a plan does not mutate the database")
    func planValidationIsSideEffectFree() throws {
        let (engine, db) = try makeTestEngine()
        try engine.activateTrack(name: "Work", priority: 1)

        let operation = PlanOperation(
            kind: .addTask,
            title: "Write report",
            track: "Work",
            minutes: 45
        )
        let steps = PlanValidator(db: db, engine: engine).validate([operation])

        #expect(steps.count == 1)
        #expect(steps[0].isValid)
        #expect(try db.getAllTasks().isEmpty)
    }

    @Test("Executor applies only validated plan steps")
    func planExecutorAppliesValidatedSteps() throws {
        let (engine, db) = try makeTestEngine()
        try engine.activateTrack(name: "Work", priority: 1)

        let operation = PlanOperation(
            kind: .addTask,
            title: "Write report",
            track: "Work",
            minutes: 45
        )
        let steps = PlanValidator(db: db, engine: engine).validate([operation])
        let outcome = PlanExecutor(db: db, engine: engine).execute(steps)

        #expect(outcome.failed.isEmpty)
        #expect(outcome.done.count == 1)
        #expect(try db.getAllTasks().contains { $0.title == "Write report" })
    }

    @Test("Smart confirmation is required for destructive plans")
    func destructivePlanRequiresConfirmation() throws {
        let (engine, db) = try makeTestEngine()
        try engine.activateTrack(name: "Work", priority: 1)
        let task = try engine.addTask(title: "Delete me", trackName: "Work", estimatedMinutes: 15)

        let operation = PlanOperation(kind: .deleteTask, title: task.title)
        let steps = PlanValidator(db: db, engine: engine).validate([operation])
        let plan = PendingPlan(userPrompt: "delete it", summary: steps[0].description, steps: steps)

        #expect(plan.validSteps.count == 1)
        #expect(ConfirmationPolicy.smart.requiresConfirmation(plan))
        #expect(try db.getAllTasks().contains { $0.id == task.id })
    }
}
