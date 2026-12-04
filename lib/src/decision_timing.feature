Feature: The SDK times each decision request and tells the engine on the answer's tracking events
  As a publisher's tech team
  I want the SDK to measure how long each decision request took on the network
  So that the platform can show a publisher operator where ad latency comes from, without my app doing anything

  The values are added by the SDK alone: the app calls the same methods as before. Nothing is
  logged, nothing is sent on an extra request, and no public type of the SDK changes.

  Background:
    Given an SDK instance whose decision requests are answered by a mock server

  # BR-1
  Scenario: the time is measured from handing the request over until the whole body is in memory
    Given the mock server sends the answer's body slowly, 300 ms after its first bytes
    When the app requests ads
    And the app fires the creative's impression
    Then the impression carries a latency of at least 300 ms

  # BR-1
  Scenario: whole milliseconds are rounded down and never negative
    Given two monotonic readings
    When the SDK turns them into milliseconds
    Then a fraction of a millisecond is dropped
    And a stop that is not after the start is zero

  # BR-2
  Scenario: an answer that did not decode carries nothing
    When the decision request gets an error status, a network error or a body that is not JSON
    Then the request fails as before
    And no answer is measured

  # BR-3
  Scenario: every answer gets its own lowercase UUID v4
    When the app requests ads twice
    Then each answer has a lowercase hyphenated UUID v4
    And the two ids differ

  # BR-4
  Scenario: every first-party event of an answer carries the same pair
    Given a served creative with impression, click, custom, video, completion, pin and slide events
    When the app fires each of them through the SDK's helpers
    Then every request carries sdk_decision_latency_ms and sdk_decision_request_id
    And the values are the same on all of them
    And the original characters of the URL, the token e included, are untouched

  # BR-4
  Scenario: the values go after the query and before a fragment, once
    Given tracking URLs with a query, without one, ending in ? or &, with a fragment
    And a URL whose query itself contains a ?
    And a URL that already carries one of the values, plain or percent-encoded
    When the SDK adds the values
    Then each is appended with the right separator
    And a ? inside the query is not taken for its start
    And the URL that already carried one is sent unchanged

  # BR-4
  Scenario: a malformed matched point never turns a good answer into an error
    Given an answer with one pin whose distance cannot be read and one normal creative
    When the app requests ads
    Then the answer is returned
    And the normal creative's events carry the pair

  # BR-4
  Scenario: a malformed pin next to a valid one skips only itself
    Given a creative with one pin whose distance cannot be read and a valid pin beside it
    When the app requests ads
    And the app fires the valid pin's view address by itself
    Then that beacon carries the pair

  # BR-4
  Scenario: every read of the matched points carries the pair
    Given a served Sponsored Pin creative
    When the app reads its matched points twice and edits a point's name in the raw contents
    Then each read holds its own objects, each carrying the pair
    And the edit is visible on the next read

  # BR-4
  Scenario: a pin or slide view is still reported once per response
    Given the app already reported a pin view and a slide view
    When the app reports them again
    Then nothing is sent

  # BR-5
  Scenario: a lead form event carries the answer's pair and how long the form took to load
    Given a lead form that came with an answer and became prepared 250 ms after its page load began
    When the form reports an event
    Then the event carries the answer's pair and sdk_form_load_latency_ms of 250

  # BR-5
  Scenario: a form load that restarts is measured from its latest start
    Given a form whose page failed to load and was loaded again
    When the page becomes prepared
    Then the form load time counts from the second load

  # BR-5
  Scenario: a form page that reloads itself before activation reports no form load value
    Given a form that became prepared, whose page then reloaded by itself and became prepared again
    When the form reports an event
    Then the event carries the pair without sdk_form_load_latency_ms

  # BR-5
  Scenario: a form that never reached prepared sends the pair without the form load value
    Given a lead form whose load time could not be measured
    When the form reports an event
    Then the event carries the pair only

  # BR-5
  Scenario: a form event is retried with the identical address
    Given a lead form event the engine first answers with a server error
    When the SDK retries it
    Then both attempts request the same URL, values included

  # BR-5
  Scenario: a form without a pair is reported as the page authorized it
    Given a lead form from a creative that was not measured
    When the form reports an event
    Then the URL is requested unchanged

  # BR-6
  Scenario: a URL the app fires by itself carries the pair of the one answer it came from
    Given a URL served by exactly one recent answer
    When the app calls fireTracking with it
    Then the pair of that answer is added

  # BR-6
  Scenario: a URL the SDK does not know, or two answers share, is fired as given
    Given a URL no answer served, and a URL two answers served
    When the app calls fireTracking with each
    Then neither carries a value

  # BR-6
  Scenario: a remembered URL expires after 30 minutes
    Given a URL remembered 30 minutes ago
    When it is looked up just under and just over 30 minutes
    Then it is found, then it is not

  # BR-6
  Scenario: each answer's association with a URL expires on its own
    Given a URL served by an answer 20 minutes after another answer served it too
    When it is looked up at minute 25, 31 and 51
    Then it is not found at 25, found with the later answer's pair at 31, not found at 51

  # BR-6
  Scenario: the clock of the remembered URLs never changes time base
    Given the device clock that counts sleep stops answering after URLs were remembered
    When a remembered URL is looked up and another answer is remembered
    Then nothing is found and nothing new is remembered

  # BR-6
  Scenario: only the last 1,000 URLs are remembered
    Given more than 1,000 URLs from recent answers
    When the oldest is looked up
    Then it is not found and the newest is

  # BR-6
  Scenario: disposing the SDK forgets every remembered URL association
    Given an answer whose URL fireTracking knew
    When the app disposes the SDK
    Then the SDK no longer holds any URL association from that answer

  # BR-7
  Scenario: third-party trackers, exported requests and the decision request carry nothing
    Given a served creative with third-party trackers
    When the app fires its impression and click and exports a decision request
    Then the third-party URLs are requested unchanged
    And the exported request holds no timing value

  # BR-13
  Scenario: nothing about the timing is ever logged or printed
    When the app fires events, some of which fail to send
    Then no log record holds a value, a parameter name or an id
    And printing a model or the pair does not show them

  # Public API
  Scenario: the models are equal whatever their pair
    Given a model that was given a pair
    Then its equality and hash code are what they were before
