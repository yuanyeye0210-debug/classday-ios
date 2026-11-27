import SwiftUI
import PhotosUI
import Security
import UIKit
import ClassdayCore

struct CourseDetailView: View {
    var presentation: CoursePresentation
    var namespace: Namespace.ID
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focusedMeetingID: UUID?
    @State private var appeared = false
    @State private var showGradeEditor = false
    @State private var showRoomMap = false
    @State private var showCancelSessions = false

    var body: some View {
        let course = model.course(presentation.courseID)
        let baseMeeting = course?.meetings.first { $0.id == presentation.meetingID } ?? course?.meetings.first
        let meeting = course?.meetings.first { $0.id == focusedMeetingID } ?? baseMeeting
        VStack(spacing: 0) {
            HStack {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86)) {
                        model.presented = nil
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("课程详情")
                    }
                    .font(.system(size: 17, weight: .semibold))
                }
                .accessibilityLabel("返回课表")
                Spacer()
                Menu {
                    Button("编辑课程") { model.editor = .edit(presentation.courseID) }
                    Button("调整时间") {
                        model.editor = .reschedule(courseID: presentation.courseID, meetingID: presentation.meetingID)
                    }
                    if let occurrence = model.occurrences().first(where: { $0.meetingID == presentation.meetingID && $0.weekIndex == model.weekIndex }) {
                        Button("仅本周取消") { model.cancelThisWeek(occurrence) }
                        Button("本周推迟 10 分钟") { model.delayThisWeek(occurrence) }
                    }
                    Button("设置某周某节不上") { showCancelSessions = true }
                    if let course {
                        Button("导航到教室") {
                            showRoomMap = true
                        }
                    }
                    Button("删除课程", role: .destructive) { model.confirmDeleteCourseID = presentation.courseID }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("更多操作")
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16)
            .padding(.top, 8)

