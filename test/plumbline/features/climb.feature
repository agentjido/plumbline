# plumbline-spec-sha256: 0c293a9d4d5a0274d0d056341f12b72f978cb1e49147d3bd9d203bf2f633d4d7
Feature: Next action

  Scenario: Select checks in declaration order
    Given failed coverage, formatting and compilation checks in that order
    When the maintainer asks for one action
    Then only coverage is selected
    And the full list keeps all three checks in declaration order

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
