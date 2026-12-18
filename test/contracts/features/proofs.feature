@covers:plumbline.proofs.I1
Feature: Each required case needs one passing test

  @scenario:identity
  Scenario: Keep the case identity when a test changes its name
    Given a scenario has a passing test
    When the maintainer renames the test or changes the execution order
    Then the scenario keeps its ID

  @scenario:inconclusive
  Scenario: Reject incomplete evidence
    Given a required scenario
    When its proof is missing, ambiguous, skipped or inconclusive
    Then the scenario cannot pass

  @scenario:absent_suite
  Scenario: Do not substitute the full suite
    Given a requirement has no behavior tests
    When Plumbline checks the requirement
    Then it reports the missing proof
    And it does not run unrelated tests

  @scenario:covenant
  Scenario: Keep independent obligations separate
    Given a local scenario and a separate Covenant obligation
    When only the local scenario has a passing test
    Then the Covenant obligation remains unverified
