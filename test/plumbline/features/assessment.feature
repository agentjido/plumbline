# plumbline-spec-sha256: d927235d59cfbc24deb7201687517213cc3f0ea876466209fb3aa561732351c4
Feature: Package assessment

  Scenario: Apply the configured minimum
    Given coverage of 90 percent
    When the maintainer raises the minimum from 90 to 95 percent
    Then the first assessment passes with no gap
    And the second fails with a gap of five percentage points

  Scenario: Reject coverage below the minimum
    Given a required coverage of 90 percent
    When tests pass with 89 percent coverage
    Then CI fails with a gap of one percentage point

  Scenario: Reject an expired reading
    Given a coverage reading of 100 percent with an expiry time
    When the assessment runs one second before expiry, at expiry and one second later
    Then coverage passes before expiry
    And coverage is unknown and CI fails at and after expiry
