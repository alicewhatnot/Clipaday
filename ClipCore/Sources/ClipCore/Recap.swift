/// The flipbook at the top of Export: stills from the chosen range, in order.
public enum Recap {
    /// The most stills the preview holds, which keeps a year's preview to a few tens of
    /// megabytes.
    public static let maximumFrames = 60

    /// Up to `limit` items spread evenly from first to last, in their original order.
    /// Short lists are returned whole.
    public static func sample<T>(_ items: [T], limit: Int = maximumFrames) -> [T] {
        guard items.count > limit, limit > 0 else { return limit > 0 ? items : [] }
        guard limit > 1 else { return [items[0]] }
        // Includes the first and last, with even gaps between.
        return (0..<limit).map { index in
            items[Int((Double(index) * Double(items.count - 1) / Double(limit - 1)).rounded())]
        }
    }
}
