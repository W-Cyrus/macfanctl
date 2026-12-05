import Foundation

/// Pure fan-control math. Kept separate from Engine so the safety-critical
/// decision rules can be exercised without touching the SMC.

struct StepDecision {
    let index: Int
    let rpm: Double
    /// Non-nil while a downshift is being delayed; the timestamp is when the
    /// low-temperature condition first became true.
    let downshiftSince: Date?
    /// True only on the tick that starts a new hold. The engine logs this once
    /// instead of logging every poll.
    let startedHold: Bool
}

struct LinearState: Equatable {
    var filteredTarget: Double? = nil
    var committedTarget: Double? = nil
    var downshiftSince: TimeInterval? = nil
    var isCoolingDown: Bool = false
}

struct LinearDecision: Equatable {
    let target: Double
    let state: LinearState
    let startedHold: Bool
    let holdRemaining: Double?
    let highHeatBypass: Bool
}

enum ControlMath {
    /// Continuous piecewise-linear interpolation. Outside the first/last point
    /// the curve is flat, so the output never jumps.
    static func linearTarget(steps: [StepPoint], temp: Double) -> Double {
        guard let first = steps.first, let last = steps.last else { return 0 }
        if temp <= first.temp { return first.rpm }
        if temp >= last.temp { return last.rpm }
        for i in 0..<(steps.count - 1) {
            let a = steps[i], b = steps[i + 1]
            if temp >= a.temp && temp <= b.temp {
                let span = b.temp - a.temp
                let ratio = span > 0 ? (temp - a.temp) / span : 1
                return a.rpm + ratio * (b.rpm - a.rpm)
            }
        }
        return last.rpm
    }

    /// Upshifts are immediate; downshifts are smoothed with a one-pole filter.
    /// A rising temperature must never be delayed by smoothing.
    static func smoothLinearTarget(raw: Double, previous: Double?, tau: Double, dt: Double) -> Double {
        guard let previous, tau > 0, dt > 0 else { return raw }
        if raw >= previous { return raw }
        let alpha = 1 - exp(-dt / tau)
        let smoothed = previous + alpha * (raw - previous)
        // Do not let floating-point dust turn into a write every poll.
        return abs(raw - smoothed) < 0.5 ? raw : smoothed
    }

    /// Asymmetric step controller.
    ///
    /// - Upshift: follow the highest step whose temperature has been reached.
    /// - Downshift: only below `boundary - hysteresisC`, and only after the
    ///   condition has persisted for `holdSeconds`. A brief dip is ignored.
    ///
    /// The hold is what stops a limit cycle: cooling the machine changes the
    /// temperature enough to re-cross a narrow hysteresis band, so a pure
    /// temperature deadband can still flap when the fan itself causes the
    /// temperature swing.
    static func stepDecision(steps: [StepPoint], temp: Double, now: Date,
                             lastIndex: Int, downshiftSince: Date?,
                             hysteresisC: Double, holdSeconds: Double) -> StepDecision {
        guard !steps.isEmpty else { return StepDecision(index: 0, rpm: 0, downshiftSince: nil, startedHold: false) }

        var raw = 0
        for (i, step) in steps.enumerated() where temp >= step.temp { raw = i }
        if temp < steps[0].temp { raw = 0 }

        var index = lastIndex
        var since = downshiftSince
        var startedHold = false

        if index < 0 || index >= steps.count {
            index = raw
            since = nil
        } else if raw > index {
            // Safety first: more heat always wins immediately.
            index = raw
            since = nil
        } else if raw < index {
            let boundary = steps[index].temp
            if temp <= boundary - hysteresisC {
                if let started = since {
                    if now.timeIntervalSince(started) >= holdSeconds {
                        index = raw
                        since = nil
                    }
                } else if holdSeconds <= 0 {
                    index = raw
                    since = nil
                } else {
                    since = now
                    startedHold = true
                }
            } else {
                // The dip ended before it qualified as a downshift.
                since = nil
            }
        } else {
            since = nil
        }

        return StepDecision(index: index, rpm: steps[index].rpm,
                            downshiftSince: since, startedHold: startedHold)
    }

