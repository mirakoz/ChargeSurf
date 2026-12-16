// Which cards the menu bar panel shows, and in what order. Pure functions, so tools can check
// them without the app.

import Foundation

enum PanelCard: String, CaseIterable, Identifiable {
    case range, charge, pause, temperature, power, devices     // the panel as it comes
    case fan, health, week, usage, warmth                      // can be added
    var id: String { rawValue }
    /// Wide cards take a whole row; the others stand two to a row.
    var wide: Bool { [.range, .devices, .usage, .warmth].contains(self) }
}

enum PanelLayout {
    static let standard: [PanelCard] = [.range, .charge, .pause, .temperature, .power, .devices]

    /// Names this version doesn't know, and repeats, are dropped. Nothing stored: the standard
    /// panel. An empty panel is stored as "-".
    static func parse(_ text: String) -> [PanelCard] {
        if text.isEmpty { return standard }
        var seen = Set<PanelCard>()
        return text.split(separator: ",").compactMap { PanelCard(rawValue: String($0)) }.filter { seen.insert($0).inserted }
    }
    static func text(_ cards: [PanelCard]) -> String {
        cards == standard ? "" : cards.isEmpty ? "-" : cards.map(\.rawValue).joined(separator: ",")
    }

    /// Two small cards next to each other share a row; one that is left over takes the whole row.
    static func rows(_ cards: [PanelCard]) -> [[PanelCard]] {
        var out: [[PanelCard]] = [], waiting: PanelCard?
        for c in cards {
            if c.wide {
                if let w = waiting { out.append([w]); waiting = nil }
                out.append([c])
            } else if let w = waiting { out.append([w, c]); waiting = nil } else { waiting = c }
        }
        if let w = waiting { out.append([w]) }
        return out
    }

    /// Puts a card in the place of another; the ones between move up or down.
    static func move(_ card: PanelCard, to target: PanelCard, in cards: [PanelCard]) -> [PanelCard] {
        guard card != target, let from = cards.firstIndex(of: card), let to = cards.firstIndex(of: target) else { return cards }
        var r = cards
        r.remove(at: from); r.insert(card, at: to)
        return r
    }
    /// One place up (-1) or down (1), past cards that are not shown on this Mac.
    static func step(_ card: PanelCard, _ by: Int, in cards: [PanelCard], shown: [PanelCard]) -> [PanelCard] {
        guard let i = shown.firstIndex(of: card), shown.indices.contains(i + by) else { return cards }
        return move(card, to: shown[i + by], in: cards)
    }
}

/// A card being dragged: it takes the place of each card the pointer gets to. The same card
/// counts again only after the pointer has been somewhere else; a wide and a small card would
/// otherwise swap to and fro under it.
struct CardDrag: Equatable {
    let card: PanelCard
    private var last: PanelCard?
    init(_ card: PanelCard) { self.card = card }

    /// The new order, or nil when nothing changes.
    mutating func move(to p: CGPoint, frames: [PanelCard: CGRect], in cards: [PanelCard]) -> [PanelCard]? {
        guard let over = frames.first(where: { $0.value.contains(p) })?.key else { return nil }
        if over == card { last = nil; return nil }
        guard over != last else { return nil }
        last = over
        return PanelLayout.move(card, to: over, in: cards)
    }
}
