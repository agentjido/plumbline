# Check a proposed change

Check a reviewed scenario against a known wrong implementation in a
temporary copy. Run the original before and after the change. Both runs
must pass with the same cases. Only a failed assertion in the selected
scenario detects the change. Report a survivor if it still passes.
Reject missing evidence, a compile error or a failure in another test.

When the maintainer selects writer files, include only those source files,
the project guidance and the reviewed tests for the feature. Only selected
library files can change. Keep the full source and the extra files needed
by the project checks in the verification copy.

Only run custom providers explicitly named as local. Keep remote checks
out of spec climbs. If a proposed change loses a required pass, reject it
even when the focused test passes. Retry from the last accepted source.
