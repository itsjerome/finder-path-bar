import Foundation

@main
struct GeometryChecks {
    static func main() {
        let primary = CGRect(x: 0, y: 64, width: 1440, height: 812)
        let left = CGRect(x: -1280, y: -100, width: 1280, height: 800)
        let window = CGRect(x: 100, y: 100, width: 800, height: 500)
        func panel(_ bounds: CGRect) -> CGRect? {
            TargetObserver.panelFrame(for: bounds, primaryTop: 900, visibleFrames: [primary, left])
        }
        precondition(panel(window) == CGRect(x: 108, y: 260, width: 784, height: 36))
        precondition(panel(CGRect(x: 100, y: 100, width: 800, height: 697)) == nil)
        precondition(panel(CGRect(x: -1200, y: 200, width: 800, height: 500)) ==
                     CGRect(x: -1192, y: 160, width: 784, height: 36))
        precondition(panel(CGRect(x: -200, y: 150, width: 800, height: 500)) == nil)
        precondition(panel(CGRect(x: 50, y: 100, width: 150, height: 400)) == nil)
        print("geometry=5/5 (synthetic logical-point rectangles)")
    }
}
