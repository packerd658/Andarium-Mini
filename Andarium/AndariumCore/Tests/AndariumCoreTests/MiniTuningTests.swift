// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation
import Testing

@testable import AndariumCore

struct MiniTuningTests {
    private func answer(_ text: String, _ code: Int32? = 0) -> AudioHardening.Answer {
        MiniTuning.answer(GuestShellOutput(text: text, exitCode: code))
    }

    @Test func bothClosingLinesAreASuccess() {
        #expect(answer("andarium-mini tuning 1 done\n") == .off)
        #expect(answer("andarium-mini tuning 1 kept\r\n") == .off)
        #expect(answer("skipped: cached process limit\nandarium-mini tuning 1 done\n") == .off)
    }

    @Test func anythingElseIsTriedAgain() {
        #expect(MiniTuning.answer(nil) == .stays(reason: "no answer"))
        #expect(answer("") == .stays(reason: "exit 0, no text"))
        #expect(answer("andarium-mini tuning 1 done\n", 4) != .off)
        #expect(answer("andarium-mini tuning 1 done\n", nil) != .off)
        #expect(answer("cmd: Can't find service: settings\n", 3)
            == .stays(reason: "exit 3, cmd: Can't find service: settings"))
    }

    @Test func theMarkerIsWrittenAfterEverySettingAndReadFirst() throws {
        let command = MiniTuning.command
        let read = try #require(command.range(of: "settings get global andarium_mini_tuning"))
        let written = try #require(command.range(of: "settings put global andarium_mini_tuning 1"))
        for setting in MiniTuning.settings {
            let put = try #require(command.range(of: "settings put global \(setting.name) \(setting.value) "))
            #expect(read.upperBound < put.lowerBound && put.upperBound < written.lowerBound)
        }
        for package in MiniTuning.disabledPackages {
            let disabled = try #require(command.range(of: "pm disable-user --user 0 \(package)"))
            #expect(disabled.upperBound < written.lowerBound)
        }
        #expect(!command.contains("\n"))
    }

    @Test func theWorkIsTriedUntilItSucceedsAndOncePerBoot() async {
        let tries = Counter()
        let lines = Lines()
        let work = AudioHardeningOff(
            work: MiniTuning.work, now: { .zero }, sleep: { _ in }, report: { lines.add($0) })
        work.guestBooted(shell: { command, limit in
            #expect(command == MiniTuning.command && limit == .seconds(60))
            return tries.next() < 3
                ? GuestShellOutput(text: "", exitCode: 4)
                : GuestShellOutput(text: "andarium-mini tuning 1 done", exitCode: 0)
        })
        let deadline = ContinuousClock.now + .seconds(30)
        while work.phase != .off, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(work.phase == .off)
        #expect(tries.value == 3)
        #expect(lines.all == ["Andarium: Andarium Mini's setup of Android is in place, 0.0 s after boot completion (attempt 3)"])
        work.runEnded()
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func next() -> Int { lock.withLock { count += 1; return count } }
}

private final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [String] = []
    var all: [String] { lock.withLock { kept } }
    func add(_ line: String) { lock.withLock { kept.append(line) } }
}
