// Accessed on the main thread. Every invalidation or new user action
// advances the version and invalidates all outstanding work for the old one.
struct RequestGeneration {
    private(set) var current: UInt64 = 0

    mutating func advance() { current &+= 1 }

    func accepts(_ version: UInt64) -> Bool { version == current }
}
