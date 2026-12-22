import Foundation

/// Mikrofon tirikmi? Tizim xabarlariga emas, haqiqatan kelayotgan ovozga qaraymiz:
/// xabarga javoban qayta ochish yana xabar chaqirib, mikrofon har soniyada uzilib-ulanardi.
struct AudioHealth {
    enum Action: Equatable { case healthy, wait, resume, rebuild, rebuildWithoutFilter, phoneMic }

    private(set) var failures = 0
    private var healthySince: Date?

    mutating func check(now: Date, engineRunning: Bool, lastAction: Date, lastBuffer: Date?, glassesMic: Bool) -> Action {
        if engineRunning, let lastBuffer, lastBuffer > lastAction, now.timeIntervalSince(lastBuffer) < 1.5 {
            if let healthySince {
                if now.timeIntervalSince(healthySince) > 10 { failures = 0 }
            } else {
                healthySince = now
            }
            return .healthy
        }
        guard now.timeIntervalSince(lastAction) >= 2 else { return .wait }
        healthySince = nil
        failures += 1
        switch failures {
        case 1: return .resume
        case 2: return .rebuild
        case 3, 4: return .rebuildWithoutFilter
        case 5 where glassesMic: return .phoneMic
        default: return .rebuildWithoutFilter
        }
    }
}
