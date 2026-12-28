# plumbline-spec-sha256: b396bb0f0fad43a7ead8bb1121efe29f53a0dc600b4ca85d5d229420f1b5fb31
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
    Given a required check and a higher goal
    When the measurement is missing, below the minimum or at the minimum
    Then only a measured violation of the minimum calls for a required repair
    And work on the goal needs a request

  Scenario: Keep the consumer test independent
    Given a task for an external plugin
    When Plumbline prepares the two documentation variants
    Then both prompts use the task as the spec
    And neither includes the reference implementation or acceptance tests
