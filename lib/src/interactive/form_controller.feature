Feature: Opening any form through the general form entry point
  As a publisher's tech team
  I want one entry point that opens the form of a creative, a lead form or a survey, with the controller I already know
  So that surveys open only in an app that declared them, and my lead-form integration keeps working unchanged

  # Rules: PC-BR-150, PC-BR-302, PC-BR-303, PC-BR-305, PC-BR-306, PC-BR-307, PC-BR-309, PC-BR-310, PC-BR-314, PC-BR-325.

  Scenario: A survey opens through the general entry point once the app declared surveys
    Given an app that has declared surveys on a device that hosts the form
    When it asks the general entry point for a survey creative's controller, full screen
    Then it gets an idle controller for that survey session, full screen

  Scenario: An app that has not declared surveys never gets a survey controller
    Given an app that hosts lead forms and has not declared surveys
    When it asks the general entry point for a survey creative's controller
    Then it gets none, and the log says the app has not declared that kind of form

  Scenario: The lead-form API never opens a survey
    Given an app that hosts lead forms and has declared surveys
    When it asks the lead-form API for a survey creative's controller
    Then it gets none

  Scenario: A lead form opens through the general entry point with the lead-form opt-in only
    Given an app that has declared surveys and does not host lead forms
    When it asks the general entry point for a lead form creative's controller, then turns lead forms on and asks again
    Then it gets none the first time and an idle controller for that lead form the second time

  Scenario: A lead creative the app built itself opens through the general entry point
    Given an app that hosts lead forms and builds a creative with only a Lead Generation descriptor
    When it asks the general entry point for that creative's controller
    Then it gets an idle controller for that lead form, as the lead-form API gives

  Scenario: A device without a secure form view gets no form controller
    Given an app that has declared surveys on a device without a secure form view
    When it asks the general entry point for a survey creative's controller
    Then it gets none, and the log says the device cannot host the secure form view

  Scenario: A creative without a usable form gets no controller and never throws
    Given an app that has declared surveys and hosts lead forms
    When it asks the general entry point for an ordinary creative, an unknown type and a survey with no launch link
    Then it gets none for each, and the log says the creative has no form this SDK can open

  Scenario: A survey asks the app for no values
    Given a survey controller in an app that declared surveys and has no value provider
    When the survey opens
    Then the app is asked for nothing, no prefill is sent, and the survey is ready to show

  Scenario: The submitted receipt reads as a response id
    Given a visible survey
    When the survey reports it was submitted
    Then the submitted state carries the survey's response id, also readable as its lead id

  Scenario: Withdrawing surveys closes the open surveys and keeps the lead forms
    Given an app with an open survey controller and an open lead form controller
    When it withdraws the survey declaration
    Then the survey controller is disposed and the lead form controller is not

  Scenario: Withdrawing lead forms keeps the open surveys
    Given an app with an open survey controller and an open lead form controller
    When it turns lead forms off
    Then the lead form controller is disposed and the survey controller is not

  Scenario: A change of signed-in user, or closing all forms, closes surveys too
    Given an app with an open survey controller and an open lead form controller for one user
    When another user signs in, or the app closes all forms on sign-out
    Then both controllers are disposed, so no one sees another person's saved answers
