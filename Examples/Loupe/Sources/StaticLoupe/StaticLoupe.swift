import AppKit
import LoupeWindow
import RefractKit

@main @MainActor
final class StaticLoupe: Loupe {
    static func main() {
        LoupeWindow.run(StaticLoupe())
    }

    private let view = RefractionView(frame: CGRect(x: 0, y: 0, width: 160, height: 160))
    private var prepared: EncodedField?
    var host: NSView { view }
    let name = "Static Loupe"

    func enable(policy: Availability.Policy, onError: @escaping (Error) -> Void) throws {
        if prepared == nil { prepared = try makeLoupeField() }
        try view.display(prepared, policy: policy)
    }

    func disable() {
        view.clear()
    }
}

func makeLoupeField() throws -> EncodedField? {
    let lens = try Lens.sphericalCap(side: 160, radius: 112, aperture: 56,
                                     distance: 90, index: 1.1)
    return try FieldEncoder.encode(lens, range: 0...136).field
}
