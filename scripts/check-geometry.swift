import Foundation

@main
struct GeometryChecks {
    static func main() {
        let primary = CGRect(x: 0, y: 64, width: 1440, height: 812)
        let left = CGRect(x: -1280, y: -100, width: 1280, height: 800)
        func panel(x: CGFloat = 100, y: CGFloat = 100, width: CGFloat = 800, height: CGFloat = 500) -> TargetObserver.PanelPlacement? {
            TargetObserver.placement(for: CGRect(x: x, y: y, width: width, height: height),
                                     primaryTop: 900, visibleFrames: [primary, left])
        }
        func expect(_ placement: TargetObserver.PanelPlacement?, x: CGFloat, y: CGFloat,
                    width: CGFloat = 784, inset: Bool = false) {
            precondition(placement?.frame == CGRect(x: x, y: y, width: width, height: 36))
            precondition(placement?.insideWindow == inset)
        }
        expect(panel(), x: 108, y: 260)
        expect(panel(height: 696), x: 108, y: 64)                  // exactly 40 pt below
        expect(panel(height: 697), x: 108, y: 107, inset: true)    // 39 pt
        expect(panel(x: 0, y: 24, width: 720, height: 812), x: 8, y: 68, width: 704, inset: true)
        expect(panel(height: 790), x: 108, y: 68, inset: true)     // partially behind Dock
        expect(panel(x: -1200, y: 200), x: -1192, y: 160)
        expect(panel(x: -200, y: 150), x: 8, y: 210, width: 584)  // spans displays
        precondition(panel(width: 150) == nil)
        precondition(panel(x: 1500) == nil)
        precondition(panel(y: 825, height: 100) == nil)
        print("geometry=10/10 (outside, inset, Dock, multiple displays and visibility)")
    }
}
