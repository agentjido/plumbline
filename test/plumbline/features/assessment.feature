# plumbline-spec-sha256: 5779d33a4ed3d4b5088aa3e9d080972ee28891d82c1eeb95f54d3cfb2e74f319
Feature: Package assessment

  Scenario: Distinguish the minimum from the goal
    Given a required coverage of 90 percent and a goal of 95 percent
    When coverage increases from 90 to 95 percent
    Then both readings pass CI
    And only the second reading meets every target

  Scenario: Reject coverage below the minimum
    Given a required coverage of 90 percent
    When tests pass with 89 percent coverage
    Then CI fails with a gap of one percentage point

  Scenario: Reject an expired reading
    Given a coverage reading of 100 percent with an expiry time
    When the assessment runs one second before expiry, at expiry and one second later
    Then both checks pass before expiry
    And both checks are unknown and CI fails at and after expiry
