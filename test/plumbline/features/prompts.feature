# plumbline-spec-sha256: 348e129e97322bf0ea0706c0853f54dd2d85081eb05e4d962e26964e6475119a
Feature: Prompt behavior

  Scenario: Review the evidence for each rule
    Given the assessment spec and its scenarios, tests and source
    When a maintainer previews the review
    Then the reviewer receives each selected file and instructions to leave it unchanged
    And the prompt requests a counterexample and an independent check

  Scenario: Protect the spec during a retry
    Given a rejected edit and a previous pass
    When the writer receives the next attempt
    Then it receives the rule, selected scenario, reviewed test and rejection evidence
    And only implementation files can change
    And Plumbline owns verification

  Scenario: Distinguish missing evidence from drift
    Given a coverage check with a configured minimum
    When the measurement is missing, below the minimum or at the minimum
    Then only a measured violation of the minimum calls for a required repair
    And the passing measurement produces no repair prompt

  Scenario: Keep the consumer test independent
    Given a task for an external plugin
    When Plumbline prepares the two documentation variants
    Then both prompts use the task as the spec
    And neither includes the reference implementation or acceptance tests
