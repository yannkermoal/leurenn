import Foundation
import Testing
@testable import TouchPresent

struct ClockTests {
    private let zero = Date(timeIntervalSince1970: 1_000_000)

    @Test func countsDownThenShowsTheOverrun() {
        var clock = StageClock(minutes: 1)
        #expect(clock.text(at: zero) == "1:00")
        clock.toggle(at: zero)
        #expect(clock.text(at: zero.addingTimeInterval(20)) == "0:40")
        #expect(clock.text(at: zero.addingTimeInterval(72)) == "+0:12")
    }

    @Test func pausingKeepsTheTime() {
        var clock = StageClock()
        clock.toggle(at: zero)
        clock.toggle(at: zero.addingTimeInterval(30))
        #expect(!clock.isRunning && clock.text(at: zero.addingTimeInterval(500)) == "0:30")
        clock.toggle(at: zero.addingTimeInterval(500))
        #expect(clock.text(at: zero.addingTimeInterval(510)) == "0:40")
    }

    /// Le Mac annonce des secondes entières, lues à des instants quelconques : l'affichage ne doit jamais reculer.
    @Test func followingTheMacNeverJumps() {
        var clock = StageClock(), last = -1.0
        for step in 0..<40 {
            let now = zero.addingTimeInterval(Double(step) * 1.037), elapsed = now.timeIntervalSince(zero)
            clock = clock.following(StageClock(elapsed: elapsed.rounded(.down), remaining: 600 - elapsed.rounded(.down), running: true, now: now))
            #expect(clock.elapsed(at: now) >= last)
            #expect(abs(clock.elapsed(at: now) - elapsed) <= 1)
            last = clock.elapsed(at: now)
        }
    }

    @Test func followingTheMacTakesAResetAndAPause() {
        let running = StageClock(elapsed: 90, remaining: 510, running: true, now: zero)
        let reset = StageClock(elapsed: 0, remaining: 600, running: false, now: zero)
        #expect(running.following(reset) == reset)
        let longer = StageClock(elapsed: 90, remaining: 570, running: true, now: zero)
        #expect(running.following(longer) == longer)
    }
}

struct LocalShowTests {
    private let deck = "# Un\nNote : dire bonjour\n\n## Deux\n- a\n\n## Trois\n"

    @Test func stopsAtBothEnds() throws {
        var show = try #require(LocalShow(markdown: deck, minutes: 0))
        #expect(show.slides.count == 3 && show.current.notes == ["dire bonjour"])
        let moves = [-1, 2, 3].map { show.go(to: $0) }
        #expect(moves == [false, true, false] && show.index == 2)
    }

    @Test func comesBackWhereItWas() throws {
        var show = try #require(LocalShow(markdown: deck, minutes: 10))
        _ = show.go(to: 1)
        show.clock.toggle()
        #expect(try JSONDecoder().decode(LocalShow.self, from: JSONEncoder().encode(show)) == show)
    }

    @Test func anEmptyTextIsNotAShow() { #expect(LocalShow(markdown: "  \n", minutes: 0) == nil) }
}

struct RemoteLinkTests {
    @Test func readsTheQRCode() throws {
        let link = RemoteLink(host: "192.168.1.20", port: 47_232, secret: String(repeating: "a", count: RemoteLink.secretLength))
        #expect(RemoteLink(address: "http://192.168.1.20:47231/?t=abc" + link.fragment) == link)
    }

    @Test(arguments: ["https://example.com", "http://192.168.1.20:47231/?t=abc", "http://192.168.1.20/#s=0&k=aaaaaaaaaaaaaaaaaaaaaaaa",
                      "http://192.168.1.20/#s=47232&k=court", "ftp://x/#s=1&k=aaaaaaaaaaaaaaaaaaaaaaaa", "bonjour"])
    func refusesOtherCodes(_ address: String) { #expect(RemoteLink(address: address) == nil) }
}
