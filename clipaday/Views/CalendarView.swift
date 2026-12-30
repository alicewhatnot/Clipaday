import ClipCore
import StoreKit
import SwiftData
import SwiftUI

/// A month at a time, one cell per day, with a thumbnail wherever there's a clip.
struct CalendarView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.requestReview) private var requestReview
    @AppStorage(AppSettings.dayStartMinutes) private var dayStartMinutes = 0
    @AppStorage(AppSettings.showButtonLabels) private var showButtonLabels = true
    /// Today's clip, once the user has confirmed replacing it from the bottom button.
    @State private var replacingToday: Entry?
    @State private var isConfirmingReplaceToday = false
    /// Fades out filled days so the ones still missing a clip stand out.
    @State private var isShowingIncompleteOnly = false
    @Query private var entries: [Entry]
    @State private var today = DayKey.today
    @State private var month = CalendarMonth(containing: DayKey.today)
    @State private var isShowingSettings = false
    @State private var isShowingCamera = false
    @State private var isShowingExport = false
    @State private var isShowingImport = false
    /// The day open in the sheet.
    @State private var openDay: DayKey?
    /// Which way the grid slides when the month changes.
    @State private var isMovingForward = true
    /// Keeps a swipe across the grid, or a touch that stops a month sliding in, from
    /// opening the day under the finger.
    @State private var tapIntent = TapIntent()
    /// Clips as a gallery of squares instead of the calendar. Remembered.
    @AppStorage(AppSettings.showsGallery) private var isShowingGallery = false
    private let router = AppRouter.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    var body: some View {
        NavigationStack {
            // A fixed page, not a scroll view. The grid is sized to fit both the width and
            // the height, so a six-week month always fits: the full width on an iPhone,
            // centred on an iPad.
            GeometryReader { geometry in
                // At accessibility text sizes a month can't fit one screen, so the page
                // scrolls and the calendar takes the full width. Otherwise unchanged.
                let scrolls = dynamicTypeSize.isAccessibilitySize && !isShowingGallery
                let width = scrolls ? min(geometry.size.width, 700) : calendarWidth(fitting: geometry.size)
                ScrollsWhen(scrolls) {
                VStack(spacing: 12) {
                    // The month wheel with the view toggle beside it. The wheel fades out
                    // before the button, so they never overlap.
                    HStack(spacing: 8) {
                        recentMonths
                        Button(
                            isShowingGallery ? "Show Calendar" : "Show Gallery",
                            systemImage: isShowingGallery ? "calendar" : "square.grid.2x2"
                        ) {
                            withAnimation(.snappy) { isShowingGallery.toggle() }
                        }
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                        .contentTransition(.symbolEffect(.replace))
                        .sensoryFeedback(.selection, trigger: isShowingGallery)
                    }
                    .frame(width: isShowingGallery ? nil : width)

                    if isShowingGallery {
                        GalleryGrid(entriesByDay: entriesByDay, today: today, month: $month) { openDay = $0 }
                    } else {
                        calendar(width: width)
                            .frame(width: width)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: scrolls ? nil : .infinity, alignment: .top)
                }
            }
            .padding()
            .clipped()
            .background(theme.canvas.ignoresSafeArea())
            // No title: the calendar speaks for itself.
            .toolbarTitleDisplayMode(.inline)
            // A sheet, like Settings: slide down to close, so sideways swipes are only
            // ever for moving between days.
            .sheet(item: $openDay) { day in
                NavigationStack {
                    // The calendar follows along, so closing shows the month of the last day seen.
                    DayPager(day: day) { month = CalendarMonth(containing: $0) }
                        .background(theme.canvas.ignoresSafeArea())
                }
            }
            .toolbar {
                // Words next to the icons by default: the two are easy to mix up as symbols.
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { isShowingImport = true } label: {
                        ToolbarLabel("Import", systemImage: "square.and.arrow.down", showsTitle: showButtonLabels)
                    }
                    Button { isShowingExport = true } label: {
                        ToolbarLabel("Export", systemImage: "film.stack", showsTitle: showButtonLabels)
                    }
                    .disabled(entries.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // Re-read every minute so the hint appears and goes at the right moment,
                // and the button follows the day start without reopening the app.
                TimelineView(.everyMinute) { context in
                    todayButton(at: context.date)
                }
            }
            .alert(
                "Replace Today's Clip?",
                isPresented: $isConfirmingReplaceToday,
                presenting: entriesByDay[today]
            ) { entry in
                Button("Take New Photo or Video") {
                    replacingToday = entry
                    isShowingCamera = true
                }
                Button("Cancel", role: .cancel) {}
            } message: { entry in
                Text("The current clip will be removed once the new one is saved. \(DayView.copyNote(for: entry))")
            }
            .sheet(isPresented: $isShowingSettings) { SettingsView() }
            .sheet(isPresented: $isShowingExport) { ExportView() }
            .sheet(isPresented: $isShowingImport) { ImportView() }
            .fullScreenCover(isPresented: $isShowingCamera, onDismiss: { replacingToday = nil }) {
                CameraScreen(replacing: replacingToday)
            }
            #if DEBUG
            // Testing aid: `simctl launch <device> <bundle id> -openDay 2027-01-01` opens that day.
            .onAppear {
                guard DebugLaunch.once("calendar") else { return }
                if let key = UserDefaults.standard.string(forKey: "openDay"), let day = DayKey(key), openDay == nil {
                    month = CalendarMonth(containing: day)
                    openDay = day
                }
                // `-openExport YES` opens the export screen.
                if UserDefaults.standard.bool(forKey: "openExport") { isShowingExport = true }
                // `-openImport YES` opens the import screen.
                if UserDefaults.standard.bool(forKey: "openImport") { isShowingImport = true }
                // `-openSettings YES` opens Settings (`-settingsAtBottom YES` scrolls to its end).
                if UserDefaults.standard.bool(forKey: "openSettings") { isShowingSettings = true }
                // `-openMonth 2026-10` shows that month, in the calendar or the gallery.
                // After a moment, so the gallery has laid out and scrolls to it like a pick on the wheel.
                if let key = UserDefaults.standard.string(forKey: "openMonth"), let day = DayKey(key + "-01") {
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        month = CalendarMonth(containing: day)
                    }
                }
                // `-openCamera YES` opens the camera (with `-cameraStandIn`, for screenshots).
                if UserDefaults.standard.bool(forKey: "openCamera") { isShowingCamera = true }
            }
            #endif
            .onChange(of: scenePhase) { _, phase in
                // The day may have changed while the app was in the background.
                if phase == .active { today = DayKey.today }
            }
            .onChange(of: dayStartMinutes) { today = DayKey.today }
            // Back on the calendar with nothing else open, such as just after adding a
            // clip: a quiet moment to ask for a rating once 30 clips and an export are
            // reached. Asked once per version, so closing other pages doesn't repeat it.
            .onChange(of: isShowingAnything) { _, isShowing in
                guard !isShowing else { return }
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    guard !isShowingAnything else { return }
                    ReviewPrompt.askIfDue(clipCount: entriesByDay.count, using: requestReview)
                }
            }
            // A tapped reminder, possibly one that launched the app.
            .onChange(of: router.isCameraRequested, initial: true) { _, isRequested in
                if isRequested { openCameraFromReminder() }
            }
        }
    }

    /// Adds today's clip, or replaces it once there is one. After midnight but before
    /// the day start, a line says which day the clip will go on.
    private func todayButton(at now: Date) -> some View {
        let day = DayKey(date: now, timeZone: .current, dayStartsAt: dayStartMinutes)
        let entry = entriesByDay[day]
        return VStack(spacing: 8) {
            if day != DayKey(date: now, timeZone: .current) {
                let dayName = day.startDate(in: .current).formatted(.dateTime.weekday(.wide).day().month(.wide))
                let dayStart = Calendar.current.date(bySettingHour: dayStartMinutes / 60, minute: dayStartMinutes % 60, second: 0, of: now) ?? now
                let startText = dayStart.formatted(date: .omitted, time: .shortened)
                Text(entry == nil
                    ? "Your new day starts at \(startText), so this will be saved to \(dayName)."
                    : "Your new day starts at \(startText), so this will replace \(dayName)'s clip.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button {
                if entry == nil {
                    isShowingCamera = true
                } else {
                    isConfirmingReplaceToday = true
                }
            } label: {
                Label(
                    entry == nil ? "Add Today's Clip" : "Replace Today's Clip",
                    systemImage: entry == nil ? "camera.fill" : "arrow.triangle.2.circlepath.camera.fill"
                )
                .labelStyle(.titleAndIcon)
            }
            .buttonStyle(EdgeButtonStyle(tint: theme.accentColor))
            // Large, but not so large that it hides most of the calendar.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, EdgeButtonStyle.sideMargin)
        // The same gap below as at the sides, so the button sits evenly in the display's
        // rounded corner. That's lower than the safe area, which keeps clear of the home
        // indicator, so the difference is taken back.
        .padding(.bottom, EdgeButtonStyle.margin - Self.bottomSafeArea)
        .frame(maxWidth: .infinity)
        // No bar behind it: the page doesn't scroll, so nothing passes underneath.
        .onChange(of: day) { _, newDay in today = newDay }
    }

    /// The window's bottom safe area: the home indicator's strip, or nothing on a phone
    /// with a home button.
    private static var bottomSafeArea: CGFloat {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return (windows.first(where: \.isKeyWindow) ?? windows.first)?.safeAreaInsets.bottom ?? 0
    }

    /// Closes anything open, then shows the camera for today. If today already has a
    /// clip (added on another device since the reminder was scheduled), opens the day
    /// instead, so nothing is replaced without asking.
    private func openCameraFromReminder() {
        router.isCameraRequested = false
        today = DayKey.today
        guard !isShowingCamera else { return }
        let wasShowingSheet = openDay != nil || isShowingSettings || isShowingExport || isShowingImport
        openDay = nil
        isShowingSettings = false
        isShowingExport = false
        isShowingImport = false
        Task {
            // A full-screen cover can't appear while a sheet is still closing.
            if wasShowingSheet { try? await Task.sleep(for: .milliseconds(600)) }
            if entriesByDay[today] == nil {
                isShowingCamera = true
            } else {
                month = CalendarMonth(containing: today)
                openDay = today
            }
        }
    }

    private func calendar(width: CGFloat) -> some View {
        VStack(spacing: 12) {
            monthHeader
            weekdayHeader
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(0..<month.leadingBlanks(firstWeekday: Calendar.current.firstWeekday), id: \.self) { _ in
                    Color.clear.aspectRatio(1, contentMode: .fit)
                }
                ForEach(month.days, id: \.self) { day in
                    dayCell(day)
                }
            }
            .id(month)
            // With Reduce Motion on, the new month fades in rather than sliding.
            .transition(reduceMotion ? .opacity : .push(from: isMovingForward ? .trailing : .leading))
            // Swiping the grid changes month. Only the grid: on the whole page it also
            // caught flicks of the month strip, cutting them short after one month.
            .contentShape(.rect)
            // Simultaneous so taps on days still work. It starts at touch-down to see
            // whether the finger moves, which cancels the day's tap (the grid isn't a
            // scroll view, which would do that itself); only a long sideways drag turns
            // the month.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        tapIntent.touch(
                            startX: value.startLocation.x, startY: value.startLocation.y,
                            dx: value.translation.width, dy: value.translation.height
                        )
                    }
                    .onEnded { value in
                        tapIntent.touchEnded()
                        let dx = value.translation.width
                        guard abs(dx) > 60, abs(dx) > abs(value.translation.height) * 1.5 else { return }
                        showMonth(byAdding: dx < 0 ? 1 : -1)
                    }
            )

            calendarOptions

            ProgressPanel(today: today, filledDays: entriesByDay.keys)
                .padding(.top, 8)
        }
        // Here rather than on the grid, which is a new view for each month.
        .onChange(of: month) { tapIntent.pageChanged() }
    }


    /// The widest the calendar can be while a six-week month, its headers and the options
    /// row still fit in `size`. Cells are square, so the grid's height follows its width.
    private func calendarWidth(fitting size: CGSize) -> CGFloat {
        let spacing: CGFloat = 6
        // Month tiles, month and weekday headers, the options row and the gaps between them.
        let chrome: CGFloat = 150 + MonthStrip.height + 12 + ProgressPanel.height + 20
        let cellForHeight = (size.height - chrome - spacing * 5) / 6
        let widthForHeight = cellForHeight * 7 + spacing * 6
        return max(280, min(size.width, widthForHeight))
    }

    private var isShowingAnything: Bool {
        isShowingCamera || isShowingExport || isShowingImport || isShowingSettings || openDay != nil
    }

    private var entriesByDay: [DayKey: Entry] {
        entries.onePerDay()
    }

    private var monthHeader: some View {
        HStack {
            Button("Previous Month", systemImage: "chevron.left") { showMonth(byAdding: -1) }
                .labelStyle(.iconOnly)
            Spacer()
            Text(month.firstDay.startDate(in: .current), format: .dateTime.month(.wide).year())
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Next Month", systemImage: "chevron.right") { showMonth(byAdding: 1) }
                .labelStyle(.iconOnly)
                .disabled(!canShowNextMonth)
        }
        .font(.title3)
    }

    /// No browsing into months that haven't started.
    private var canShowNextMonth: Bool {
        month.firstDay < CalendarMonth(containing: today).firstDay
    }

    private func showMonth(byAdding offset: Int) {
        if offset > 0, !canShowNextMonth { return }
        isMovingForward = offset > 0
        withAnimation(.snappy) {
            month = month.adding(months: offset)
        }
    }

    private var calendarOptions: some View {
        VStack(spacing: 6) {
            HStack {
                Toggle(isOn: $isShowingIncompleteOnly.animation(.snappy)) {
                    Label("Incomplete Days", systemImage: "calendar.badge.exclamationmark")
                }
                .toggleStyle(.button)
                Spacer()
                Button("Today", systemImage: "calendar") { showCurrentMonth() }
                    .disabled(month == CalendarMonth(containing: today))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if isShowingIncompleteOnly {
                Text(incompleteSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Days in the shown month that have happened but have no clip.
    private var incompleteDays: [DayKey] {
        month.days.filter { $0 <= today && entriesByDay[$0] == nil }
    }

    private var incompleteSummary: String {
        switch incompleteDays.count {
        case 0: String(localized: "Every day this month so far has a clip.")
        case 1: String(localized: "1 day this month has no clip.")
        default: String(localized: "\(incompleteDays.count) days this month have no clip.")
        }
    }

    private func showCurrentMonth() {
        let current = CalendarMonth(containing: today)
        guard month != current else { return }
        isMovingForward = month.firstDay < current.firstDay
        withAnimation(.snappy) { month = current }
    }

    /// A strip of months to slide through, with the shown month centred. At least five
    /// years back, or to the oldest clip if that's further.
    private var recentMonths: some View {
        let current = CalendarMonth(containing: today)
        let oldestClip = entriesByDay.keys.min().map(CalendarMonth.init(containing:))
        var first = current.adding(months: -60)
        if let oldestClip, oldestClip.firstDay < first.firstDay { first = oldestClip }
        return MonthStrip(month: month, first: first, current: current) { show($0) }
    }

    private func show(_ target: CalendarMonth) {
        guard target != month else { return }
        isMovingForward = month.firstDay < target.firstDay
        withAnimation(.snappy) { month = target }
    }

    private var weekdayHeader: some View {
        let calendar = Calendar.current
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let offset = calendar.firstWeekday - 1
        let ordered = Array(symbols[offset...] + symbols[..<offset])
        return HStack(spacing: 6) {
            ForEach(Array(ordered.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func dayCell(_ day: DayKey) -> some View {
        let entry = entriesByDay[day]
        let isFuture = day > today
        Button {
            guard tapIntent.allowsTap() else { return }
            openDay = day
        } label: {
            DayCell(
                day: day,
                entry: entry,
                isToday: day == today,
                isFuture: isFuture,
                isFadedOut: isShowingIncompleteOnly && entry != nil,
                isMissing: isShowingIncompleteOnly && entry == nil && !isFuture
            )
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
    }
}

/// How far through the month and year today is, as two bars on the left two-thirds,
/// with the number of clips this year on the right. Tapping the number switches it to
/// this month and back.
private struct ProgressPanel: View {
    static let height: CGFloat = 52

    @Environment(\.appTheme) private var theme
    let today: DayKey
    let filledDays: Dictionary<DayKey, Entry>.Keys

    @State private var isShowingMonth = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // Too big for a row of fixed height: the bars, then the count, each full width.
            VStack(spacing: 12) {
                bar(title: monthTitle, value: today.monthProgress, tint: theme.accentColor)
                bar(title: yearTitle, value: today.yearProgress, tint: theme.accentColor)
                countButton
            }
        } else {
            row
        }
    }

    private var monthTitle: String { today.startDate(in: .current).formatted(.dateTime.month(.abbreviated)) }
    private var yearTitle: String { today.startDate(in: .current).formatted(.dateTime.year()) }

    private var row: some View {
        GeometryReader { geometry in
            HStack(spacing: 16) {
                VStack(spacing: 10) {
                    bar(
                        title: today.startDate(in: .current).formatted(.dateTime.month(.abbreviated)),
                        value: today.monthProgress,
                        tint: theme.accentColor
                    )
                    bar(
                        title: today.startDate(in: .current).formatted(.dateTime.year()),
                        value: today.yearProgress,
                        tint: theme.accentColor
                    )
                }
                .frame(width: geometry.size.width * 2 / 3)

                countButton
            }
        }
        .frame(height: Self.height)
    }

    private var countButton: some View {
        Button {
            withAnimation(.snappy) { isShowingMonth.toggle() }
        } label: {
            VStack(spacing: 0) {
                Text(clipCount, format: .number)
                    .font(.title.bold())
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(clipCount)))
                Text(isShowingMonth ? "clips this month" : "clips this year")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isShowingMonth)
        .accessibilityHint("Switches between this year and this month")
    }

    private func bar(title: String, value: Double, tint: Color) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : 38, alignment: .leading)
                .fixedSize(horizontal: dynamicTypeSize.isAccessibilitySize, vertical: false)
            ProgressView(value: value)
                .tint(tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value.formatted(.percent.precision(.fractionLength(0)))) through")
    }

    private var clipCount: Int {
        filledDays.filter { day in
            day.year == today.year && (!isShowingMonth || day.month == today.month) && day <= today
        }.count
    }
}

/// Every clip as a square, four across, under a heading for each month, oldest at the
/// top. A month with clips shows its empty days too, which open the day to add one. Opens at the month on the wheel; picking a month on the wheel jumps to it, and
/// scrolling moves the wheel along. Months without clips have no heading.
private struct GalleryGrid: View {
    let entriesByDay: [DayKey: Entry]
    let today: DayKey
    @Binding var month: CalendarMonth
    let onOpen: (DayKey) -> Void

    @Environment(\.appTheme) private var theme
    /// The month at the top of the gallery, so a wheel change that came from scrolling
    /// doesn't scroll again.
    @State private var topMonth: CalendarMonth?
    /// Only the user's own scrolling moves the wheel, so placing the gallery when it
    /// opens, or a jump from the wheel, never pulls the wheel to another month.
    @State private var isUserScrolling = false
    /// One square's side. The fade at the bottom, and the space below the last row, are
    /// sized from it, so the newest row starts just above the fade.
    @State private var squareSize: CGFloat = 80

    /// How far up the fade reaches, in squares.
    private static let fadeSquares: CGFloat = 1.5
    private var fadeHeight: CGFloat { squareSize * Self.fadeSquares }

    private static let bottomID = "bottom"

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 4)

    /// Each month with at least one clip, with every day of it so far, so its gaps show
    /// as empty squares.
    private var sections: [(month: CalendarMonth, days: [DayKey])] {
        Set(entriesByDay.keys.filter { $0 <= today }.map(CalendarMonth.init(containing:)))
            .sorted { $0.firstDay < $1.firstDay }
            .map { month in (month, month.days.filter { $0 <= today }) }
    }

    var body: some View {
        let sections = sections
        if sections.isEmpty {
            ContentUnavailableView("No Clips Yet", systemImage: "square.grid.2x2", description: Text("Clips you add will appear here."))
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 12, pinnedViews: .sectionHeaders) {
                            ForEach(sections, id: \.month) { section in
                                Section {
                                    LazyVGrid(columns: columns, spacing: 4) {
                                        ForEach(section.days, id: \.self) { day in
                                            Button { onOpen(day) } label: {
                                                DayCell(
                                                    day: day, entry: entriesByDay[day], isToday: day == today,
                                                    isFuture: false, isFadedOut: false, isMissing: false,
                                                    thumbnailPixels: 400
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                } header: {
                                    Text(section.month.firstDay.startDate(in: .current), format: .dateTime.month(.wide).year())
                                        .font(.headline)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 6)
                                        .background(theme.canvas)
                                        // So VoiceOver's rotor can jump between months.
                                        .accessibilityAddTraits(.isHeader)
                                }
                                .id(section.month)
                            }
                        }
                        .scrollTargetLayout()

                        // Room below the newest row for the fade, so nothing is faded until
                        // the user scrolls.
                        Color.clear.frame(height: fadeHeight).id(Self.bottomID)
                    }
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.bottom)
                .onGeometryChange(for: CGFloat.self) { ($0.size.width - 3 * 4) / 4 } action: { squareSize = max($0, 1) }
                // The bottom square's worth fades out, so the gallery runs on under the button.
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        // Eased so the squares fade sooner and are nearly gone well before the bottom.
                        LinearGradient(
                            stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.35), location: 0.5),
                                    .init(color: .clear, location: 0.85)],
                            startPoint: .top, endPoint: .bottom
                        )
                        .frame(height: fadeHeight)
                    }
                }
                .onScrollPhaseChange { _, phase in
                    isUserScrolling = phase == .interacting || phase == .decelerating
                }
                .onScrollTargetVisibilityChange(idType: CalendarMonth.self) { visible in
                    guard isUserScrolling, let top = visible.min(by: { $0.firstDay < $1.firstDay }) else { return }
                    topMonth = top
                    if month != top { month = top }
                }
                .onAppear {
                    // Opens on the newest row when the wheel is on the newest month;
                    // otherwise at that month's heading.
                    if month.firstDay >= (sections.last?.month.firstDay ?? today) {
                        topMonth = month
                        proxy.scrollTo(Self.bottomID, anchor: .bottom)
                    } else {
                        scroll(proxy, to: month, sections: sections, animated: false)
                    }
                }
                .onChange(of: month) { _, newMonth in
                    guard newMonth != topMonth else { return }
                    scroll(proxy, to: newMonth, sections: sections, animated: true)
                }
            }
        }
    }

    /// To `target`'s heading, or the latest month with clips before it when it has none.
    private func scroll(_ proxy: ScrollViewProxy, to target: CalendarMonth, sections: [(month: CalendarMonth, days: [DayKey])], animated: Bool) {
        let destination = sections.last(where: { $0.month.firstDay <= target.firstDay })?.month ?? sections.first?.month
        guard let destination else { return }
        topMonth = destination
        if animated {
            withAnimation(.snappy) { proxy.scrollTo(destination, anchor: .top) }
        } else {
            proxy.scrollTo(destination, anchor: .top)
        }
    }
}

