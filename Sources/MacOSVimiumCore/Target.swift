import CoreGraphics
import Foundation

/// One pressable thing on screen: an accessibility element, a label, and the
/// text a person can search it by.
public struct Target: Identifiable, Hashable {
    public let id: Int
    public let element: AXElement
    public let frame: CGRect
    public let role: String
    public let title: String
    /// All searchable strings for the element, best first.
    public let searchKeys: [String]
    public var label: String

    public init(
        id: Int,
        element: AXElement,
        frame: CGRect,
        role: String,
        title: String,
        searchKeys: [String],
        label: String = ""
    ) {
        self.id = id
        self.element = element
        self.frame = frame
        self.role = role
        self.title = title
        self.searchKeys = searchKeys
        self.label = label
    }

    public var clickPoint: CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }

    public static func == (lhs: Target, rhs: Target) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// Short human description, used in the tutor popover and in logs.
    public var debugDescription: String {
        "\(role) \"\(title)\" \(Int(frame.origin.x)),\(Int(frame.origin.y)) \(Int(frame.width))x\(Int(frame.height))"
    }
}