            if let course, let meeting {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        visualHero(course: course, meeting: meeting)
                            .staggerIn(index: 0, on: appeared)
                        if nextOccurrence(course: course) != nil {
                            bigFact(course: course)
                                .staggerIn(index: 1, on: appeared)
                                .padding(.top, 20)
                        }
                        weekStrip(course: course, focused: meeting)
                            .staggerIn(index: 2, on: appeared)
                            .padding(.top, 18)
                        infoSticker(
                            icon: "mappin.and.ellipse",
                            label: "上课地点",
                            primary: course.location,
                            secondary: course.note,
                            course: course
                        )
                        .staggerIn(index: 3, on: appeared)
                        .padding(.top, 12)
                        infoSticker(
                            icon: "person.fill",
                            label: "任课教师",
                            primary: course.teacher.isEmpty ? "未填写" : course.teacher,
                            secondary: course.department,
                            course: course
                        )
                        .staggerIn(index: 4, on: appeared)
                        .padding(.top, 10)
                        scheduleCard(course: course, focusedID: meeting.id)
                            .staggerIn(index: 5, on: appeared)
                            .padding(.top, 10)
                        gradeCard(course)
                            .staggerIn(index: 6, on: appeared)
                            .padding(.top, 10)
                        reminderCard(course)
                            .staggerIn(index: 7, on: appeared)
                            .padding(.top, 10)
                        PrimaryButton(title: "编辑课程") {
                            model.editor = .edit(course.id)
                        }
                        .padding(.top, 20)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                    .onAppear { appeared = true }
                }
                .scrollIndicators(.hidden)
            } else {
                Text("这门课已经不在课表里")
                    .foregroundStyle(Theme.secondary)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: $showGradeEditor) {
            GradeEditorView(courseID: presentation.courseID)
        }
        .sheet(isPresented: $showRoomMap) {
            if let course { RoomMapPreview(location: course.location, pin: model.document.rooms.first { $0.name == course.location }) }
        }
        .sheet(isPresented: $showCancelSessions) {
            CourseCancelSessionsSheet(courseID: presentation.courseID, initialMeetingID: meeting?.id ?? presentation.meetingID)
        }
    }

    private func gradeCard(_ course: Course) -> some View {
        let bar = Theme.courseBackground(course.colorID, scheme: scheme)
        let ink = Theme.courseInk(course.colorID, scheme: scheme)
        return HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(bar)
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(ink)
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text("成绩")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.secondary)
                if let scheme = course.gradeScheme, let final = scheme.finalGrade, let normalized = scheme.normalizedFinal {
                    Text("\(Self.numberText(final)) / \(Self.numberText(scheme.scale)) 分 · 绩点 \(String(format: "%.1f", AppModel.gradePoint(for: normalized))) · \(Self.creditsText(course.credits))")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                } else if let scheme = course.gradeScheme {
                    let filled = scheme.components.filter { scheme.scores[$0.id] != nil }.count
                    Text("已设成绩构成（已录 \(filled)/\(scheme.components.count) 项）· \(Self.creditsText(course.credits))")
                        .font(.system(size: 14, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                } else if let grade = course.grade {
                    Text("\(Self.numberText(grade)) 分 · 绩点 \(String(format: "%.1f", AppModel.gradePoint(for: grade))) · \(Self.creditsText(course.credits))")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                } else {
                    Text("还没录入 · \(Self.creditsText(course.credits))")
                        .font(.system(size: 14, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 0)
            Button(course.grade == nil ? "录入" : "修改") { showGradeEditor = true }
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(ink)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(Capsule(style: .continuous).fill(bar))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Theme.elevated)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.05), radius: 10, x: 0, y: 4)
    }

    static func numberText(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%g", value)
    }

    static func creditsText(_ credits: Double) -> String {
        credits > 0 ? "\(numberText(credits)) 学分" : "未填学分"
    }

    private func visualHero(course: Course, meeting: Meeting) -> some View {
        let bg = Theme.courseBackground(course.colorID, scheme: scheme)
        let ink = Theme.courseInk(course.colorID, scheme: scheme)
        return VStack(spacing: 0) {
            ZStack {
                LinearGradient(
                    colors: [bg, bg.opacity(0.5)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Circle()
                    .fill(Color.white.opacity(scheme == .dark ? 0.06 : 0.45))
                    .frame(width: 170, height: 170)
                    .offset(x: -115, y: -85)
                Circle()
                    .fill(Color.white.opacity(scheme == .dark ? 0.04 : 0.3))
                    .frame(width: 110, height: 110)
                    .offset(x: 135, y: 65)
                Image(systemName: "sparkles")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(ink.opacity(0.45))
                    .offset(x: -118, y: 42)
                Image(systemName: "star.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(ink.opacity(0.35))
                    .offset(x: 120, y: -54)
                Text(String(model.displayName(course).prefix(1)))
                    .font(.system(size: 116, weight: .heavy, design: .rounded))
                    .foregroundStyle(ink)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 176)
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            Text(model.displayName(course))
                .font(.system(size: 30, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.ink)
                .padding(.top, 16)
            HStack(spacing: 8) {
                sticker(text: course.kind.isEmpty ? "课程" : course.kind, bg: bg, ink: ink, rotation: -2)
                sticker(text: ScheduleCopy.weekList(course.weeks), bg: Theme.elevated, ink: Theme.ink, rotation: 1.5)
                sticker(text: subtitle(course: course, meeting: meeting), bg: Theme.elevated, ink: Theme.ink, rotation: -1)
            }
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func sticker(text: String, bg: Color, ink: Color, rotation: Double) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(ink)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule(style: .continuous).fill(bg))
            .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.08), radius: 6, x: 0, y: 3)
            .rotationEffect(.degrees(rotation))
    }

    private func subtitle(course: Course, meeting: Meeting) -> String {
        var parts = ["\(ScheduleCopy.weekdayName(meeting.weekday)) \(ScheduleCopy.periodSpan(meeting.startPeriod, meeting.endPeriod))"]
        if let clocks = ScheduleCopy.clocks(for: meeting, semester: model.document.semester) {
            parts.append(ScheduleCopy.timeRange(clocks.start, clocks.end))
        }
        return parts.joined(separator: " · ")
    }

    private func bigFact(course: Course) -> some View {
        guard let occ = nextOccurrence(course: course) else {
            return AnyView(EmptyView())
        }
        let cal = Calendar.current
        let dayWord = cal.isDateInToday(occ.start) ? "今天" : (cal.isDateInTomorrow(occ.start) ? "明天" : ScheduleCopy.weekdayName(occ.weekday))
        return AnyView(
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("下一次上课 · \(dayWord)")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                    Text(ScheduleCopy.hhmm(occ.start, calendar: cal))
                        .font(.system(size: 44, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.ink)
                    Text("\(ScheduleCopy.periodSpan(occ.startPeriod, occ.endPeriod)) · \(occ.location)")
                        .font(.system(size: 13.5, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
                progressRing()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        )
    }

    private func progressRing() -> some View {
        let total = max(model.document.semester.totalWeeks, 1)
        let raw = SemesterCalendar.weekIndex(for: Date(), semester: model.document.semester, calendar: Calendar.current) ?? model.weekIndex
        let current = min(max(raw, 1), total)
        return VStack(spacing: 4) {
            ZStack {
                Circle().stroke(Theme.line, lineWidth: 6)
                Circle()
                    .trim(from: 0, to: CGFloat(current) / CGFloat(total))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(current)")
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.ink)
                    Text("周")
                        .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                }
            }
            .frame(width: 56, height: 56)
            Text("学期进度")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func weekStrip(course: Course, focused: Meeting) -> some View {
        let bg = Theme.courseBackground(course.colorID, scheme: scheme)
        let ink = Theme.courseInk(course.colorID, scheme: scheme)
        return HStack(spacing: 7) {
            ForEach(1...7, id: \.self) { day in
                let dayMeeting = course.meetings.filter { $0.weekday == day }.sorted { $0.startPeriod < $1.startPeriod }.first
                let isActive = dayMeeting != nil
                let isFocused = dayMeeting?.id == focused.id
                Button {
                    if let dayMeeting {
                        focusedMeetingID = dayMeeting.id
                        Haptics.selection()
                    }
                } label: {
                    VStack(spacing: 2) {
                        Text(ScheduleCopy.weekdayShort(day))
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                        Text(dayMeeting.map { "\($0.startPeriod)–\($0.endPeriod)" } ?? "·")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(isActive ? ink : Theme.secondary.opacity(0.6))
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(isActive ? bg : Theme.elevated)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(isFocused ? ink : Color.clear, lineWidth: 2)
                    )
                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.05), radius: 8, x: 0, y: 4)
                }
                .buttonStyle(PressScaleStyle())
                .disabled(!isActive)
            }
        }
    }

    private func nextOccurrence(course: Course) -> Occurrence? {
        let now = Date()
        var best: Occurrence?
        for week in 1...model.document.semester.totalWeeks {
            for occ in model.occurrences(inWeek: week) where occ.courseID == course.id && occ.start > now {
                if best == nil || occ.start < best!.start {
                    best = occ
                }
            }
        }
        return best
    }

    private var hairline: some View {
        Rectangle().fill(Theme.line).frame(height: 0.5)
    }

    private func infoSticker(icon: String, label: String, primary: String, secondary: String, course: Course) -> some View {
        let bg = Theme.courseBackground(course.colorID, scheme: scheme)
        let ink = Theme.courseInk(course.colorID, scheme: scheme)
        return HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(ink)
                .frame(width: 46, height: 46)
                .background(Circle().fill(bg))
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.secondary)
                Text(primary)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink)
                if !secondary.isEmpty {
                    Text(secondary)
                        .font(.system(size: 12.5, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.elevated)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.06), radius: 14, x: 0, y: 6)
        .accessibilityElement(children: .combine)
    }

    private func scheduleCard(course: Course, focusedID: UUID) -> some View {
        let meetings = course.meetings.sorted {
            if $0.weekday != $1.weekday { return $0.weekday < $1.weekday }
            return $0.startPeriod < $1.startPeriod
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("课程安排")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text(ScheduleCopy.weekList(course.weeks))
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.secondary)
            }
            ForEach(Array(meetings.enumerated()), id: \.element.id) { index, meeting in
                if index > 0 {
                    hairline.padding(.leading, 48)
                }
                scheduleRow(meeting: meeting, focused: meeting.id == focusedID, course: course)
            }
            Text(model.document.semester.name)
                .font(.system(size: 11.5, design: .rounded))
                .foregroundStyle(Theme.secondary)
                .padding(.top, 4)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.elevated)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.06), radius: 14, x: 0, y: 6)
    }

    private func scheduleRow(meeting: Meeting, focused: Bool, course: Course) -> some View {
        let bg = Theme.courseBackground(course.colorID, scheme: scheme)
        let ink = Theme.courseInk(course.colorID, scheme: scheme)
        return HStack(spacing: 12) {
            Text(ScheduleCopy.weekdayShort(meeting.weekday))
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(ink)
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(bg)
                )
            VStack(alignment: .leading, spacing: 1) {
                if let clocks = ScheduleCopy.clocks(for: meeting, semester: model.document.semester) {
                    Text(ScheduleCopy.timeRange(clocks.start, clocks.end))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                }
                Text(ScheduleCopy.periodSpan(meeting.startPeriod, meeting.endPeriod))
                    .font(.system(size: 11.5, design: .rounded))
                    .foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
            if focused {
                Text("当前")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(bg))
            }
            let pText = parityText(meeting: meeting)
            if !pText.isEmpty {
                Text(pText)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.secondary)
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private func parityText(meeting: Meeting) -> String {
        switch model.document.weekRules.first(where: { $0.meetingID == meeting.id })?.parity {
        case .odd: return "单周"
        case .even: return "双周"
        default: return ""
        }
    }

    private func reminderCard(_ course: Course) -> some View {
        let lead = course.reminderLeadMinutes ?? model.document.semester.defaultReminderMinutes
        let enabled = lead > 0
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("上课提醒")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text(reminderCaption(enabled: enabled, lead: lead))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondary)
            }
            Spacer()
            Toggle("上课提醒", isOn: Binding(
                get: { enabled },
                set: { newValue in
                    Task { await model.setReminder(courseID: course.id, enabled: newValue) }
                }
            ))
            .labelsHidden()
            .tint(Theme.accent)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.elevated)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.06), radius: 14, x: 0, y: 6)
        .accessibilityElement(children: .combine)
    }

    private func reminderCaption(enabled: Bool, lead: Int) -> String {
        let base = enabled ? "提前 \(lead) 分钟" : "关闭"
        if model.notificationStatusText == "已拒绝" {
            return "\(base) · 系统通知已拒绝"
        }
        if model.notificationStatusText == "未请求" && enabled {
            return "\(base) · 开启时会向系统请求权限"
        }
        return base
    }
}

private struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(response: 0.32, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

private extension View {
    func staggerIn(index: Int, on: Bool) -> some View {
        opacity(on ? 1 : 0)
            .offset(y: on ? 0 : 16)
            .animation(.spring(response: 0.5, dampingFraction: 0.85).delay(Double(index) * 0.05), value: on)
    }
}

// MARK: - 自由设置某周某节不上

struct CourseCancelSessionsSheet: View {
    var courseID: UUID
    var initialMeetingID: UUID

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selectedMeetingID: UUID = UUID()
    @State private var initialized = false

    var body: some View {
        let course = model.course(courseID)
        let meetings = (course?.meetings ?? []).sorted {
            if $0.weekday != $1.weekday { return $0.weekday < $1.weekday }
            return $0.startPeriod < $1.startPeriod
        }
        let activeMeeting = meetings.first { $0.id == selectedMeetingID } ?? meetings.first
        let overrides = model.cancelledOverrides(for: courseID)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let course {
                        if meetings.count > 1 {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("选择哪一节课")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.secondary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(meetings) { m in
                                            let isSelected = activeMeeting?.id == m.id
                                            let count = overrides.filter { $0.meetingID == m.id }.count
                                            Button {
                                                selectedMeetingID = m.id
                                                Haptics.selection()
                                            } label: {
                                                Text(meetingLabel(m, count: count))
                                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                                    .foregroundStyle(isSelected ? Color.white : Theme.ink)
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 8)
                                                    .background(
                                                        Capsule(style: .continuous)
                                                            .fill(isSelected ? Theme.accent : Theme.elevated)
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        } else if let activeMeeting {
                            Text(meetingLabel(activeMeeting, count: 0))
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.ink)
                        }

                        if let activeMeeting {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("点击周次标记为「不上」，再点一次恢复上课")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.secondary)
                                let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
                                LazyVGrid(columns: columns, spacing: 8) {
                                    ForEach(course.weeks.sorted(), id: \.self) { week in
                                        let cancelled = model.isSessionCancelled(courseID: course.id, meetingID: activeMeeting.id, week: week)
                                        let dateHint = weekDateText(week: week, weekday: activeMeeting.weekday)
                                        Button {
                                            model.setSessionCancelled(courseID: course.id, meetingID: activeMeeting.id, week: week, cancelled: !cancelled)
                                            Haptics.selection()
                                        } label: {
                                            VStack(spacing: 3) {
                                                Text("第 \(week) 周")
                                                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                                Text(cancelled ? "不上 · \(dateHint)" : dateHint)
                                                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                            }
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .foregroundStyle(cancelled ? Color.red : Theme.ink)
                                            .background(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .fill(cancelled ? Color.red.opacity(0.12) : Theme.elevated)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .stroke(cancelled ? Color.red.opacity(0.6) : Color.clear, lineWidth: 1.2)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        if !overrides.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("已设为不上的课（\(overrides.count)）")
                                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.secondary)
                                    Spacer()
                                    Button("全部恢复") {
                                        for ov in overrides {
                                            model.setSessionCancelled(courseID: course.id, meetingID: ov.meetingID, week: ov.week, cancelled: false)
                                        }
                                        Haptics.selection()
                                    }
                                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                }
                                VStack(spacing: 0) {
                                    ForEach(Array(overrides.enumerated()), id: \.element.id) { idx, ov in
                                        if idx > 0 { Divider() }
                                        let m = meetings.first { $0.id == ov.meetingID }
                                        HStack {
                                            Text(overrideText(week: ov.week, meeting: m))
                                                .font(.system(size: 14, weight: .medium, design: .rounded))
                                                .foregroundStyle(Theme.ink)
                                            Spacer()
                                            Button("恢复") {
                                                model.setSessionCancelled(courseID: course.id, meetingID: ov.meetingID, week: ov.week, cancelled: false)
                                                Haptics.selection()
                                            }
                                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                                        }
                                        .padding(.vertical, 10)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                        }
                    } else {
                        Text("课程已不存在").foregroundStyle(Theme.secondary)
                    }
                }
                .padding(20)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("设置不上课节次")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                if !initialized {
                    initialized = true
                    selectedMeetingID = initialMeetingID
                }
            }
        }
    }

    private func meetingLabel(_ m: Meeting, count: Int) -> String {
        let day = ScheduleCopy.weekdayName(m.weekday)
        let span = ScheduleCopy.periodSpan(m.startPeriod, m.endPeriod)
        let time = ScheduleCopy.clocks(for: m, semester: model.document.semester).map { ScheduleCopy.timeRange($0.start, $0.end) } ?? ""
        let base = time.isEmpty ? "\(day) \(span)" : "\(day) \(time)"
        return count > 0 ? "\(base) (\(count))" : base
    }

    private func weekDateText(week: Int, weekday: Int) -> String {
        guard let date = SemesterCalendar.date(
            week: week,
            weekday: weekday,
            time: ClockTime(hour: 8, minute: 0),
            semester: model.document.semester,
            calendar: model.calendar
        ) else { return "" }
        let comps = model.calendar.dateComponents([.month, .day], from: date)
        guard let m = comps.month, let d = comps.day else { return "" }
        return "\(m)/\(d)"
    }

    private func overrideText(week: Int, meeting: Meeting?) -> String {
        guard let meeting else { return "第 \(week) 周" }
        let date = weekDateText(week: week, weekday: meeting.weekday)
        let datePart = date.isEmpty ? "" : "（\(date)）"
        return "第 \(week) 周\(datePart) · \(ScheduleCopy.weekdayName(meeting.weekday)) \(ScheduleCopy.periodSpan(meeting.startPeriod, meeting.endPeriod))"
    }
}

// MARK: - 成绩录入（ChatGPT 手机端风格聊天框 + 成绩构成栏 + 自动预测）

struct GradeEditorView: View {
    enum TargetPreset: String, CaseIterable, Identifiable {
        case pass, good80, excellent90, custom
        var id: String { rawValue }
    }

    var courseID: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var scheme = GradeScheme()
    @State private var scoreDrafts: [String: String] = [:]
    @State private var passingDraft: String = ""
    @State private var editingRules = false
    @State private var loaded = false

    @State private var chatInput = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickedImageData: Data?
    @State private var aiBusy = false
    @State private var aiFeedback: String?
    @State private var aiError: String?

    @State private var targetPreset: TargetPreset = .pass
    @State private var customTargetText: String = ""

    var body: some View {
        let course = model.course(courseID)
        let prediction = computedPrediction
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    chatComposerCard

                    if let aiFeedback {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Theme.accentInk)
                                .padding(.top, 2)
                            Text(aiFeedback)
                                .font(.system(size: 13.5, design: .rounded))
                                .foregroundStyle(Theme.ink)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

                    if let aiError {
                        Text(aiError)
                            .font(.system(size: 13, design: .rounded))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }

                    if !scheme.components.isEmpty {
                        componentsSection(prediction: prediction)
                        resultAndPredictionCard(prediction: prediction)
                    } else {
                        emptyRuleCard
                    }
                }
                .padding(16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(course.map { model.displayName($0) } ?? "成绩录入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                        .disabled(scheme.components.isEmpty)
                }
            }
            .onAppear {
                if !loaded {
                    loaded = true
                    if let existing = course?.gradeScheme {
                        scheme = existing
                        syncDraftsFromScheme()
                    }
                }
            }
            .onChange(of: pickerItem) { _, item in
                Task {
                    if let data = try? await item?.loadTransferable(type: Data.self) {
                        pickedImageData = GradeImagePrep.preparedJPEG(data) ?? data
                    }
                }
            }
        }
    }

    // MARK: ChatGPT 手机端风格聊天框

    private var chatComposerCard: some View {
        let canSend = !aiBusy && (!chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || pickedImageData != nil)
        return VStack(alignment: .leading, spacing: 10) {
            if let pickedImageData, let uiImage = UIImage(data: pickedImageData) {
                ZStack(alignment: .topTrailing) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Button {
                        self.pickedImageData = nil
                        self.pickerItem = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.white, Color.black.opacity(0.65))
                    }
                    .offset(x: 6, y: -6)
                }
                .padding(.horizontal, 6)
                .padding(.top, 4)
            }

            HStack(alignment: .bottom, spacing: 10) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 36, height: 36)
                        .background(Theme.background, in: Circle())
                }
                .accessibilityLabel("添加评分规则图片")

                TextField("输入或贴上评分规则，或点 + 传图…", text: $chatInput, axis: .vertical)
                    .font(.system(size: 15, design: .rounded))
                    .lineLimit(1...5)
                    .padding(.vertical, 7)

                Button {
                    runRecognition()
                } label: {
                    Group {
                        if aiBusy {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 36, height: 36)
                    .background(canSend ? Theme.accent : Theme.secondary.opacity(0.35), in: Circle())
                }
                .disabled(!canSend)
                .accessibilityLabel("发送识别成绩构成")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Theme.elevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(Theme.line, lineWidth: 1)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.18 : 0.06), radius: 12, x: 0, y: 4)
    }

    private var emptyRuleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("在上方聊天框发文字或评分说明截图（例如「平时 20%，期中 30%，期末 50%」），AI 会自动生成下方各成绩栏。")
                .font(.system(size: 14, design: .rounded))
                .foregroundStyle(Theme.secondary)
            Button {
                startManualTemplate()
            } label: {
                Label("手动创建成绩构成", systemImage: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accentInk)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: 识别出的课程成绩构成栏

    private func componentsSection(prediction: MissingScorePrediction) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("成绩构成")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                    Text("\(CourseDetailView.numberText(scheme.scale)) 分制 · 及格 \(CourseDetailView.numberText(scheme.effectivePassingScore)) 分")
                        .font(.system(size: 12.5, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer()
                Button(editingRules ? "完成" : "编辑规则") {
                    editingRules.toggle()
                    Haptics.selection()
                }
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.accentInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Theme.elevated, in: Capsule(style: .continuous))
            }

            if editingRules {
                ruleHeaderEditor
            }

            ForEach(Array(scheme.components.enumerated()), id: \.element.id) { index, component in
                componentCard(index: index, component: component, prediction: prediction)
            }

            if editingRules {
                Button {
                    addComponent()
                } label: {
                    Label("添加构成项", systemImage: "plus.circle.fill")
                        .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                if scheme.branches.count > 1 {
                    multiBranchEditor
                }
            }
        }
    }

    private var ruleHeaderEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("满分制", selection: $scheme.scale) {
                Text("100 分制").tag(100.0)
                Text("20 分制").tag(20.0)
            }
            .pickerStyle(.segmented)

            HStack {
                Text("及格总分")
                    .font(.system(size: 13.5, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                TextField(CourseDetailView.numberText(scheme.effectivePassingScore), text: $passingDraft)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onChange(of: passingDraft) { _, newValue in
                        if let v = Double(newValue.trimmingCharacters(in: .whitespaces)), v.isFinite, v > 0 {
                            scheme.passingScore = v
                        } else if newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                            scheme.passingScore = nil
                        }
                    }
                Text("/ \(CourseDetailView.numberText(scheme.scale))")
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
            }
        }
        .padding(14)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func componentCard(index: Int, component: GradeComponent, prediction: MissingScorePrediction) -> some View {
        let weightPercent = primaryWeightPercent(component.id)
        let minReq = scheme.minimums[component.id]
        let recordedScore = scheme.scores[component.id]

        return VStack(alignment: .leading, spacing: 10) {
            if editingRules {
                HStack(spacing: 8) {
                    TextField("分项名", text: nameBinding(index))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    if scheme.components.count > 1 {
                        Button(role: .destructive) {
                            deleteComponent(component.id)
                        } label: {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.red)
                                .padding(8)
                        }
                    }
                }
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Text("占比")
                        TextField("0", value: primaryWeightBinding(component.id), format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 48)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(Theme.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        Text("%")
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        Text("最低分")
                        TextField("可不填", value: minimumBinding(component.id), format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 58)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(Theme.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.secondary)
            } else {
                HStack(spacing: 8) {
                    Text(component.name)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                    if weightPercent > 0 {
                        Text("占 \(CourseDetailView.numberText(weightPercent))%")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.accentInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Theme.background, in: Capsule(style: .continuous))
                    }
                    if let minReq {
                        Text("最低 \(CourseDetailView.numberText(minReq))")
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.12), in: Capsule(style: .continuous))
                    }
                    Spacer()
                }
            }

            // 成绩输入行
            HStack(spacing: 8) {
                TextField("输入\(component.name)成绩（未考可留空）", text: scoreDraftBinding(component.id))
                    .keyboardType(.decimalPad)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                Text("/ \(CourseDetailView.numberText(scheme.scale))")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(Theme.secondary)
                if recordedScore != nil {
                    Button {
                        scoreDrafts[component.id] = ""
                        scheme.scores[component.id] = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.secondary.opacity(0.6))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // 栏内即时预测或最低分提醒
            if let recordedScore, let minReq, recordedScore + 1e-9 < minReq {
                Label("低于单项最低要求 \(CourseDetailView.numberText(minReq)) 分", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.orange)
            } else if recordedScore == nil {
                componentMissingHint(componentID: component.id, prediction: prediction)
            }
        }
        .padding(14)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func componentMissingHint(componentID: String, prediction: MissingScorePrediction) -> some View {
        switch prediction.status {
        case .required:
            if let needed = prediction.requiredPerComponent[componentID] {
                let rounded = ceil(needed * 100) / 100
                if prediction.missingComponentIDs.count == 1 {
                    Text("达到目标 \(CourseDetailView.numberText(prediction.targetScore)) 分最低需考 \(String(format: "%.2f", rounded)) 分")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.accentInk)
                } else {
                    let floorVal = ceil((prediction.floorPerComponent[componentID] ?? 0) * 100) / 100
                    Text("均衡目标需考 \(String(format: "%.2f", rounded)) 分（其余满分时底线 \(String(format: "%.2f", floorVal)) 分）")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.accentInk)
                }
            }
        case .alreadyReached:
            Text("当前已达标，本项 0 分也可达到目标")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.green)
        case .impossible:
            Text("按当前规则，剩余项全满分仍无法达到目标")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.red)
        case .allFilled, .invalidRule:
            EmptyView()
        }
    }

    private var multiBranchEditor: some View {
        DisclosureGroup("多套取高规则（\(scheme.branches.count) 条，默认收起）") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(scheme.branches.enumerated()), id: \.offset) { idx, branch in
                    HStack {
                        Text("方案 \(idx + 1)：\(branchSummary(branch))")
                            .font(.caption)
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        if scheme.branches.count > 1 {
                            Button("删", role: .destructive) {
                                scheme.branches.remove(at: idx)
                            }
                            .font(.caption)
                        }
                    }
                }
            }
            .padding(.top, 6)
        }
        .font(.system(size: 13, weight: .medium, design: .rounded))
        .padding(14)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: 结果计算与未填项最低分预测汇总卡

    private func resultAndPredictionCard(prediction: MissingScorePrediction) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let final = scheme.finalGrade, let normalized = scheme.normalizedFinal {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("总成绩")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.secondary)
                        Text("\(CourseDetailView.numberText(final)) / \(CourseDetailView.numberText(scheme.scale))")
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .foregroundStyle(Theme.ink)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("折合 \(CourseDetailView.numberText(normalized)) 分")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.ink)
                        Text("绩点 \(String(format: "%.1f", AppModel.gradePoint(for: normalized)))")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.accentInk)
                    }
                }
            } else {
                Text("目标预测")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink)

                HStack(spacing: 8) {
                    presetChip("及格(\(CourseDetailView.numberText(scheme.effectivePassingScore)))", preset: .pass)
                    presetChip("良好(\(CourseDetailView.numberText(scheme.scale * 0.8)))", preset: .good80)
                    presetChip("优秀(\(CourseDetailView.numberText(scheme.scale * 0.9)))", preset: .excellent90)
                    presetChip("自定义", preset: .custom)
                }

                if targetPreset == .custom {
                    HStack {
                        Text("目标总分")
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                        TextField("输入目标分", text: $customTargetText)
                            .keyboardType(.decimalPad)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                summaryPredictionBody(prediction: prediction)
            }

            ForEach(minimumWarnings, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func presetChip(_ title: String, preset: TargetPreset) -> some View {
        let active = targetPreset == preset
        return Button {
            targetPreset = preset
            Haptics.selection()
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(active ? Color.white : Theme.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule(style: .continuous).fill(active ? Theme.accent : Theme.background))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func summaryPredictionBody(prediction: MissingScorePrediction) -> some View {
        let targetText = CourseDetailView.numberText(prediction.targetScore)
        switch prediction.status {
        case .required:
            let names = prediction.missingComponentIDs.map { componentName($0) }
            if names.count == 1, let id = prediction.missingComponentIDs.first, let req = prediction.requiredPerComponent[id] {
                let score = ceil(req * 100) / 100
                Text("距离总分 \(targetText) 分，还差「\(names[0])」：最低需考 \(String(format: "%.2f", score)) / \(CourseDetailView.numberText(scheme.scale)) 分")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accentInk)
            } else {
                let pairs = prediction.missingComponentIDs.compactMap { id -> String? in
                    guard let req = prediction.requiredPerComponent[id] else { return nil }
                    return "\(componentName(id)) ≥ \(String(format: "%.2f", ceil(req * 100) / 100))"
                }
                Text("距离总分 \(targetText) 分，剩余 \(names.count) 项均衡最低需考：\(pairs.joined(separator: "，"))")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accentInk)
            }
        case .alreadyReached:
            Text("按已填成绩，剩余未填项考 0 分也能达到目标 \(targetText) 分")
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.green)
        case .impossible:
            Text("剩余未填项即使全部考满分，也无法达到目标 \(targetText) 分")
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.red)
        case .invalidRule:
            Text("各构成项的占比合计需等于 100% 才能计算总分与预测，请点「编辑规则」检查。")
                .font(.system(size: 13, design: .rounded))
                .foregroundStyle(.orange)
        case .allFilled:
            EmptyView()
        }
    }

    // MARK: 计算与动作

    private var activeTargetScore: Double {
        switch targetPreset {
        case .pass: return scheme.effectivePassingScore
        case .good80: return scheme.scale * 0.8
        case .excellent90: return scheme.scale * 0.9
        case .custom:
            if let v = Double(customTargetText.trimmingCharacters(in: .whitespaces)), v.isFinite {
                return min(max(v, 0), scheme.scale)
            }
            return scheme.effectivePassingScore
        }
    }

    private var computedPrediction: MissingScorePrediction {
        FinalScorePrediction.predictMissing(scheme: scheme, targetScore: activeTargetScore)
    }

    private func runRecognition() {
        let userText = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let imageData = pickedImageData
        guard !userText.isEmpty || imageData != nil else { return }
        guard let key = GradeAIKeyStore.load(), !key.isEmpty else {
            aiError = "AI 识别服务尚未配置可用密钥，请先检查 API 配置。"
            return
        }
        aiBusy = true
        aiError = nil
        aiFeedback = nil
        Task {
            do {
                let recognized = try await GradeRuleRecognizer.recognize(
                    userText: userText.isEmpty ? nil : userText,
                    jpegData: imageData,
                    existingScheme: scheme.components.isEmpty ? nil : scheme,
                    apiKey: key
                )
                scheme = recognized
                syncDraftsFromScheme()
                chatInput = ""
                pickedImageData = nil
                pickerItem = nil
                let summary = recognized.ruleSummary ?? branchSummary(recognized.branches.first ?? [])
                aiFeedback = "已生成 \(recognized.components.count) 项成绩构成（\(CourseDetailView.numberText(recognized.scale)) 分制）：\(summary)"
                Haptics.success()
            } catch {
                aiError = (error as? LocalizedError)?.errorDescription ?? "未能识别出成绩构成，请换一种说法或更清晰的图片再试。"
                Haptics.warning()
            }
            aiBusy = false
        }
    }

    private func startManualTemplate() {
        let project = GradeComponent(name: "项目")
        let midterm = GradeComponent(name: "期中")
        let exam = GradeComponent(name: "期末")
        scheme = GradeScheme(
            scale: 100,
            components: [project, midterm, exam],
            scores: [:],
            branches: [[
                GradeTerm(componentID: project.id, weight: 0.2),
                GradeTerm(componentID: midterm.id, weight: 0.3),
                GradeTerm(componentID: exam.id, weight: 0.5)
            ]]
        )
        syncDraftsFromScheme()
        editingRules = true
    }

    private func syncDraftsFromScheme() {
        var next: [String: String] = [:]
        for comp in scheme.components {
            if let score = scheme.scores[comp.id] {
                next[comp.id] = CourseDetailView.numberText(score)
            }
        }
        scoreDrafts = next
        passingDraft = scheme.passingScore.map { CourseDetailView.numberText($0) } ?? ""
    }

    private func scoreDraftBinding(_ id: String) -> Binding<String> {
        Binding(
            get: { scoreDrafts[id] ?? "" },
            set: { raw in
                scoreDrafts[id] = raw
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    scheme.scores[id] = nil
                } else if let v = Double(trimmed), v.isFinite {
                    scheme.scores[id] = min(max(v, 0), scheme.scale)
                }
            }
        )
    }

    private func primaryWeightPercent(_ componentID: String) -> Double {
        (scheme.branches.first?.first { $0.componentID == componentID }?.weight ?? 0) * 100
    }

    private func primaryWeightBinding(_ componentID: String) -> Binding<Double> {
        Binding(
            get: { primaryWeightPercent(componentID) },
            set: { newValue in
                if scheme.branches.isEmpty { scheme.branches = [[]] }
                if let index = scheme.branches[0].firstIndex(where: { $0.componentID == componentID }) {
                    scheme.branches[0][index].weight = newValue / 100
                } else {
                    scheme.branches[0].append(GradeTerm(componentID: componentID, weight: newValue / 100))
                }
            }
        )
    }

    private func minimumBinding(_ componentID: String) -> Binding<Double?> {
        Binding(
            get: { scheme.minimums[componentID] },
            set: { scheme.minimums[componentID] = $0 }
        )
    }

    private func nameBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { scheme.components[index].name },
            set: { scheme.components[index].name = $0 }
        )
    }

    private func addComponent() {
        let component = GradeComponent(name: "构成项\(scheme.components.count + 1)")
        scheme.components.append(component)
        if scheme.branches.isEmpty { scheme.branches = [[]] }
        scheme.branches[0].append(GradeTerm(componentID: component.id, weight: 0))
    }

    private func deleteComponent(_ id: String) {
        scheme.components.removeAll { $0.id == id }
        scheme.scores[id] = nil
        scoreDrafts[id] = nil
        scheme.minimums[id] = nil
        for index in scheme.branches.indices {
            scheme.branches[index].removeAll { $0.componentID == id }
        }
    }

    private func componentName(_ id: String) -> String {
        scheme.components.first { $0.id == id }?.name ?? "分项"
    }

    private func branchSummary(_ branch: [GradeTerm]) -> String {
        let parts = branch
            .filter { $0.weight > 0 }
            .sorted { $0.weight > $1.weight }
            .map { "\(CourseDetailView.numberText($0.weight * 100))% \(componentName($0.componentID))" }
        return parts.isEmpty ? "未设占比" : parts.joined(separator: " + ")
    }

    private var minimumWarnings: [String] {
        scheme.components.compactMap { component in
            guard let min = scheme.minimums[component.id],
                  let score = scheme.scores[component.id],
                  score + 1e-9 < min else { return nil }
            return "\(component.name) 只有 \(CourseDetailView.numberText(score)) 分，低于最低要求 \(CourseDetailView.numberText(min)) 分"
        }
    }

    private func save() {
        var cleaned = scheme
        cleaned.components = cleaned.components.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let validIDs = Set(cleaned.components.map(\.id))
        cleaned.scores = cleaned.scores.filter { validIDs.contains($0.key) }
        for key in Array(cleaned.scores.keys) {
            cleaned.scores[key] = min(max(cleaned.scores[key] ?? 0, 0), cleaned.scale)
        }
        cleaned.minimums = cleaned.minimums.filter { validIDs.contains($0.key) }
        for index in cleaned.branches.indices {
            cleaned.branches[index] = cleaned.branches[index].filter { validIDs.contains($0.componentID) }
        }
        cleaned.branches = cleaned.branches.filter { !$0.isEmpty }
        model.setCourseGradeScheme(courseID, scheme: cleaned)
        Haptics.success()
        dismiss()
    }
}


