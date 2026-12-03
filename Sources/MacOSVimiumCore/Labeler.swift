import CoreGraphics
import Foundation

/// Deals the letter labels that get painted over each target.
///
/// The alphabet is ordered so the one-hand home-row keys come first, then the
/// nearest neighbours a finger can reach without moving the hand. Labels of
/// length `n` are a fixed-width positional count where the *last* character
/// varies fastest: on the default alphabet the two-character level goes
/// `ss, sa, sd, ... sh, as, aa, ad, ...`.
///
/// Fixed width is what makes the labels prefix-free, so a typed label can never
/// be a prefix of another one and `⇧`-typed labels stay unambiguous.
public struct Labeler {
    public var alphabet: [Character]

    public init(alphabet: String = Labeler.defaultAlphabet) {
        self.alphabet = Array(alphabet)
    }

    public static let defaultAlphabet = "sadfjklewcmpgh"

    /// Characters per label needed to cover `count` targets.
    public func length(for count: Int) -> Int {
        guard count > 0 else { return 0 }
        let base = alphabet.count
        var length = 1
        var capacity = base
        while capacity < count && length < 8 {
            length += 1
            capacity *= base
        }
        return length
    }

    public func labels(count: Int) -> [String] {
        let length = length(for: count)
        guard length > 0 else { return [] }
        let base = alphabet.count
        return (0..<count).map { index in
            var digits = [Character](repeating: alphabet[0], count: length)
            var value = index
            for position in stride(from: length - 1, through: 0, by: -1) {
                digits[position] = alphabet[value % base]
                value /= base
            }
            return String(digits)
        }
    }

    /// Assign labels to targets in the order they were handed over.
    public func label(_ targets: [Target]) -> [Target] {
        let labels = labels(count: targets.count)
        return zip(targets, labels).map { target, label in
            var copy = target
            copy.label = label
            return copy
        }
    }
}

/// Where a label pill should be drawn, and whether it had to be moved to avoid
/// covering a neighbour.
public struct LabelPlacement: Equatable {
    public let targetID: Int
    public let label: String
    public let rect: CGRect
    public let displaced: Bool
}

public struct LabelLayout {
    public var labelHeight: CGFloat
    public var labelWidth: CGFloat
    public var horizontalPaddingHalf: CGFloat = 0
    public var verticalAlignment: VerticalAlignment

    public enum VerticalAlignment {
        case center
        case below
        case insideBottom
    }

    public init(
        labelHeight: CGFloat = 18,
        labelWidth: CGFloat = 20,
        verticalAlignment: VerticalAlignment = .insideBottom
    ) {
        self.labelHeight = labelHeight
        self.labelWidth = labelWidth
        self.verticalAlignment = verticalAlignment
    }

    public func layout(_ targets: [Target]) -> [LabelPlacement] {
        var placed: [CGRect] = []
        var out: [LabelPlacement] = []
        for target in targets where !target.label.isEmpty {
            let width = labelWidth * CGFloat(target.label.count)
            let height = labelHeight
            let x = target.frame.midX - width / 2
            let candidates: [CGFloat] = candidateYs(for: target, height: height)
            var chosen: CGRect?
            var displaced = false
            for y in candidates {
                let rect = CGRect(x: x, y: y, width: width, height: height)
                if !placed.contains(where: { $0.insetBy(dx: -1, dy: -1).intersects(rect) }) {
                    chosen = rect
                    displaced = y != candidates[0]
                    break
                }
            }
            let rect = chosen ?? CGRect(x: x, y: candidates[0], width: width, height: height)
            placed.append(rect)
            out.append(LabelPlacement(targetID: target.id, label: target.label, rect: rect, displaced: displaced))
        }
        return out
    }

    private func candidateYs(for target: Target, height: CGFloat) -> [CGFloat] {
        let centered: CGFloat
        switch verticalAlignment {
        case .center:
            centered = target.frame.midY - height / 2
        case .below:
            centered = target.frame.maxY + 2
        case .insideBottom:
            centered = target.frame.maxY - height - 2
        }
        let below = target.frame.maxY + 2
        let above = target.frame.minY - height - 2
        let nudged = (1...3).map { centered + CGFloat($0) * (height + 2) }
        return [centered, below, above] + nudged
    }
}
