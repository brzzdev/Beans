# Beans

A macOS menu bar app that prevents idle display sleep by holding an
`IOPMAssertionCreateWithName` assertion of type `PreventUserIdleDisplaySleep`.

## Language

**Activation**:
The current keep-awake session — whether the display is being kept awake and, if so,
for how long. Modelled as a three-case state: `inactive`, `indefinite`, `timed(Duration)`.
The **power assertion** is held if and only if the Activation is not `inactive`.
_Avoid_: active flag, awake state, isActive (that's a derived convenience, not the concept)

**ActivationDuration**:
A preset length of time offered in the menu (30 minutes, 1 hour, 2 hours, 4 hours).
A user's *choice*, distinct from the live **Activation** session it produces.
_Avoid_: timer, preset, interval

**Helper**:
The root launch daemon bundled in the app (`BeansHelper`, registered with `SMAppService.daemon`)
that sets and clears `SleepDisabled` for a **lid-closed override**. It enforces the override's
safety rules itself, so they hold even when the app hangs or crashes.
_Avoid_: privileged helper tool, agent, XPC service

**Lid-closed override**:
The system-wide `SleepDisabled` setting, held by the **helper**, that keeps the Mac awake through
one lid close while on power. It ends when the lid reopens, power is lost, the Mac runs hot, the
app disconnects or stops renewing its lease, or the **Activation** ends, and the Mac then sleeps if
the lid is shut. An Activation that turning the override on started ends with it.
Distinct from the **power assertion**, which can't stop lid-close sleep.
_Avoid_: clamshell mode (Apple's name for running shut with an external display), disable sleep

**Power assertion**:
The held `IOPMAssertionCreateWithName` of type `PreventUserIdleDisplaySleep` that keeps
the display awake. Owned behind the power-assertion seam; created on activate, released on deactivate.
_Avoid_: lock, wake lock, caffeine
