Feature: Declaring surveys and reading the form a creative opens
  As a publisher's tech team
  I want my app to receive surveys only after I declare in one line that it shows them
  And to read every form a creative opens through one general descriptor
  So that upgrading the SDK changes nothing until I opt in, and my existing lead-form code keeps compiling and working

  # Rules: PC-BR-302, PC-BR-303, PC-BR-305, PC-BR-306, PC-BR-307, PC-BR-308, PC-BR-309, PC-BR-310, PC-BR-325.

  Scenario: An upgraded app that has not declared surveys sends today's request
    Given an app that hosts lead forms and has not declared surveys
    When the app requests ads
    Then the request says Lead Generation is supported exactly as before, with no list of types

  Scenario: An upgraded app with no forms at all still declares nothing
    Given an app that has declared neither lead forms nor surveys
    When the app requests ads
    Then the request carries no interactiveExperience field

  Scenario: An app that shows lead forms and surveys lists both types
    Given an app that hosts lead forms that can fill email and has declared surveys
    When the app requests ads
    Then the request lists the types lead_generation and preference_collector, with the key email

  Scenario: An app that shows surveys only lists surveys alone and offers no keys
    Given an app that has declared surveys and does not host lead forms
    When the app requests ads
    Then the request lists only the type preference_collector, with no keys

  Scenario: A device without a secure form view does not declare surveys
    Given an app that has declared surveys on a device without a secure form view
    When the app requests ads
    Then the request carries no interactiveExperience field

  Scenario: The survey declaration reads as off on a device that cannot host the form
    Given an app that has declared surveys on a device without a secure form view
    When the app reads whether surveys are enabled
    Then the SDK reports them disabled

  Scenario: An app that withdraws surveys stops listing them and keeps its lead forms
    Given an app that hosts lead forms and has declared surveys
    When it withdraws the survey declaration and requests ads
    Then the request says Lead Generation is supported exactly as before, with no list of types

  Scenario: The app can read back whether it declared surveys
    Given an app that has declared surveys
    When it withdraws the survey declaration
    Then the SDK reports surveys declared before and not declared after

  Scenario: An app that declared surveys without an API version is told surveys need 2025-11-01
    Given an app that has declared surveys and sets no API version
    When the app requests ads twice
    Then the SDK warns once that surveys are served only on 2025-11-01

  Scenario: An app with lead forms and surveys and no API version is told about both
    Given an app that hosts lead forms, has declared surveys and sets no API version
    When the app requests ads
    Then the SDK gives the lead-form warning and the survey warning

  Scenario: An app that declared surveys on an older API version is told surveys need 2025-11-01
    Given an app that has declared surveys and sets API version 2025-01-01
    When the app requests ads twice
    Then the SDK warns once that surveys are served only on 2025-11-01

  Scenario: An app that hosts lead forms on an older API version is told lead forms need 2025-11-01
    Given an app that hosts lead forms and sets API version 2025-01-01
    When the app requests ads
    Then the SDK gives the lead-form warning

  Scenario: An app on API version 2025-11-01 gets no API version warning
    Given an app that hosts lead forms, has declared surveys and sets API version 2025-11-01
    When the app requests ads
    Then the SDK gives neither warning

  Scenario: A survey creative reads as unsupported through the existing experience API
    Given a response with a survey creative
    When the app reads the creative
    Then its interactive experience is unsupported with type preference_collector

  Scenario: A survey creative carries its survey through the general form descriptor
    Given a response with a survey creative
    When the app reads the creative
    Then its form is a preference_collector form with the creative's form, version, session and expiry

  Scenario: A lead form creative carries the same form through the general form descriptor
    Given a response with a lead form creative
    When the app reads the creative
    Then its interactive experience is the lead form and its form is a lead_generation form with the same session

  Scenario: Unknown types and malformed survey details never break the response
    Given a response with an unknown type, a survey with no launch link, a survey with a plain-http link and an ordinary creative
    When the app reads the creatives
    Then every creative is read, none has a form, and the ordinary creative has no interactive experience
