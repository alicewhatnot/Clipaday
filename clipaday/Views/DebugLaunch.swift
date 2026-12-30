#if DEBUG
/// Debug launch arguments act once per launch. Views run them from `onAppear` or `.task`,
/// which run again each time the view comes back (after a pushed editor or a sheet
/// closes), so without this `-openEditor timeline` would push the Timeline again after
/// every Done, and `-openExport` would reopen Export after it's closed.
enum DebugLaunch {
    private static var used: Set<String> = []

    /// True the first time it's asked for `action` in this launch.
    static func once(_ action: String) -> Bool {
        used.insert(action).inserted
    }
}
#endif
