import Foundation

/// Un diaporama présenté depuis l'iPhone, sans le Mac.
struct LocalShow: Codable, Equatable {
    let markdown: String
    private(set) var index = 0
    var clock: StageClock
    let slides: [Slide]

    /// nil si le texte ne contient aucune diapo.
    init?(markdown: String, minutes: Int) {
        slides = SlideParser.parse(markdown)
        guard !slides.isEmpty else { return nil }
        self.markdown = markdown
        clock = StageClock(minutes: minutes)
    }

    var current: Slide { slides[index] }

    /// Faux quand il n'y a pas de diapo dans ce sens.
    mutating func go(to target: Int) -> Bool {
        guard slides.indices.contains(target), target != index else { return false }
        index = target
        return true
    }

    // Le texte suffit : les diapos sont redécoupées à la lecture.
    private enum Keys: String, CodingKey { case markdown, index, clock }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        markdown = try values.decode(String.self, forKey: .markdown)
        slides = SlideParser.parse(markdown)
        guard !slides.isEmpty else { throw CocoaError(.coderValueNotFound) }
        index = min(max(0, try values.decode(Int.self, forKey: .index)), slides.count - 1)
        clock = try values.decode(StageClock.self, forKey: .clock)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        try values.encode(markdown, forKey: .markdown)
        try values.encode(index, forKey: .index)
        try values.encode(clock, forKey: .clock)
    }
}