/// The bottom button: a pill, inset from the sides by three times its gap from the
/// bottom.
private struct EdgeButtonStyle: ButtonStyle {
    /// Gap below the button.
    static let margin: CGFloat = 16
    /// Gap at each side: three times the gap below, so the button sits inset from the
    /// edges rather than spanning the screen.
    static let sideMargin: CGFloat = margin * 3
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(tint, in: shape)
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }

    /// A pill. Corners that follow the display's shrink as the button moves in from the
    /// edges, so with the wider side gap they came out too square.
    private var shape: Capsule { Capsule() }
}

/// Rounds where a scroll comes to rest to the nearest month. The margins either side
/// mean an offset of whole item widths always centres a month. Unlike `.viewAligned`,
/// it doesn't depend on which months the lazy stack has built, which made hard flicks
/// catch on the next month.
private struct MonthSnap: ScrollTargetBehavior {
    let itemWidth: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        target.rect.origin.x = (target.rect.origin.x / itemWidth).rounded() * itemWidth
    }
}

/// Months in a row that scroll with momentum and snap, with a tick as each one passes
/// the middle. The centred month is the one shown; the rest are greyed out, and tapping
/// one slides it to the middle. The calendar changes once the strip comes to rest,
/// rather than at every month that flies past.
private struct MonthStrip: View {
    static let height: CGFloat = 44
    private static let itemWidth: CGFloat = 76

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast
    /// Larger at accessibility text sizes, so month names aren't cut off.
    private var itemWidth: CGFloat { dynamicTypeSize.isAccessibilitySize ? 150 : Self.itemWidth }
    private var height: CGFloat { dynamicTypeSize.isAccessibilitySize ? 72 : Self.height }

