@obligation:BR-001
Feature: An expired subscription permits collection and completion of existing work

  @scenario:accept-incoming-signals
  Scenario: Accept incoming signals
    Given the subscription has expired
    When an authenticated webhook arrives
    Then the service stores the signal

  @scenario:prevent-new-claims
  Scenario: Prevent new claims
    Given the subscription has expired
    And a signal is available
    When an agent requests a claim
    Then the service rejects the request
    And the signal stays available

  @scenario:complete-existing-work
  Scenario: Complete existing work
    Given an agent holds a claim
    When the subscription expires
    Then the agent can complete that claim
