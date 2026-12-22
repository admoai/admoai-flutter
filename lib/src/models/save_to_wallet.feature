Feature: An app declares that it shows Save to Wallet ads
  As a publisher's tech team
  I want these ads only after I declare, in one line, that my app shows them
  So that upgrading the SDK never changes what my viewers are shown, and no viewer is given an ad my app cannot open

  # The ad is an ordinary creative: the app opens its link in the system browser and fires the ad's
  # one click. The SDK has no wallet code and sends nothing about the pass.

  Scenario: Upgrading alone declares nothing
    Given an app that declared nothing
    When the app requests ads
    Then the request carries no interactiveExperience field

  Scenario: An app that declared only Save to Wallet lists it alone and offers no keys
    Given an app that declared Save to Wallet
    When the app requests ads
    Then the request lists only the type save_to_wallet, with no keys

  Scenario: A device without a secure form view still declares Save to Wallet
    Given an app that declared lead forms, surveys and Save to Wallet on a device without a secure form view
    When the app requests ads
    Then the request lists only the type save_to_wallet, with no keys

  Scenario: An app that also shows lead forms keeps receiving them
    Given an app that hosts lead forms that can fill email and declared Save to Wallet
    When the app requests ads
    Then the request lists the types lead_generation and save_to_wallet, with the key email

  Scenario: An app that declared everything lists everything
    Given an app that declared lead forms, surveys and Save to Wallet
    When the app requests ads
    Then the request lists the types lead_generation, preference_collector and save_to_wallet

  Scenario: Withdrawing the declaration returns to the lead-form request
    Given an app that hosts lead forms and declared Save to Wallet
    When it withdraws the declaration and requests ads
    Then the request says Lead Generation is supported exactly as before, with no list of types

  Scenario: An app on an older API version is told these ads need 2025-11-01
    Given an app that declared Save to Wallet with no API version, or with 2025-01-01
    When the app requests ads twice
    Then the SDK warns once that Save to Wallet ads are served only on 2025-11-01

  Scenario: The link of the ad reaches the app whole
    Given a decision with a Save to Wallet creative whose link has a part after "#"
    When the app reads the creative
    Then the link is the one the engine sent, including that part
    And the creative carries no form