    /// The month on show, which the strip follows when it changes elsewhere.
    let month: CalendarMonth
    let first: CalendarMonth
    let current: CalendarMonth
    let onSelect: (CalendarMonth) -> Void

    /// The month under the middle, updated live while scrolling.
    @State private var centred: CalendarMonth?
    @State private var isUserScrolling = false

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(months, id: \.self) { item in
                        label(for: item)
                    }
                }
                .scrollTargetLayout()
            }
            // Margins of half the width either side let the first and last months reach
            // the middle, and make "aligned to a view" mean centred.
            .contentMargins(.horizontal, max(0, (geometry.size.width - itemWidth) / 2), for: .scrollContent)
            // The system's own momentum decides where a flick ends; that point is only
            // rounded to the nearest month, so a hard swipe glides through the years.
            .scrollTargetBehavior(MonthSnap(itemWidth: itemWidth))
            // Starts at the end, where this month is: setting the position alone sometimes
            // ran before layout, leaving this month at the edge instead of the middle.
            .defaultScrollAnchor(.trailing)
            .scrollPosition(id: $centred, anchor: .center)
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, phase in
                isUserScrolling = phase == .interacting || phase == .decelerating
                if phase == .idle, let centred, centred != month { onSelect(centred) }
            }
            .sensoryFeedback(.selection, trigger: centred) { _, _ in isUserScrolling }
            // Fade the ends so it reads as a strip that carries on.
            .mask {
                LinearGradient(
                    stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15),
                            .init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                    startPoint: .leading, endPoint: .trailing
                )
            }
        }
        .frame(height: height)
        .onAppear { centred = month }
        .onChange(of: month) { _, newMonth in
            // Chevrons, swipes, Today and reminders move the calendar; the strip follows.
            guard centred != newMonth else { return }
            withAnimation(.snappy) { centred = newMonth }
        }
    }

    /// "Mar" this year; "Mar ’25" in any other, since month names repeat. The apostrophe
    /// keeps it from reading as the 25th of March.
    private func title(for item: CalendarMonth, date: Date) -> String {
        let name = date.formatted(.dateTime.month(.abbreviated))
        guard item.year != current.year else { return name }
        return "\(name) ’" + String(format: "%02d", item.year % 100)
    }

    private var months: [CalendarMonth] {
        var result: [CalendarMonth] = []
        var item = first
        while item.firstDay <= current.firstDay {
            result.append(item)
            item = item.adding(months: 1)
        }
        return result
    }

    private func label(for item: CalendarMonth) -> some View {
        let isCentred = item == (centred ?? month)
        let date = item.firstDay.startDate(in: .current)
        return Button {
            withAnimation(.snappy) { centred = item }
            onSelect(item)
        } label: {
            Text(title(for: item, date: date))
                .font(.body.weight(isCentred ? .semibold : .regular))
                // Other months are faint, or secondary with Increase Contrast on.
                .foregroundStyle(isCentred ? AnyShapeStyle(.primary)
                    : contrast == .increased ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: itemWidth, height: height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.snappy, value: isCentred)
        .accessibilityLabel(Text(date, format: .dateTime.month(.wide).year()))
        .accessibilityAddTraits(isCentred ? .isSelected : [])
    }
}

