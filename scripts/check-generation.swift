import Foundation

@main
struct CheckGeneration {
    static func main() {
        var requests = RequestGeneration()
        let readA = requests.current
        requests.advance()
        let readB = requests.current
        var displayed: String?
        if requests.accepts(readB) { displayed = "B" }
        precondition(displayed == "B", "Current read was discarded")
        if requests.accepts(readA) { displayed = "A" }
        precondition(displayed == "B", "Late read replaced the new target")
        requests.advance()
        precondition(!requests.accepts(readA) && !requests.accepts(readB), "Invalidated requests still eligible")
        print("A12 development check: 3/3 passed (accept B, discard late A, cancel pending reads)")
    }
}
