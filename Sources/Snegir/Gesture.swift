// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

struct Shape: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var samples: [[CGPoint]]
}

/// Single-stroke recogniser: strokes become unit vectors that are compared by angle.
/// Orientation matters, so a check mark and a caret stay different shapes.
enum Recognizer {
    static let count = 32
    static let threshold = 0.90
    static let margin = 0.025

    static func length(_ p: [CGPoint]) -> Double {
        zip(p, p.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    static func vector(_ points: [CGPoint]) -> [Double]? {
        let total = length(points)
        guard points.count > 1, total > 0 else { return nil }
        let step = total / Double(count - 1)
        var out = [points[0]], previous = points[0], walked = 0.0, i = 1
        while i < points.count {
            let p = points[i], d = hypot(p.x - previous.x, p.y - previous.y)
            if d > 0, walked + d >= step {
                let t = (step - walked) / d
                let q = CGPoint(x: previous.x + t * (p.x - previous.x), y: previous.y + t * (p.y - previous.y))
                out.append(q)
                previous = q
                walked = 0
            } else {
                walked += d
                previous = p
                i += 1
            }
        }
        while out.count < count { out.append(points[points.count - 1]) }
        out = Array(out.prefix(count))
        let cx = out.map(\.x).reduce(0, +) / Double(count), cy = out.map(\.y).reduce(0, +) / Double(count)
        let flat = out.flatMap { [Double($0.x - cx), Double($0.y - cy)] }
        let norm = sqrt(flat.reduce(0) { $0 + $1 * $1 })
        return norm > 0 ? flat.map { $0 / norm } : nil
    }

    /// Best cosine similarity over small rotations (up to about 20 degrees).
    static func similarity(_ a: [Double], _ b: [Double]) -> Double {
        var dot = 0.0, cross = 0.0
        for i in stride(from: 0, to: a.count, by: 2) {
            dot += a[i] * b[i] + a[i + 1] * b[i + 1]
            cross += a[i] * b[i + 1] - a[i + 1] * b[i]
        }
        let angle = max(-0.35, min(0.35, atan2(cross, dot)))
        return dot * cos(angle) + cross * sin(angle)
    }

    static func match(_ stroke: [CGPoint], in shapes: [Shape]) -> (shape: Shape, score: Double)? {
        guard let v = vector(stroke) else { return nil }
        let ranked = shapes.map { shape in
            (shape: shape, score: shape.samples.compactMap(vector).map { similarity(v, $0) }.max() ?? 0)
        }.sorted { $0.score > $1.score }
        guard let best = ranked.first, best.score >= threshold else { return nil }
        if ranked.count > 1, best.score - ranked[1].score < margin { return nil }
        return best
    }
}

extension Shape {
    private static func line(_ p: [(Double, Double)]) -> [CGPoint] { p.map { CGPoint(x: $0.0, y: $0.1) } }

    /// A circle may start anywhere and go either way.
    private static let circles: [[CGPoint]] = (0..<12).flatMap { start in
        [1.0, -1.0].map { direction in
            (0...40).map { i in
                let a = Double(start) * .pi / 6 + direction * Double(i) / 40 * 2 * .pi
                return CGPoint(x: cos(a), y: sin(a))
            }
        }
    }

    // The y axis points up, as on the trackpad.
    static let builtin: [Shape] = [
        Shape(id: "circle", name: "Круг", samples: circles),
        Shape(id: "check", name: "Галочка", samples: [line([(0, 0.5), (0.35, 0), (1, 1)]), line([(0, 0.4), (0.25, 0), (0.8, 1)])]),
        Shape(id: "caret", name: "Уголок", samples: [line([(0, 0), (0.5, 1), (1, 0)]), line([(0, 0), (0.5, 0.6), (1, 0)])]),
        Shape(id: "z", name: "Зигзаг", samples: [line([(0, 1), (1, 1), (0, 0), (1, 0)])]),
        Shape(id: "l", name: "Угол вниз", samples: [line([(0, 1), (0, 0), (0.8, 0)])]),
        Shape(id: "right", name: "Вправо", samples: [line([(0, 0), (1, 0)])]),
        Shape(id: "left", name: "Влево", samples: [line([(1, 0), (0, 0)])]),
        Shape(id: "up", name: "Вверх", samples: [line([(0, 0), (0, 1)])]),
        Shape(id: "down", name: "Вниз", samples: [line([(0, 1), (0, 0)])]),
    ]
}