// MARK: - 记分规则 AI 识别（Gemini 视觉/多模态；密钥内置在构建里，界面不暴露）

enum GradeAIKeyStore {
    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.classday.app",
         kSecAttrAccount as String: "gemini-grade-key"]
    }

    /// 构建内置密钥（Info.plist: ClassdayGradeAIKey）。界面不暴露，用户无需填写。
    private static var bundled: String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "ClassdayGradeAIKey") as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data,
           let text = String(data: data, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        return bundled
    }

    static func save(_ value: String) {
        SecItemDelete(baseQuery as CFDictionary)
        var attributes = baseQuery
        attributes[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(attributes as CFDictionary, nil)
    }
}

enum GradeImagePrep {
    /// 识别前把图片压到长边 1568 以内并转 JPEG，控制上传体积。
    static func preparedJPEG(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 1568
        let longest = max(image.size.width, image.size.height)
        guard longest > maxSide else { return image.jpegData(compressionQuality: 0.85) }
        let ratio = maxSide / longest
        let newSize = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let resized = UIGraphicsImageRenderer(size: newSize).image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
        return resized.jpegData(compressionQuality: 0.85)
    }
}

enum GradeRuleRecognizer {
    enum Failure: LocalizedError {
        case unparsable

        var errorDescription: String? {
            switch self {
            case .unparsable:
                return "没能从输入里读出成绩构成，换更清晰的描述或截图再试。"
            }
        }
    }

