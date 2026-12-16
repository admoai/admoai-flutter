Feature: An app prepares and opens a Lead Generation form through one controller
  As a publisher's tech team
  I want one controller per served Lead Generation creative that prepares the form in the background and opens it on tap
  So that the viewer gets the form quickly, once, inline or full-screen as my app chose

  The app still renders the creative and fires its impression and its one click. The controller
  never fires a click, never fetches another ad and never shows a stale form.

  Background:
    Given an app that opted in to Lead Generation
    And a served creative with a usable Lead Generation descriptor

  Scenario: an app that has not opted in gets no controller
    Given an app that has not opted in
    When it asks for a controller for the creative
    Then it gets none

  Scenario: an app on a device without the secure surface does not advertise Lead Generation
    Given a device that cannot host the secure form view
    When the app requests ads
    Then the request does not declare Lead Generation support

  Scenario: a creative without a usable descriptor gets no controller
    When the app asks for a controller for a creative whose experience is unsupported
    Then it gets none

  Scenario: the launch URL carries the instance and channel in its fragment and never the token
    When the app prepares the controller
    Then the form is loaded from the launch URL with the instance and the channel in the fragment only
    And the preparation token is not in the address

  Scenario: preparing loads the form hidden and stops before activation
    When the app prepares the controller
    And the form reports it is ready
    Then the controller is prepared
    And the form was told the app's presentation and the preparation token
    And nothing was activated

  Scenario: opening a prepared form activates it, prefills and makes it ready to show
    Given a prepared controller
    When the app opens it
    Then the form is activated
    And it receives a prefill
    And once the prefill is applied the controller is ready to show

  Scenario: a form becomes visible only when the app says it is on screen
    Given a controller ready to show
    When the app reports the form visible
    Then the controller is visible
    And the form was told it became visible once

  Scenario: tapping before preparation finished opens the form once it is ready
    Given a controller still preparing
    When the app opens it
    And the form reports it is ready
    Then the form is activated without a second load

  Scenario: preparing or opening twice never creates a second form
    When the app prepares the controller twice and opens it twice
    Then one form view was loaded
    And the form was activated once

  Scenario: hiding and showing again keeps the same form
    Given a visible controller
    When the app reports it hidden and then visible
    Then the same form view is kept
    And the form was told it became hidden and visible again

  Scenario: a preparation that expired never opens
    Given a controller whose preparation expired
    When the app opens it
    Then the controller is expired
    And nothing was sent to the form

  Scenario: a preparation that expires while the form is loading never opens
    Given a controller still preparing that the app opened before it expired
    When the form reports it is ready after the deadline
    Then the controller is expired
    And the form was never activated

  Scenario: a retryable preparation failure can be retried in the same view
    Given a controller whose preparation failed with a retryable error
    When the app retries
    Then the form is asked to prepare again in the same view

  Scenario: a retryable activation failure retries activation
    Given a controller whose activation failed with a retryable error
    When the app retries
    Then the form is asked to activate again

  Scenario: a failure that cannot be retried ends the controller
    When the form reports a fatal error
    Then the controller has failed without retry

  Scenario: the form reports a submission in progress and its outcome
    Given a visible controller
    When the form reports it is submitting and then submitted
    Then the controller goes through submitting to submitted

  Scenario: a failed submission keeps the same form for a retry
    Given a visible controller that is submitting
    When the form reports the submission failed and can be retried
    Then the controller is visible again with the same form view

  Scenario: the form asks to close
    Given a visible controller
    When the form asks to close
    Then the app's close callback is called with the controller

  Scenario: the system back goes back one stage inside the same form
    Given a visible controller
    When the viewer presses the system back
    Then the form received back with no stage
    And the controller still shows the same form, not reloaded

  Scenario: the system back is not handled before the form is visible
    Given a controller that is ready to show but not visible
    When the viewer presses the system back
    Then the controller does not handle it
    And nothing is sent to the form

  Scenario: the system back is ignored after the controller is disposed
    Given a visible controller
    When the app disposes it
    And the viewer presses the system back
    Then the controller does not handle it
    And nothing more is sent to the form

  Scenario: the form asks to close in answer to back
    Given a visible controller
    When the viewer presses the system back
    And the form answers with a request to close
    Then the app's close callback is called with the controller

  Scenario: the system back leaves a form the app has hidden to the app
    Given a visible controller
    When the app hides the form
    And the viewer presses the system back
    Then the controller does not handle it

  Scenario: the system back on a visible form goes to the form and does not leave the screen
    Given a visible controller shown by the form view on a screen the viewer opened
    When the viewer presses the system back
    Then the form received back
    And the screen is still showing

  Scenario: the system back on a form that is not visible leaves the screen
    Given a controller that is ready to show but not visible, shown by the form view on a screen the viewer opened
    When the viewer presses the system back
    Then nothing is sent to the form
    And the screen is closed

  Scenario: the privacy policy link goes to the app, never inside the form
    Given a visible controller
    When the form asks to open its privacy policy
    Then the app's link callback gets the privacy policy purpose and its URL

  Scenario: the website link is refused before a submission
    Given a visible controller
    When the form asks to open the website before submitting
    Then the app's link callback is not called

  Scenario: the website link goes to the app after a submission
    Given a submitted controller
    When the form asks to open the website
    Then the app's link callback gets the website purpose and its URL

  Scenario: a page that reloads after activation fails the controller
    Given a visible controller
    When the form reports it is ready again
    Then the controller has failed without retry

  Scenario: A form that is navigated away after it opened fails
    Given a visible controller
    When the form's page is blocked from navigating away
    Then the controller has failed without retry
    And the form's view is destroyed

  Scenario: a form whose web content stopped before it opened can be retried
    Given a prepared controller
    When the system stops the form's web content
    Then the controller has failed with a retryable renderer failure
    And retrying loads the form again on a new view

  Scenario: a form whose web content stopped after it opened fails without retry
    Given a visible controller
    When the system stops the form's web content
    Then the controller has failed without retry
    And the form's view is destroyed

  Scenario: a failure the contract marks final is never retryable
    Given a controller still preparing
    When the form reports a preparation failure the contract marks final, saying it can be retried
    Then the controller has failed without retry

  Scenario: a form the engine does not serve fails without retry
    Given a controller still preparing
    When the form's page answers 404 or another 4xx other than 408 and 429 before it reports ready
    Then the controller has failed without retry because the form is not available
    And the form's view is destroyed

  Scenario: a form page that errors before it reports ready can be retried
    Given a controller still preparing
    When the form's page answers 500, 429 or 408 or cannot be reached before it reports ready
    Then the controller has failed with a retryable temporary failure
    And retrying loads the form again on a new view

  Scenario: a load error after the form reported ready changes nothing
    Given a prepared controller
    When the form's page reports a load error
    Then the controller is still prepared

  Scenario: the system back follows the form's visibility while it is shown
    Given a visible controller shown by the form view on a screen the viewer opened
    When the app hides the form
    And the viewer presses the system back
    Then the screen is closed

  Scenario: disposing ends the form and ignores everything after
    Given a visible controller
    When the app disposes it
    And the form sends any message afterwards
    Then the form was told to dispose
    And the controller stays disposed
    And no app callback is called

  Scenario: a form disposed by a listener while it publishes stays disposed and sends nothing more
    Given a prepared controller whose app disposes it from a listener as soon as it starts over
    When the form's page reloads before activation
    Then the controller stays disposed
    And the form is told to dispose once and nothing else

  Scenario: a listener that shows the form as soon as it is ready to show sends became_visible once
    Given an activated controller whose app shows the form from a listener on ready to show
    When the form reports its prefill was applied
    Then the controller is visible
    And the form was told it became visible once

  Scenario: a prefill the app cannot send fails the form without retry
    Given an activated controller whose prefill is too large for the bridge
    When the form's prefill is sent
    Then the controller has failed without retry because of a bridge error
    And the form's view is destroyed

  Scenario: the controller's description never shows the preparation token
    Given a prepared controller
    When the app prints the controller or its state
    Then the preparation token does not appear

  Scenario: each form event activation authorized is reported once
    Given a controller activated with tracking URLs for form open, form start and website click
    When the form reports form open twice and form start once
    Then the form open URL and the form start URL were each fired once through the SDK's tracking transport

  Scenario: an event activation did not authorize is not reported
    Given a controller activated with a tracking URL for form open only
    When the form reports form start
    Then no tracking URL is fired

  Scenario: the creative's click is never fired by the form
    Given a visible controller
    When the form goes through open, start, submit and the website link
    Then the creative's impression and click URLs were never fired by the controller

  Scenario: a form event's tracking query never appears in the SDK's log
    Given an app with SDK logging on
    When a form event's tracking URL is fired
    Then the logged request shows no tracking query value

  Scenario: the page's own retry after a retryable failure continues the form
    Given a controller whose activation failed with a retryable error while it was shown
    When the page recovers by itself and reports the form activated
    Then the controller prefills the form and makes it ready to show

  Scenario: a tap after the deadline loads nothing and frees the form's place
    Given a prepared controller whose preparation has expired
    When the app opens it
    Then the controller has expired
    And the form's view is destroyed

  Scenario: expiry follows the server's clock, not the device's
    Given a response whose server time is behind the device clock by more than the form's life
    When the app opens the controller right away
    Then the form is activated

  Scenario: a website click is reported only when the link was handed to the app
    Given a visible controller that never saw a submission
    When the form asks to open the website and reports the website click
    Then the app is not asked to open it
    And no tracking URL is fired

  Scenario: a website click the page reports before the link is counted when the link reaches the app
    Given a visible controller whose form was submitted
    When the form reports the website click and then asks to open the website
    Then the website click is fired once, when the link reaches the app, as on iOS and Android

  Scenario: a page that misses a handshake deadline fails with a retryable error
    Given each handshake step of the contract pack
    When the page does not answer it within its deadline
    Then the controller has failed with the pack's retryable error
    And the form's view is destroyed

  Scenario: a retry after a missed deadline loads the form again and keeps the viewer's open
    Given a controller that missed the activation deadline after the viewer tapped
    When the app retries
    Then the form is loaded again
    And once it reports it is ready it is activated

  Scenario: a page whose bridge_ready is refused fails without retry
    When the page reports ready with a bridge version the SDK does not know
    Then the controller has failed without retry because of a bridge error
    And no deadline is left running

  Scenario: a tap after a retryable failure retries and opens the form
    Given a controller whose preparation failed with a retryable error
    When the app opens it
    Then the form is asked to prepare again
    And once it is prepared it is activated

  Scenario: a form whose web content stopped while activating opens after a retry
    Given a controller activating after the viewer's tap
    When the form's web content stops and the app retries
    Then once the form is prepared again it is activated

  Scenario: a navigation away before the form is ready fails without retry
    Given a controller still preparing
    When the form's page is navigated away
    Then the controller has failed without retry because the navigation was blocked

  Scenario: a controller that cannot be built is never handed out
    When the app asks for a controller for a creative the bridge cannot drive
    Then it gets none, and nothing is thrown

  Scenario: a form event beacon is tried three times
    Given a form event's tracking URL that the engine answers with a server error
    When the form reports the event
    Then the URL is requested at once, after one second and after two more
    And a client error is never retried

  Scenario: a handshake deadline counts only the time the app is in the foreground
    Given a controller waiting for the page to report ready
    When the app goes to the background for longer than the deadline and comes back
    Then the form has not failed
    And it fails only once the deadline has passed in the foreground

  Scenario: a ready form the app never shows fails retryably and shows again on retry
    Given a controller ready to show that the app has not shown
    When its view is on screen for the visible bound without the app showing it
    And time its view spent off screen does not count
    Then the controller has failed with a retryable error
    And a retry makes it ready to show again without loading the page again

  Scenario: a refused answer to the step in flight ends the form
    Given a controller waiting for the form's activation
    When the page answers with an activation the bridge refuses
    Then the controller has failed without retry because of a bridge error

  # Surveys (Preference Collector) on the same controller.
  # Rules: PC-BR-143, 145, 147, 150, 153, 162, 166, 167, 175, 185, 232–247, 309, 311–316; pre-mortem PM-13, PM-34.

  Scenario: a survey is ready to show once it is activated, with no prefill exchanged
    Given a prepared survey controller in an app with no value provider
    When the viewer taps and the survey page is activated
    Then the survey is ready to show and the app sent no prefill

  Scenario: a page that runs another kind of form is never shown
    Given a survey controller waiting for activation, and a lead controller waiting for activation
    When each page reports it runs the other kind of form
    Then both controllers have failed without retry because of a bridge error

  Scenario: a survey completes with its response id as the receipt
    Given a visible survey
    When the page reports the survey was submitted
    Then the submitted state carries the response id the page sent

  Scenario: a receipt of the other kind is refused and the form stays where it is
    Given a visible survey that is submitting, and a visible lead form that is submitting
    When the survey reports a lead id and the lead form reports a response id
    Then neither is submitted and both are still submitting
    And when each then reports a receipt of its own kind, each is submitted with it

  Scenario: each step reached is reported once with the URL its step event carried
    Given a visible survey whose page sent the URL of its first step, then that step again with another URL
    When the page reports the first step reached, twice
    Then the first URL is fired once, with no step added to it, and the repeated step's URL never

  Scenario: a step the SDK has no URL for is dropped, never fatal
    Given a visible survey whose page sent the URL of its first step
    When the page reports reaching another step
    Then nothing is fired and the survey is still visible

  Scenario: a new activation replaces the step URLs the page sent before
    Given an activated survey whose page sent a URL for its first step, and that was not shown in time
    When the page recovers, is activated again and sends a new URL for that step, and the survey is shown and reports the step twice
    Then the step fires once, with the URL of the new activation, never the replaced one

  Scenario: a lead form ignores step messages
    Given a visible lead form
    When the page sends a step URL and reports a step reached
    Then nothing is fired and the lead form is still visible

  Scenario: an expired survey preparation never opens
    Given a survey creative whose 15-minute preparation has expired
    When the viewer taps it, before or after it was prepared
    Then the survey is expired, nothing is activated, and the app requests a new ad

  Scenario: a survey not opened by its deadline ends by itself and the app is told
    Given a served survey the viewer has not tapped
    When its 15-minute preparation deadline passes
    Then the survey is expired without a tap, and a tap after that opens nothing and fires no click

  Scenario: a survey deadline that passes while the app is in the background ends it on return
    Given a served survey the viewer has not tapped, and the app goes to the background
    When the deadline passes before the app comes back, with no timer having run
    Then the survey is expired as soon as the app is in the foreground again

  Scenario: a survey whose activation was undone at its deadline still ends by itself
    Given a served survey the viewer tapped just before its deadline, still activating when the deadline passes
    When its page reloads before the survey opened, and nobody taps again
    Then the survey is expired without a tap

  Scenario: a survey whose activation failed at its deadline still ends by itself
    Given a served survey the viewer tapped just before its deadline, still activating when the deadline passes
    When the page reports the activation failed, retryably, and nobody taps again
    Then the survey is expired without a tap

  Scenario: a survey that ended by its deadline stops watching the app come back
    Given a served survey that expired by itself
    When the app goes to the background and comes back
    Then the survey no longer listens for it, so a survey the app never disposed can still be cleaned up

  Scenario: a survey this app opened reopens after its serve deadline, and the engine decides when it ends
    Given a survey the viewer opened, answered in part and closed
    When the app makes a new controller for the same creative 20 minutes after it was served
    Then the survey loads and opens again, with no timer of its own, and only the page's own expiry ends it

  Scenario: a survey never opened still ends at its serve deadline
    Given a survey this app served but never opened
    When the app makes a new controller for it 16 minutes after it was served
    Then the survey is expired, nothing loads, and the app requests a new ad

  Scenario: a change of signed-in user forgets which surveys were opened
    Given a survey the viewer opened and closed
    When the app closes every form for another user and makes a new controller for the same creative after its serve deadline
    Then the survey is expired, so the next person never sees saved answers

  Scenario: a survey closed for another user while its activation recovers is not remembered as opened
    Given a survey whose page recovers from a failed activation
    When the app closes every form for another user as the survey moves back to activating
    Then the survey is not remembered as opened, so its serve deadline still applies to a new controller

  Scenario: an app that withdraws surveys forgets which were opened
    Given a survey the viewer opened and closed
    When the app withdraws its survey declaration, declares it again, and makes a new controller for the same creative after its serve deadline
    Then the survey is expired

  Scenario: a Lead Generation form opened before still ends at its serve deadline
    Given a Lead Generation form the viewer opened and closed
    When the app makes a new controller for the same creative after its serve deadline
    Then the form is expired, as a Lead Generation form never reopens

  Scenario: a survey offline before it opens can be retried in the same session
    Given a prepared survey whose page cannot load because the device is offline
    When the viewer retries
    Then the survey loads again for the same form instance

  Scenario: a survey whose submission answer was lost can submit again in the same view
    Given a visible survey that is submitting
    When the page reports the submission failed and then submits again successfully
    Then the survey is submitted, with the same view and form instance

  Scenario: a survey hidden and shown again counts no second open
    Given a visible survey that reported its open
    When the app hides it and shows it again
    Then the form open is fired once

  Scenario: a survey whose web content stopped after it opened keeps nothing on the device
    Given a visible survey
    When its web content stops
    Then it fails without retry, its view is destroyed, and a new controller for the same creative opens the same form instance
