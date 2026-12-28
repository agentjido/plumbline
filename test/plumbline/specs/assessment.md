# Decide whether a package passes

A maintainer needs two answers from the same coverage reading. Can CI
accept this revision? Has the package met every target?

The required minimum is 90%. The goal is 95%. Both limits are inclusive.
At 90%, CI passes and the goal still needs five percentage points. At
95%, both checks pass. Below 90%, CI fails even if all other checks pass.

Use only valid evidence. A reading of 100% meets both checks one second
before expiry. At the expiry time and after it, report both checks as
unknown and fail CI.