    /// Two-threshold auto hand-back. Enter system auto below `autoBelowC`;
    /// do not re-enter profile control until the temperature has recovered by
    /// `hysteresisC`. This prevents `auto ↔ profile` flapping at the threshold.
    static func autoDecision(temp: Double, autoBelowC: Double, hysteresisC: Double,
                             latched: Bool) -> (isAuto: Bool, latched: Bool) {
        if temp < autoBelowC { return (true, true) }
        if latched && temp < autoBelowC + hysteresisC { return (true, true) }
        return (false, false)
    }

    /// Limit downward target changes. Upshifts return `requested` unchanged so
    /// a real temperature rise is never slowed down. A negative `previous`
    /// means we have just taken manual control and there is nothing to ramp
    /// from.
    static func slewLimit(requested: Double, previous: Double,
                          downshiftRpmPerSecond: Double, dt: Double) -> Double {
        guard previous >= 0, requested < previous else { return requested }
        let maxDrop = max(0, downshiftRpmPerSecond) * max(0, dt)
        guard maxDrop > 0 else { return requested }
        return previous - requested > maxDrop ? previous - maxDrop : requested
    }

    /// Limit non-urgent upward jumps in continuous curve mode to avoid harsh
    /// bearing torque shocks during rapid transient bursts. Emergency and
    /// high-heat escalation bypass this in the caller.
    static func upwardSlewLimit(requested: Double, previous: Double,
                                upshiftRpmPerSecond: Double, dt: Double) -> Double {
        guard previous >= 0, requested > previous else { return requested }
        let maxRise = max(0, upshiftRpmPerSecond) * max(0, dt)
        guard maxRise > 0 else { return requested }
        return requested - previous > maxRise ? previous + maxRise : requested
    }

    /// Bounded reversal dwell for linear curve mode derived from
    /// `downshift_hold_seconds` so transient workload gaps do not bounce RPM.
    static func linearDownshiftHoldSeconds(from configuredHold: Double) -> Double {
        guard configuredHold.isFinite, configuredHold > 0 else { return 0 }
        return min(configuredHold, 10.0)
    }

    /// Snap continuous curve targets onto a modest step grid to eliminate
    /// floating-point micro-drift writes while preserving exact endpoints.
    static func quantizeLinearTarget(_ value: Double, steps: [StepPoint], hysteresisRpm: Double) -> Double {
        let minStepRPM = steps.first?.rpm ?? value
        let maxStepRPM = steps.last?.rpm ?? value
        let clamped = min(max(value, minStepRPM), maxStepRPM)
        guard hysteresisRpm.isFinite, hysteresisRpm > 0 else { return clamped }
        let quantum = min(50.0, max(10.0, (hysteresisRpm / 3.0).rounded()))
        if clamped - minStepRPM <= quantum * 0.5 { return minStepRPM }
        if maxStepRPM - clamped <= quantum * 0.5 { return maxStepRPM }
        let snapped = (clamped / quantum).rounded() * quantum
        return min(max(snapped, minStepRPM), maxStepRPM)
    }

