import Swift

/// Module-local `print` that only emits in DEBUG builds. Media file names, paths
/// and item details must not reach the system log of a release build, so every
/// bare `print(...)` in this library resolves here instead of to the standard one.
@inline(__always)
func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {
    #if DEBUG
    let line = items.map { String(describing: $0) }.joined(separator: separator)
    Swift.print(line, terminator: terminator)
    #endif
}
