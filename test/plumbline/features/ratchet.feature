# plumbline-spec-sha256: c95a53ab56883ad577f879ff041a86db8941360a577e6bfcf0105ba1d5d2d1d4
Feature: Standard ratchet

  Scenario: Raise the coverage minimum
    Given a required coverage of 90 percent
    When the proposed minimum is 92 percent
    Then the change passes without approval

  Scenario: Remove a required behavior
    Given the standard requires both reading and writing a report
    When the proposed standard drops the write requirement
    Then the ratchet blocks the change and identifies the removed check

  Scenario: Match the exact approval
    Given a proposed change from 90 to 85 percent coverage
    When the reviewer supplies a reason and names the change
    Then approval for 80 percent fails
    And approval for 85 percent passes
