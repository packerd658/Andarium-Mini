// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation

/// Andarium Mini's one-time setup of a new Android: what a phone with 4 GiB of
/// memory gains from, done with the shell's own commands once Android has
/// booted. Android keeps all of it on its data disk, with a marker, so the
/// script does nothing at a later boot: whatever the person changes afterwards
/// in Android's settings stays changed. An erased guest is a new one.
public enum MiniTuning {
    /// The version the marker states. A later version of the script runs once
    /// more on a guest that has an earlier one.
    public static let version = 1
    static let marker = "andarium_mini_tuning"

    /// Android's animations are drawn frame by frame through the emulated CPU,
    /// and a window blur reads the whole screen back on the GPU.
    static let settings: [(name: String, value: String)] = [
        ("window_animation_scale", "0"),
        ("transition_animation_scale", "0"),
        ("animator_duration_scale", "0"),
        ("disable_window_blurs", "1"),
    ]

    /// The most apps Android keeps in memory after they are left.
    static let cachedProcesses = 12

    /// Packages that start by themselves and serve nothing here: on-device
    /// advertising personalization, and the backup apps. They are disabled for
    /// the user, not removed, so Android's settings can turn them on again.
    static let disabledPackages = [
        "com.android.federatedcompute.services",
        "com.android.ondevicepersonalization.services",
        "com.stevesoltys.seedvault",
        "org.calyxos.backup.contacts",
    ]

    static let doneLine = "andarium-mini tuning \(version) done"
    static let keptLine = "andarium-mini tuning \(version) kept"

    /// Run in the guest's shell. A setting that cannot be written ends the
    /// script with an error and no marker, so it is tried again; the process
    /// limit and the packages are extras whose failure is printed and passed.
    public static let command: String = {
        var steps = [
            "seen=$(settings get global \(marker)) || exit 3",
            "if [ \"$seen\" = \(version) ]; then echo '\(keptLine)'; exit 0; fi",
        ]
        steps += settings.map { "settings put global \($0.name) \($0.value) || exit 4" }
        steps.append(
            "device_config put activity_manager max_cached_processes \(cachedProcesses)"
                + " || echo 'skipped: cached process limit'")
        steps += disabledPackages.map {
            "if pm path \($0) >/dev/null 2>&1; then"
                + " pm disable-user --user 0 \($0) >/dev/null 2>&1 || echo 'skipped: \($0)'; fi"
        }
        steps.append("settings put global \(marker) \(version) || exit 5")
        steps.append("echo '\(doneLine)'")
        return steps.joined(separator: "; ")
    }()

    /// Success is one of the script's two closing lines and an exit status of
    /// zero. No output at all is no answer.
    public static func answer(_ output: GuestShellOutput?) -> AudioHardening.Answer {
        guard let output else { return .stays(reason: "no answer") }
        let lines = output.text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if output.exitCode == 0, lines.contains(doneLine) || lines.contains(keptLine) { return .off }
        let code = output.exitCode.map(String.init) ?? "none"
        let said = lines.joined(separator: " | ")
        return .stays(reason: "exit \(code), \(said.isEmpty ? "no text" : String(said.prefix(160)))")
    }

    /// The setup as the work of `AudioHardeningOff`, whose retries, pauses and
    /// restarts it shares.
    public static let work = AudioHardeningOff.Work(
        command: command, limit: .seconds(60), answer: { answer($0) },
        done: "Andarium Mini's setup of Android is in place",
        undone: "Andarium Mini's setup of Android is not in place")
}