    static func recognize(userText: String?, jpegData: Data?, existingScheme: GradeScheme?, apiKey: String) async throws -> GradeScheme {
        var existingDesc = ""
        if let existingScheme, !existingScheme.components.isEmpty {
            let comps = existingScheme.components.map { comp in
                let w = existingScheme.branches.first?.first { $0.componentID == comp.id }?.weight ?? 0
                return "\(comp.name)(\(Int((w * 100).rounded()))%)"
            }.joined(separator: "、")
            existingDesc = "\n当前已有构成（如用户在修改或补充，请在此基础上更新）：满分 \(CourseDetailView.numberText(existingScheme.scale))，构成：\(comps)"
        }
        let prompt = """
        你是课程成绩构成规则识别器。根据用户发送的文字描述和/或评分规则截图，提取该课程的成绩构成与计算规则，只输出一个 JSON 对象，不要输出任何其他文字。格式：
        {"scale": 满分数字, "passingScore": 及格总分数字, "summary": "一句话中文构成说明", "components": ["分项名", ...], "minimums": {"分项名": 单项最低分}, "branches": [[{"component": "分项名", "weight": 小数权重}, ...]]}
        规则：
        - scale 是总成绩满分：20 分制填 20，百分制填 100（默认 100）。
        - passingScore 是总分及格线（100 分制常为 60，20 分制常为 10，未提及时可省略）。
        - components 是各成绩构成项名称（如 期中、期末、项目、平时），简洁明确。
        - minimums 仅在规则明确要求某项最低分时填写，否则 {}。
        - branches 是计算公式：常规加权平均只有一条；若存在 max、取最高、补考替代等结构，每种算法一条。
        - weight 用 0 到 1 的小数（如 30% 写 0.3），同一条内权重之和应为 1。
        """ + existingDesc
        let text = try await GeminiClient.recognizeMultimodal(text: userText, jpegData: jpegData, prompt: prompt, apiKey: apiKey)
        guard let result = AIRecognition.parse(text, source: .grade),
              case .grade(var scheme) = result.payload else { throw Failure.unparsable }
        if let existingScheme {
            let oldByName = Dictionary(
                existingScheme.components.map { ($0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), $0.id) },
                uniquingKeysWith: { first, _ in first }
            )
            for comp in scheme.components {
                let keyName = comp.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if let oldID = oldByName[keyName], let score = existingScheme.scores[oldID] {
                    scheme.scores[comp.id] = min(max(score, 0), scheme.scale)
                }
            }
        }
        return scheme
    }
}
