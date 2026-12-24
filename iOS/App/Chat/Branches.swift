import Foundation

/// Les versions d'une discussion : corriger une question ou refaire une réponse garde l'ancienne suite, à portée de flèche.
extension ChatTalk {
    /// Met de côté le message à cette place et tout ce qui le suit.
    @discardableResult
    mutating func setAside(from place: Int) -> UUID? {
        guard messages.indices.contains(place) else { return nil }
        let branch = ChatBranch(parent: place > 0 ? messages[place - 1].id : nil, tail: Array(messages[place...]))
        branches = (branches ?? []) + [branch]
        messages.removeSubrange(place...)
        return branch.id
    }

    /// Remet à la fin une suite mise de côté. Sans effet si la discussion ne s'arrête pas là où elle commençait.
    mutating func bringBack(_ id: UUID) {
        guard let place = branches?.firstIndex(where: { $0.id == id }), let branch = branches?[place], branch.parent == messages.last?.id else { return }
        branches?.remove(at: place)
        if branches?.isEmpty == true { branches = nil }
        messages += branch.tail
    }

    /// Les autres versions d'un message, de la plus ancienne à la plus récente ; nil : c'est le message affiché.
    private func rivals(of message: UUID) -> (place: Int, order: [UUID?])? {
        guard let place = messages.firstIndex(where: { $0.id == message }) else { return nil }
        let parent = place > 0 ? messages[place - 1].id : nil
        let others = (branches ?? []).filter { $0.parent == parent }.compactMap { branch in branch.tail.first.map { (branch.id as UUID?, $0.date) } }
        guard !others.isEmpty else { return nil }
        return (place, (others + [(nil, messages[place].date)]).sorted { $0.1 < $1.1 }.map(\.0))
    }

    /// « 2 sur 3 » ; nil : ce message n'a qu'une version.
    func version(of message: UUID) -> (number: Int, count: Int)? {
        rivals(of: message).flatMap { found in found.order.firstIndex(of: nil).map { ($0 + 1, found.order.count) } }
    }

    /// Affiche la version d'avant (-1) ou d'après (1), avec toute sa suite.
    mutating func turn(_ message: UUID, by step: Int) {
        guard let (place, order) = rivals(of: message), let now = order.firstIndex(of: nil), order.indices.contains(now + step),
              let wanted = order[now + step] else { return }
        setAside(from: place)
        bringBack(wanted)
    }
}
