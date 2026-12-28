# plumbline-spec-sha256: d269312e90aa600106db7fe07a9d812138231fa794a638244043a1c9cfe549cc
Feature: Verify a change

  Scenario: Detect a known wrong result
    Given a rule that returns one and a change that returns zero
    When an assertion accepts either value
    Then the change survives
    And an assertion that requires one detects the change

  Scenario: Limit the writer input
    Given a selected library file and another file larger than the prompt limit
    When the maintainer previews the next scenario
    Then the writer sees only the selected source and the reviewed test with guidance
    And the verification copy retains both files

  Scenario: Preserve a local check
    Given a passing local check that requires an integer
    When a proposed float passes the focused test
    Then the lost local check rejects the change
    And the next attempt starts from the accepted integer