    /// Anti-hunting continuous linear controller:
    /// - Smooths brief upward micro-spikes gently unless temperature nears
    ///   `emergencyC` or the top curve point (`highHeatBypass`).
    /// - Enforces a bidirectional RPM deadband (`hysteresisRpm`) around the
    ///   committed target so noisy workloads settle instead of sawtoothing.
    /// - Requires cooling below the deadband to persist for a bounded hold
    ///   before reversing into a smooth cooldown glide.
    static func linearDecision(steps: [StepPoint], temp: Double, dt: Double, now: TimeInterval,
                               state: LinearState, tau: Double, hysteresisRpm: Double,
                               downshiftHoldSeconds: Double, emergencyC: Double) -> LinearDecision {
        guard !steps.isEmpty else {
            return LinearDecision(target: 0, state: state, startedHold: false,
                                  holdRemaining: nil, highHeatBypass: false)
        }

        let raw = linearTarget(steps: steps, temp: temp)
        let minStepRPM = steps.first?.rpm ?? raw
        let maxStepRPM = steps.last?.rpm ?? raw
        let highHeatBypass = temp >= emergencyC - 5.0 ||
            (steps.count > 1 && raw >= maxStepRPM - 1.0 && temp >= (steps.last?.temp ?? emergencyC))

        let filtered: Double
        if let rawPrevFiltered = state.filteredTarget, tau > 0, dt > 0 {
            // If a cooling dip was held (committed stayed above prevFiltered) and
            // temperature now meets or exceeds the committed target, resume
            // upward filtering from committed instead of lagging behind a held dip.
            let prevFiltered = (state.committedTarget.map { raw >= $0 && rawPrevFiltered < $0 } ?? false)
                ? state.committedTarget!
                : rawPrevFiltered
            if raw > prevFiltered {
                if highHeatBypass {
                    filtered = raw
                } else {
                    let upTau = min(tau * 0.75, 4.0)
                    let alpha = 1 - exp(-dt / upTau)
                    let next = prevFiltered + alpha * (raw - prevFiltered)
                    filtered = abs(raw - next) < 0.5 ? raw : next
                }
            } else if raw < prevFiltered {
                let alpha = 1 - exp(-dt / tau)
                let next = prevFiltered + alpha * (raw - prevFiltered)
                filtered = abs(raw - next) < 0.5 ? raw : next
            } else {
                filtered = raw
            }
        } else {
            filtered = raw
        }

        guard let current = state.committedTarget else {
            let initial = highHeatBypass
                ? max(filtered, raw)
                : quantizeLinearTarget(filtered, steps: steps, hysteresisRpm: hysteresisRpm)
            let nextState = LinearState(filteredTarget: filtered, committedTarget: initial,
                                        downshiftSince: nil, isCoolingDown: false)
            return LinearDecision(target: initial, state: nextState, startedHold: false,
                                  holdRemaining: nil, highHeatBypass: highHeatBypass)
        }

        var committed = current
        var downshiftSince = state.downshiftSince
        var isCoolingDown = state.isCoolingDown
        var startedHold = false
        var holdRemaining: Double?

        if filtered > current {
            downshiftSince = nil
            isCoolingDown = false
            if highHeatBypass {
                committed = max(current, max(raw, filtered))
            } else if hysteresisRpm <= 0 || (filtered - current) >= hysteresisRpm {
                let candidate = quantizeLinearTarget(filtered, steps: steps, hysteresisRpm: hysteresisRpm)
                if candidate > current {
                    committed = candidate
                }
            }
        } else if filtered < current {
            let drop = current - filtered
            let rawDrop = current - raw
            let atFloor = filtered <= minStepRPM + 0.5 && current > minStepRPM
            let deadband = isCoolingDown ? min(hysteresisRpm, 50.0) : hysteresisRpm
            let rawAllowsDownshift = deadband <= 0 || rawDrop >= deadband || (isCoolingDown && raw <= minStepRPM + 0.5)
            let qualifies = rawAllowsDownshift && (deadband <= 0 || drop >= deadband || (isCoolingDown && atFloor))

            if !qualifies {
                downshiftSince = nil
            } else if isCoolingDown {
                downshiftSince = nil
                let candidate = quantizeLinearTarget(filtered, steps: steps, hysteresisRpm: hysteresisRpm)
                if candidate < current {
                    committed = candidate
                }
                if committed <= minStepRPM + 0.5 {
                    isCoolingDown = false
                }
            } else {
                let hold = linearDownshiftHoldSeconds(from: downshiftHoldSeconds)
                if hold <= 0 {
                    isCoolingDown = true
                    downshiftSince = nil
                    let candidate = quantizeLinearTarget(filtered, steps: steps, hysteresisRpm: hysteresisRpm)
                    if candidate < current {
                        committed = candidate
                    }
                    if committed <= minStepRPM + 0.5 {
                        isCoolingDown = false
                    }
                } else if let started = downshiftSince {
                    let elapsed = now - started
                    if elapsed >= hold {
                        isCoolingDown = true
                        downshiftSince = nil
                        let candidate = quantizeLinearTarget(filtered, steps: steps, hysteresisRpm: hysteresisRpm)
                        if candidate < current {
                            committed = candidate
                        }
                        if committed <= minStepRPM + 0.5 {
                            isCoolingDown = false
                        }
                    } else if elapsed < 0 {
                        downshiftSince = now
                        holdRemaining = hold
                    } else {
                        holdRemaining = hold - elapsed
                    }
                } else {
                    downshiftSince = now
                    startedHold = true
                    holdRemaining = hold
                }
            }
        } else {
            downshiftSince = nil
        }

        let nextState = LinearState(filteredTarget: filtered, committedTarget: committed,
                                    downshiftSince: downshiftSince, isCoolingDown: isCoolingDown)
        return LinearDecision(target: committed, state: nextState, startedHold: startedHold,
                              holdRemaining: holdRemaining, highHeatBypass: highHeatBypass)
    }
}
