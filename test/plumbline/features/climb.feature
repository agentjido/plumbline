# plumbline-spec-sha256: e5f870edd2c4c1039170d927e10c15e438568036b15e2d0df4dfdb35215e8872
Feature: Next action

  Scenario: Select requirements before goals
    Given a missed goal followed by two failed requirements
    When the maintainer asks for one action
    Then the first failed requirement comes first
    And the full list keeps both requirements ahead of the goal

  Scenario: Resolve a prerequisite first
    Given tests require successful compilation
    When compilation fails and then succeeds
    Then the first assessment offers only compilation
    And the next assessment offers the failing tests

  Scenario: Investigate missing evidence
    Given a required coverage check with no reading
    When the maintainer asks for the next action
    Then Plumbline requests an investigation
    And the action has no measured value