private struct DayCell: View {
    @Environment(\.appTheme) private var theme
    let day: DayKey
    let entry: Entry?
    let isToday: Bool
    let isFuture: Bool
    /// A filled day while only incomplete days are shown: no picture, and faded.
    let isFadedOut: Bool
    /// A past day with no clip while only incomplete days are shown: outlined.
    let isMissing: Bool
    /// The gallery's squares are bigger, so they load sharper thumbnails.
    var thumbnailPixels = 200

    @State private var thumbnail: UIImage?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(theme.dayFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let thumbnail, !isFadedOut {
                    // Cells are square, so turning the filled picture still covers the cell.
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .rotationEffect(.degrees(Double(entry?.quarterTurns ?? 0) * 90))
                }
            }
            .overlay(alignment: .topLeading) {
                Text("\(day.day)")
                    .font(.caption2.weight(isToday ? .bold : .regular))
                    // Grows with the text size up to what fits in a day's square.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(entry == nil || isFadedOut ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
                    .shadow(color: entry == nil || isFadedOut ? .clear : .black.opacity(0.5), radius: 2)
                    .padding(4)
            }
            .clipShape(.rect(cornerRadius: 8))
            .overlay {
                if isToday {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(theme.accentColor, lineWidth: 2)
                } else if isMissing {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(theme.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            // With Increase Contrast on, future and faded days are less faint.
            .opacity(isFuture ? (contrast == .increased ? 0.6 : 0.4)
                : isFadedOut ? (contrast == .increased ? 0.45 : 0.25) : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .task(id: entry?.mediaPath) { await loadThumbnail() }
    }

    private var accessibilityText: String {
        let date = day.startDate(in: .current).formatted(date: .complete, time: .omitted)
        return entry == nil ? date : String(localized: "\(date), has a clip")
    }

    private func loadThumbnail() async {
        guard let entry, let url = try? MediaStore.url(for: entry.mediaPath) else {
            thumbnail = nil
            return
        }
        // A reference to Photos uses the library's own thumbnail, without fetching the original.
        if PhotoLibraryMedia.isReference(entry.mediaPath) {
            thumbnail = await PhotoLibraryMedia.thumbnail(forPath: entry.mediaPath, maxPixelSize: CGFloat(thumbnailPixels))
            return
        }
        await MediaStore.download([url])
        thumbnail = switch entry.kind {
        case .video: await ThumbnailService.thumbnail(forVideoAt: url, maxPixelSize: thumbnailPixels)
        case .photo, .livePhoto: ThumbnailService.thumbnail(forImageAt: url, maxPixelSize: thumbnailPixels)
        }
    }
}

/// A toolbar button's icon, with its name beside it unless the user turned labels off.
/// Toolbars draw a plain `Label` as an icon only, so the pair is laid out by hand.
/// Either way VoiceOver reads the name.
private struct ToolbarLabel: View {
    let title: LocalizedStringKey
    let systemImage: String
    let showsTitle: Bool

    init(_ title: LocalizedStringKey, systemImage: String, showsTitle: Bool) {
        self.title = title
        self.systemImage = systemImage
        self.showsTitle = showsTitle
    }

    var body: some View {
        if showsTitle {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                Text(title)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(title))
        } else {
            Label(title, systemImage: systemImage)
        }
    }
}

extension DayKey: @retroactive Identifiable {
    public var id: String { string }
}
