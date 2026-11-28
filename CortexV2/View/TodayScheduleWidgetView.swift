//
//  TodayScheduleWidgetView.swift
//  CortexV2
//
//  Created by Randila on 2026-11-19.
//

import SwiftUI

/// A widget card that displays:
/// 1. The **Current Active Now** banner (currently active timetable block or Free Time window)
/// 2. A toggle between **Today's Timetable** (in chronological order) and **Ordered To-Do List** (in priority order).
///
/// Uses a system glass surface with restrained row highlights.
struct TodayScheduleWidgetView: View {
    var viewModel: CortexViewModel
    var isCompact: Bool = false
    
    enum WidgetMode: String, CaseIterable, Identifiable {
        case timetable = "Timetable"
        case todoList = "Ordered To-Do"
        var id: String { rawValue }
    }
    
    @State private var mode: WidgetMode = .timetable
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1. Top "ACTIVE NOW" Hero Card
            activeNowCard
            
            // 2. Mode Switcher Header (Timetable vs Ordered To-Do List)
            HStack {
                Label(
                    mode == .timetable ? "Today's Timetable" : "Priority To-Do Queue",
                    systemImage: mode == .timetable ? "calendar.day.timeline.left" : "list.number"
                )
                .font(.headline)
                
                Spacer()
                
                Picker("", selection: $mode) {
                    ForEach(WidgetMode.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
            }
            
            // 3. Ordered Content List
            if mode == .timetable {
                timetableListView
            } else {
                orderedTodoListView
            }
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
    
    // MARK: - 1. Active Now Hero Banner
    
    private var activeNowCard: some View {
        let accentTint: Color = viewModel.dailyMode == .survival ? .orange : .accentColor
        
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(viewModel.dailyMode == .survival ? Color.red : Color.green)
                    .frame(width: 8, height: 8)
                
                Text(viewModel.dailyMode == .survival ? "SURVIVAL FOCUS — ACTIVE NOW" : "ACTIVE NOW")
                    .font(.caption2.weight(.heavy))
                    .tracking(0.8)
                    .foregroundStyle(viewModel.dailyMode == .survival ? .orange : .secondary)
                
                Spacer()
                
                Text(CortexViewModel.formatMinutes(viewModel.currentMinutesFromMidnight))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            
            if let currentEntry = viewModel.currentActiveTimetableEntry {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(currentEntry.title)
                            .font(.title3.bold())
                        Text("\(currentEntry.subtitle) • \(CortexViewModel.formatTimeRange(start: currentEntry.startMinutes, end: currentEntry.endMinutes))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if case .block(_, let task?) = currentEntry.kind {
                        Button("Complete") {
                            viewModel.completeTask(task)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.green)
                        .controlSize(.small)
                    }
                }
                
                ProgressView(value: currentEntry.progress(at: viewModel.currentMinutesFromMidnight))
                    .tint(.accentColor)
            } else if viewModel.dailyMode == .survival, let topTask = viewModel.currentActiveTask {
                // Only auto-promote an unscheduled task if the user explicitly enabled SURVIVAL mode!
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(topTask.title)
                            .font(.title3.bold())
                        HStack(spacing: 6) {
                            Text(viewModel.trackName(for: topTask.trackId))
                                .font(.caption.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                            
                            Text("\(topTask.estimatedMinutes)m est.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            
                            if topTask.isHardDeadline {
                                Label("Hard Deadline", systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    Spacer()
                    Button {
                        viewModel.completeTask(topTask)
                    } label: {
                        Label("Done", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
                }
            } else {
                // Nothing is scheduled at this exact minute -> You are in FREE TIME!
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Free Time")
                            .font(.title3.bold())
                        if let freeSlot = viewModel.currentActiveFreeSlot {
                            Text("Open window until \(CortexViewModel.formatMinutes(freeSlot.endMinutes)) (\(freeSlot.endMinutes - viewModel.currentMinutesFromMidnight)m left)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let nextEntry = viewModel.nextUpcomingTimetableEntry {
                            Text("Next up at \(CortexViewModel.formatMinutes(nextEntry.startMinutes)): \(nextEntry.title)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("No scheduled blocks active right now.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(accentTint.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }
    
    // MARK: - 2. Chronological Timetable View
    
    private var timetableListView: some View {
        let entries = viewModel.orderedTimetable
        
        return Group {
            if entries.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "calendar.badge.plus")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("No routines or blocks scheduled for today yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text("Use 'Schedule Block' above or ask Cortex in Chat to schedule your tasks!")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                VStack(spacing: 8) {
                    ForEach(entries) { entry in
                        let isNow = entry.isCurrent(at: viewModel.currentMinutesFromMidnight)
                        let isPast = entry.endMinutes <= viewModel.currentMinutesFromMidnight
                        
                        HStack(spacing: 12) {
                            // Time Pill
                            Text(CortexViewModel.formatTimeRange(start: entry.startMinutes, end: entry.endMinutes))
                                .font(.caption.monospacedDigit().weight(isNow ? .bold : .medium))
                                .foregroundStyle(isPast ? .secondary : .primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(isNow ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
                                )
                            
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(entry.title)
                                        .font(.subheadline.weight(isNow ? .bold : .medium))
                                        .strikethrough(isPast)
                                        .foregroundStyle(isPast ? .secondary : .primary)
                                    
                                    if isNow {
                                        Text("NOW")
                                            .font(.system(size: 9, weight: .heavy))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.green.opacity(0.12)))
                                    }
                                }
                                Text(entry.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            
                            Spacer()
                            
                            Text("\(entry.durationMinutes)m")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            
                            if case .block(let block, _) = entry.kind {
                                Button {
                                    viewModel.deleteBlock(block)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Remove scheduled block")
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isNow ? Color.accentColor.opacity(0.08) : Color.clear)
                        )
                    }
                }
            }
        }
    }
    
    // MARK: - 3. Ordered Priority To-Do List View
    
    private var orderedTodoListView: some View {
        let tasks = viewModel.visibleTodoList
        let activeTaskId = viewModel.currentActiveTask?.id
        
        return Group {
            if tasks.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                    Text("All pending tasks completed!")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                        let isCurrentActive = (task.id == activeTaskId)
                        
                        HStack(spacing: 10) {
                            // Order badge (#1, #2, ...)
                            Text("#\(index + 1)")
                                .font(.caption.monospacedDigit().bold())
                                .foregroundStyle(isCurrentActive ? .primary : .secondary)
                                .frame(width: 28, height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isCurrentActive ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
                                )
                            
                            Button {
                                viewModel.completeTask(task)
                            } label: {
                                Image(systemName: "circle")
                                    .font(.body)
                                    .foregroundStyle(isCurrentActive ? Color.accentColor : .secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Mark '\(task.title)' complete")
                            
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(task.title)
                                        .font(.subheadline.weight(isCurrentActive ? .bold : .regular))
                                    
                                    if isCurrentActive {
                                        Text("UP NOW")
                                            .font(.system(size: 9, weight: .heavy))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                                    }
                                }
                                
                                HStack(spacing: 6) {
                                    Text(viewModel.trackName(for: task.trackId))
                                        .font(.caption2.bold())
                                        .foregroundStyle(.secondary)
                                    
                                    if let deadline = task.deadline {
                                        Text("• Due \(deadline.formatted(date: .abbreviated, time: .omitted))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            
                            Spacer()
                            
                            if task.isHardDeadline {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.caption)
                                    .help("Hard Deadline")
                            }
                            
                            Text("\(task.estimatedMinutes)m")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            
                            Button {
                                viewModel.deleteTask(task)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Delete task")
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isCurrentActive ? Color.accentColor.opacity(0.08) : Color.clear)
                        )
                    }
                }
            }
        }
    }
}
