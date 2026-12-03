import SwiftUI

// The ease out of the Analytics motion.
private let easeOut = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.2, y: 0.7), endControlPoint: UnitPoint(x: 0.2, y: 1))

private func fade(_ duration: TimeInterval, reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .timingCurve(easeOut, duration: duration)
}

// The total of a week, or of the day the user taps. Swipe for the 3 weeks before.
struct AnalyticsView: View {
    @Environment(ZoneStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // The shown week. 3 is the newest.
    @State private var week: Int? = 3
    // The start of the picked day.
    @State private var picked: Date?
    // Each touch starts the wait before a picked day goes back to its week.
    @State private var touches = 0

    var body: some View {
        VStack(spacing: 0) {
            ZoneTitle("Analytics")
            // Update every minute, so the current session counts as it runs.
            TimelineView(.periodic(from: .now, by: 60)) { context in
                page(ZoneStats(sessions: store.sessions(at: context.date), now: context.date))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.zoneBackground)
        .simultaneousGesture(TapGesture().onEnded { touches += 1 })
        // Opening the tab or the app always shows the newest week.
        .onAppear(perform: reset)
        .onChange(of: scenePhase) {
            if scenePhase == .active { reset() }
        }
        .onChange(of: week) { picked = nil }
        .onChange(of: picked) { touches += 1 }
        .task(id: touches) {
            guard picked != nil, (try? await Task.sleep(for: .seconds(2.8))) != nil else { return }
            picked = nil
        }
    }

    private func page(_ stats: ZoneStats) -> some View {
        let days = stats.lastDays(28)
        let weeks = stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<$0 + 7]) }
        // The same scale on every week, so weeks compare.
        let top = max(3600, days.map(\.time).max() ?? 0) * 1.1
        let index = week ?? 3
        let shown = weeks[index]
        let day = shown.first { $0.day == picked }
        return VStack(spacing: 0) {
            RiseText(zoneTimeText(day?.time ?? shown.reduce(0) { $0 + $1.time }))
                .font(.zone(size: 44, weight: .semibold))
                .tracking(-1)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 16)
                .padding(.horizontal, 24)
            HStack {
                RiseText(day.map { dayName($0.day) } ?? weekName(shown, newest: index == 3))
                    .foregroundStyle(Color.zoneMute)
                Spacer()
                Button("Show week") { picked = nil }
                    .buttonStyle(.plain)
                    .frame(maxHeight: .infinity)
                    .padding(.leading, 16)
                    .contentShape(.rect)
                    .opacity(picked == nil ? 0 : 1)
                    .allowsHitTesting(picked != nil)
                    .accessibilityHidden(picked == nil)
                    .animation(fade(0.22, reduceMotion: reduceMotion), value: picked)
            }
            .font(.zone(size: 17, weight: .semibold))
            .frame(height: 44)
            .padding(.top, 4)
            .padding(.horizontal, 24)
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(weeks.indices, id: \.self) { number in
                        WeekChart(days: weeks[number], top: top, picked: $picked)
                            .padding(.horizontal, 24)
                            .containerRelativeFrame(.horizontal)
                            .id(number)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $week)
            .defaultScrollAnchor(.trailing)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { touches += 1 }
            }
            .padding(.top, 16)
            // The page dots. VoiceOver pages with a three finger swipe.
            HStack(spacing: 8) {
                ForEach(weeks.indices, id: \.self) { dot in
                    Circle()
                        .fill(dot == index ? Color.zoneMute : Color.zoneTrack)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 28)
            .accessibilityHidden(true)
        }
    }

    private func reset() {
        week = 3
        picked = nil
    }

    // "Last 7 days", "30 Oct to 5 Nov" or "6 to 12 Nov".
    private func weekName(_ days: [(day: Date, time: TimeInterval)], newest: Bool) -> String {
        guard !newest, let first = days.first?.day, let last = days.last?.day else { return "Last 7 days" }
        let start = Calendar.current.isDate(first, equalTo: last, toGranularity: .month)
            ? first.formatted(.dateTime.day())
            : dayMonth(first)
        return "\(start) to \(dayMonth(last))"
    }
}

// "Today" or "Wed 18 Nov".
private func dayName(_ day: Date) -> String {
    Calendar.current.isDateInToday(day) ? "Today" : "\(day.formatted(.dateTime.weekday(.abbreviated))) \(dayMonth(day))"
}

private func dayMonth(_ day: Date) -> String {
    "\(day.formatted(.dateTime.day())) \(day.formatted(.dateTime.month(.abbreviated)))"
}

// New text fades in and rises 6 pt. The same text does not move.
private struct RiseText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .keyframeAnimator(initialValue: 1.0, trigger: text) { content, shown in
                content
                    .opacity(shown)
                    .offset(y: (1 - shown) * 6)
            } keyframes: { _ in
                // With reduced motion the text stays in place.
                MoveKeyframe(reduceMotion ? 1.0 : 0.0)
                LinearKeyframe(1.0, duration: 0.26, timingCurve: easeOut)
            }
    }
}

// Seven bars with a line at each whole hour. Tap a day to pick it. Tap empty space for the week.
private struct WeekChart: View {
    let days: [(day: Date, time: TimeInterval)]
    // The time at the top of the chart.
    let top: TimeInterval
    @Binding var picked: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The height of the weekday letters under the bars.
    private let axis: CGFloat = 26

    var body: some View {
        GeometryReader { geo in
            let plot = max(0, geo.size.height - axis)
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { picked = nil }
                ForEach(lines, id: \.self) { hours in
                    let y = plot * (1 - hours * 3600 / top)
                    Rectangle()
                        .fill(Color.zoneTrack)
                        .frame(height: 1)
                        .overlay(alignment: .bottomTrailing) {
                            if hours > 0 {
                                Text("\(Int(hours))h")
                                    .font(.zone(size: 12))
                                    .foregroundStyle(Color.zoneMute)
                                    .padding(.bottom, 2)
                            }
                        }
                        .offset(y: y)
                }
                .accessibilityHidden(true)
                HStack(spacing: 10) {
                    ForEach(days, id: \.day) { item in
                        column(item, plot: plot)
                    }
                }
                .padding(.trailing, 32)
            }
        }
        .animation(fade(0.25, reduceMotion: reduceMotion), value: picked)
    }

    // The whole hours with a line: about 4 at most, 0 included.
    private var lines: [Double] {
        let step = max(1, (top / 3600 / 4).rounded(.up))
        return Array(stride(from: 0, through: top / 3600, by: step))
    }

    // The bar and its weekday letter. The whole column is the tap target.
    private func column(_ item: (day: Date, time: TimeInterval), plot: CGFloat) -> some View {
        let isPicked = picked == item.day
        return Button {
            picked = isPicked ? nil : item.day
        } label: {
            VStack(spacing: 0) {
                UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 1, bottomTrailingRadius: 1, topTrailingRadius: 5)
                    .fill(Color.zoneBone)
                    .frame(height: plot * item.time / top)
                    .frame(maxHeight: plot, alignment: .bottom)
                    .opacity(picked == nil || isPicked ? 1 : 0.35)
                Text(item.day, format: .dateTime.weekday(.narrow))
                    .font(.zone(size: 13, weight: isPicked ? .semibold : .regular))
                    .foregroundStyle(isPicked ? Color.zoneInk : Color.zoneMute)
                    .frame(maxWidth: .infinity, minHeight: axis, alignment: .bottom)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(dayName(item.day)), time in the Zone")
        .accessibilityValue(zoneTimeText(item.time))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}
