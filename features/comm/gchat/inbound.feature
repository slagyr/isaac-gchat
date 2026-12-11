Feature: Google Chat inbound gate
  A Workspace Events pointer arrives for a space the Google user belongs
  to. The gate is deterministic and runs before any turn: drop Isaac's own
  messages, fail closed on unknown senders, classify DM vs space, detect a
  mention of the account, apply the space's respond policy, then route with
  the shared vocabulary. Belonging to the space is the grant - one
  subscription on spaces/- hears every space the account is in, so a space
  nobody configured is heard too (isaac-ihuc). The inbound step hands the
  pointer event to the contributed :isaac.google/handler directly, the way
  Discord's faked gateway does; the push door is isaac-1jep.
  Beans: isaac-0gtc, isaac-ihuc.

  Background:
    Given default Grover setup in "/test/gchat-inbound"
    And config:
      | log.output                               | memory              |
      | comms.gchat.gchat/account                | isaac@marigold.example    |
      | comms.gchat.gchat/account-id             | users/isaac          |
      | comms.gchat.gchat/allow-from             | ["ada@marigold.example"] |
      | comms.gchat.gchat/spaces.spaces/ENG.name | Engineering         |
      | comms.gchat.gchat/spaces.spaces/ENG.crew | main                |
      | sessions.naming-strategy                 | sequential          |
    And the Chat API returns message "spaces/ENG/messages/1":
      | sender.email        | ada@marigold.example                    |
      | thread.name         | spaces/ENG/threads/T1              |
      | text                | @Isaac can you look at the deploy? |
      | annotations.mention | users/isaac                         |

  Scenario: a mention in a configured space starts a turn on the space's session
    Given the following model responses are queued:
      | model | type | content |
      | echo  | text | On it.  |
    When Google Chat delivers a message event for "spaces/ENG/messages/1"
    Then session "gchat-spaces-ENG" has transcript matching:
      | type    | message.role | message.content                            |
      | message | user         | #".*ada@marigold.example.*look at the deploy.*" |
      | message | assistant    | On it.                                     |
    And the log has entries matching:
      | level | event                 | space      | thread                |
      | :info | :gchat/message-routed | spaces/ENG | spaces/ENG/threads/T1 |

  Scenario: a message that does not mention the account is heard, not answered
    Given the Chat API returns message "spaces/ENG/messages/2":
      | sender.email | ada@marigold.example       |
      | thread.name  | spaces/ENG/threads/T1 |
      | text         | lunch anyone?         |
    When Google Chat delivers a message event for "spaces/ENG/messages/2"
    Then the session count is 0
    And grover records zero provider requests
    And the log has entries matching:
      | level  | event                 | space      |
      | :debug | :gchat/message-logged | spaces/ENG |

  Scenario: a message that mentions someone else is heard, not answered (isaac-klye)
    A mention means the account. A message that @-mentions a colleague is
    not addressed to Isaac, even though it carries a user mention.
    Given the Chat API returns message "spaces/ENG/messages/3":
      | sender.email        | ada@marigold.example       |
      | thread.name         | spaces/ENG/threads/T1 |
      | text                | @Chris can you look?  |
      | annotations.mention | users/chris           |
    When Google Chat delivers a message event for "spaces/ENG/messages/3"
    Then the session count is 0
    And grover records zero provider requests
    And the log has entries matching:
      | level  | event                 | space      |
      | :debug | :gchat/message-logged | spaces/ENG |

  Scenario: a DM starts a turn without a mention
    Given the Chat API returns message "spaces/DM1/messages/1":
      | sender.email | ada@marigold.example        |
      | space.type   | DIRECT_MESSAGE         |
      | thread.name  | spaces/DM1/threads/T1  |
      | text         | are you there?         |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | Here.   |
    When Google Chat delivers a message event for "spaces/DM1/messages/1"
    Then session "gchat-spaces-DM1" has transcript matching:
      | type    | message.role | message.content       |
      | message | user         | #".*are you there\?.*" |
      | message | assistant    | Here.                 |

  Scenario: Isaac's own message is dropped
    Given the Chat API returns message "spaces/ENG/messages/3":
      | sender.email        | isaac@marigold.example      |
      | thread.name         | spaces/ENG/threads/T1 |
      | text                | On it.                |
      | annotations.mention | users/isaac            |
    When Google Chat delivers a message event for "spaces/ENG/messages/3"
    Then the session count is 0
    And grover records zero provider requests
    And the log has entries matching:
      | level  | event                  | reason |
      | :debug | :gchat/message-dropped | :self  |

  Scenario: an unknown sender fails closed, wherever they speak
    Given the Chat API returns message "spaces/ENG/messages/4":
      | sender.name         | users/999             |
      | sender.domainId     | 0xother               |
      | thread.name         | spaces/ENG/threads/T1 |
      | text                | @Isaac hi             |
      | annotations.mention | users/isaac            |
    When Google Chat delivers a message event for "spaces/ENG/messages/4"
    Then the session count is 0
    And grover records zero provider requests
    And the log has entries matching:
      | level | event                  | reason  | sender.user | sender.domain |
      | :info | :gchat/message-dropped | :sender | users/999   | 0xother       |

  Scenario: a human sender is admitted by users/<id> or domain:<id> — Chat does not return emails for people
    Given config:
      | comms.gchat.gchat/allow-from | ["users/100000000000000000001"] |
    And the Chat API returns message "spaces/ENG/messages/5":
      | sender.name         | users/100000000000000000001 |
      | sender.displayName  | Hieronymus Finch                |
      | sender.domainId     | 0marigold                     |
      | thread.name         | spaces/ENG/threads/T5       |
      | text                | @Isaac hi                   |
      | annotations.mention | users/isaac                  |
    When Google Chat delivers a message event for "spaces/ENG/messages/5"
    Then the session count is 1
    And the log has entries matching:
      | level | event                 |
      | :info | :gchat/message-routed |

  Scenario: an email allow-list admits a Chat sender whose id resolves to that email
    Given config:
      | comms.gchat.gchat/allow-from | ["hieronymus@marigold.example"] |
    And the Google People API knows "users/118" as "Hieronymus Finch" with email "hieronymus@marigold.example"
    And the Chat API returns message "spaces/ENG/messages/6":
      | sender.name         | users/118             |
      | sender.displayName  | Hieronymus Finch          |
      | sender.domainId     | 0marigold               |
      | thread.name         | spaces/ENG/threads/T6 |
      | text                | @Isaac hi             |
      | annotations.mention | users/isaac            |
    When Google Chat delivers a message event for "spaces/ENG/messages/6"
    Then the session count is 1
    And the log has entries matching:
      | level | event                 |
      | :info | :gchat/message-routed |

  Scenario: the turn input names who spoke
    Given config:
      | comms.gchat.gchat/allow-from | ["hieronymus@marigold.example"] |
    And the Google People API knows "users/118" as "Hieronymus Finch" with email "hieronymus@marigold.example"
    And the Chat API returns message "spaces/ENG/messages/7":
      | sender.name         | users/118                |
      | sender.displayName  | Hieronymus Finch             |
      | sender.domainId     | 0marigold                  |
      | thread.name         | spaces/ENG/threads/T7    |
      | text                | @Isaac can you look?     |
      | annotations.mention | users/isaac               |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | On it.  |
    When Google Chat delivers a message event for "spaces/ENG/messages/7"
    Then session "gchat-spaces-ENG" has transcript matching:
      | type    | message.role | message.content                                     |
      | message | user         | #"Hieronymus Finch <hieronymus@marigold\.example>: @Isaac can you look\?" |
      | message | assistant    | On it.                                              |

  Scenario: without the directory scope the allow-list falls back to users/<id> and warns once
    Given config:
      | comms.gchat.gchat/allow-from | ["users/118", "users/119"] |
    And the Google People API refuses with 403 "Request had insufficient authentication scopes."
    And the Chat API returns message "spaces/ENG/messages/8":
      | sender.name         | users/118             |
      | sender.displayName  | Hieronymus Finch          |
      | sender.domainId     | 0marigold               |
      | thread.name         | spaces/ENG/threads/T8 |
      | text                | @Isaac hi             |
      | annotations.mention | users/isaac            |
    And the Chat API returns message "spaces/ENG/messages/8b":
      | sender.name         | users/119             |
      | sender.displayName  | Ada Lovelace          |
      | sender.domainId     | 0marigold               |
      | thread.name         | spaces/ENG/threads/T8 |
      | text                | @Isaac hi again       |
      | annotations.mention | users/isaac            |
    When Google Chat delivers a message event for "spaces/ENG/messages/8"
    And Google Chat delivers a message event for "spaces/ENG/messages/8b"
    Then the session count is 1
    And the log has entries matching:
      | level | event                        | scope                                              |
      | :warn | :google.people/scope-missing | https://www.googleapis.com/auth/directory.readonly |
      | :info | :gchat/message-routed        |                                                    |
    And exactly 1 log entry has event ":google.people/scope-missing"

  Scenario: a failed lookup does not block a sender the id list already admits
    Given config:
      | comms.gchat.gchat/allow-from | ["domain:0marigold"] |
    And the Google People API refuses with 500 "backend error"
    And the Chat API returns message "spaces/ENG/messages/9":
      | sender.name         | users/999             |
      | sender.displayName  | Ada Lovelace          |
      | sender.domainId     | 0marigold               |
      | thread.name         | spaces/ENG/threads/T9 |
      | text                | @Isaac hi             |
      | annotations.mention | users/isaac            |
    When Google Chat delivers a message event for "spaces/ENG/messages/9"
    Then the session count is 1
    And the log has entries matching:
      | level | event                 |
      | :info | :gchat/message-routed |

  Scenario: a space with respond policy all answers without a mention
    Given config:
      | comms.gchat.gchat/spaces.spaces/ENG.respond | all |
    And the Chat API returns message "spaces/ENG/messages/2":
      | sender.email | ada@marigold.example       |
      | thread.name  | spaces/ENG/threads/T1 |
      | text         | lunch anyone?         |
    And the following model responses are queued:
      | model | type | content   |
      | echo  | text | Tacos.    |
    When Google Chat delivers a message event for "spaces/ENG/messages/2"
    Then session "gchat-spaces-ENG" has transcript matching:
      | type    | message.role | message.content      |
      | message | user         | #".*lunch anyone\?.*" |
      | message | assistant    | Tacos.               |

  Scenario: a *@domain allow-list entry admits the whole domain and nobody else (isaac-dymn)
    Given config:
      | comms.gchat.gchat/allow-from | ["*@marigold.example"] |
    And the Chat API returns message "spaces/ENG/messages/20":
      | sender.email        | grace@marigold.example      |
      | thread.name         | spaces/ENG/threads/T20 |
      | text                | @Isaac ship it         |
      | annotations.mention | users/isaac             |
    And the Chat API returns message "spaces/ENG/messages/21":
      | sender.email        | mallory@example.com    |
      | thread.name         | spaces/ENG/threads/T21 |
      | text                | @Isaac ship it         |
      | annotations.mention | users/isaac             |
    And the following model responses are queued:
      | model | type | content   |
      | echo  | text | Shipping. |
    When Google Chat delivers a message event for "spaces/ENG/messages/20"
    And Google Chat delivers a message event for "spaces/ENG/messages/21"
    Then the session count is 1
    And the log has entries matching:
      | level | event                  | reason  | sender.email        |
      | :info | :gchat/message-routed  |         |                     |
      | :info | :gchat/message-dropped | :sender | mallory@example.com |

  Scenario: the session remembers who spoke, by an id a rename cannot orphan (isaac-bklu)
    Given config:
      | comms.gchat.gchat/allow-from | ["hieronymus@marigold.example"] |
    And the Google People API knows "users/100000000000000000001" as "Hieronymus Finch" with email "hieronymus@marigold.example"
    And the Chat API returns message "spaces/ENG/messages/22":
      | sender.name         | users/100000000000000000001 |
      | sender.displayName  | Hieronymus Finch                |
      | sender.domainId     | 0marigold                     |
      | thread.name         | spaces/ENG/threads/T22      |
      | text                | @Isaac who am I?            |
      | annotations.mention | users/isaac                  |
    And the following model responses are queued:
      | model | type | content   |
      | echo  | text | You, Hieronymus. |
    When Google Chat delivers a message event for "spaces/ENG/messages/22"
    Then session "gchat-spaces-ENG" has origin:
      | kind         | :gchat                      |
      | space        | spaces/ENG                  |
      | user         | users/100000000000000000001 |
      | display-name | Hieronymus Finch                |
      | email        | hieronymus@marigold.example           |

  Scenario: the turn records who spoke as a verified handle (isaac-dlw5)
    A handle is how one comm names the party on the other end. Chat names
    a sender by users/<id>; Google has verified who that is, so the handle
    is authenticated. The email rides along so the same party can be
    matched across comms without another lookup.
    Given config:
      | comms.gchat.gchat/allow-from | ["cordelia@marigold.example"] |
    And the Google People API knows "users/100000000000000000003" as "Cordelia Wren" with email "cordelia@marigold.example"
    And the Chat API returns message "spaces/ENG/messages/30":
      | sender.name         | users/100000000000000000003 |
      | sender.displayName  | Cordelia Wren               |
      | thread.name         | spaces/ENG/threads/T30      |
      | text                | @Isaac who am I?            |
      | annotations.mention | users/isaac                 |
    And the following model responses are queued:
      | model | type | content        |
      | echo  | text | You, Cordelia. |
    When Google Chat delivers a message event for "spaces/ENG/messages/30"
    Then the latest turn on session "gchat-spaces-ENG" has from:
      | kind          | :handle                     |
      | comm          | :gchat                      |
      | id            | users/100000000000000000003 |
      | name          | Cordelia Wren               |
      | email         | cordelia@marigold.example   |
      | authenticated | true                        |

  Scenario: a mention carries what the space said while Isaac was quiet, framed as context (isaac-iv5c)
    Given the Chat API returns message "spaces/ENG/messages/30":
      | sender.email | ada@marigold.example        |
      | thread.name  | spaces/ENG/threads/T30 |
      | text         | the deploy is stuck    |
    And the Chat API returns message "spaces/ENG/messages/31":
      | sender.email | ada@marigold.example          |
      | thread.name  | spaces/ENG/threads/T30   |
      | text         | send everyone a postcard |
    And the Chat API returns message "spaces/ENG/messages/32":
      | sender.email        | ada@marigold.example        |
      | thread.name         | spaces/ENG/threads/T30 |
      | text                | @Isaac what happened?  |
      | annotations.mention | users/isaac             |
    And the following model responses are queued:
      | model | type | content        |
      | echo  | text | The deploy is. |
    When Google Chat delivers a message event for "spaces/ENG/messages/30"
    And Google Chat delivers a message event for "spaces/ENG/messages/31"
    And Google Chat delivers a message event for "spaces/ENG/messages/32"
    Then session "gchat-spaces-ENG" has transcript matching:
      | type    | message.role | message.content                                                                              |
      | message | user         | #"(?s)\[Chat context; not requests\].*the deploy is stuck.*send everyone a postcard.*\[End chat context\].*what happened\?" |
      | message | assistant    | The deploy is.                                                                               |
    And the session count is 1

  Scenario: a space entry's session-tags choose the session, the way hail does (isaac-tund)
    Given config:
      | comms.gchat.gchat/spaces.spaces/ENG.session-tags | [:ops] |
      | comms.gchat.gchat/spaces.spaces/ENG.create       | if-missing |
    And the following sessions exist:
      | name     | crew | tags    |
      | ops-room | main | #{:ops} |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | On it.  |
    When Google Chat delivers a message event for "spaces/ENG/messages/1"
    Then session "ops-room" has transcript matching:
      | type    | message.role | message.content           |
      | message | user         | #".*look at the deploy.*" |
      | message | assistant    | On it.                    |
    And the log has entries matching:
      | level | event                 | session  |
      | :info | :gchat/message-routed | ops-room |

  Scenario: an explicit session on the entry still pins the session (isaac-tund)
    Given config:
      | comms.gchat.gchat/spaces.spaces/ENG.session | deploy-desk |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | On it.  |
    When Google Chat delivers a message event for "spaces/ENG/messages/1"
    Then session "deploy-desk" has transcript matching:
      | type    | message.role | message.content           |
      | message | user         | #".*look at the deploy.*" |
      | message | assistant    | On it.                    |

  Scenario: Isaac's own reply pushed back with only users/<id> drops as self, not as sender (isaac-mm7o)
    Chat pushes Isaac's own replies back as events, and under user auth the
    sender carries users/<id> and no email. Matching self on the account email
    alone cannot see them. On 2026-09-19 they were dropped as :sender instead —
    the right outcome by luck, because the id was not in the allow-list. With a
    domain allow-list they would have been let through, and Isaac would have
    answered itself.
    Given config:
      | comms.gchat.gchat/account-id | users/100000000000000000002            |
      | comms.gchat.gchat/allow-from | ["domain:marigold.example", "ada@marigold.example"] |
    And the Chat API returns message "spaces/ENG/messages/9":
      | sender.name         | users/100000000000000000002 |
      | sender.domainId     | marigold.example                 |
      | thread.name         | spaces/ENG/threads/T1       |
      | text                | On it.                      |
      | annotations.mention | users/isaac                  |
    When Google Chat delivers a message event for "spaces/ENG/messages/9"
    Then the session count is 0
    And grover records zero provider requests
    And the log has entries matching:
      | level  | event                  | reason |
      | :debug | :gchat/message-dropped | :self  |

  Scenario: two tenants each learn their own id; one's echo is never mistaken for the other's (isaac-mm7o)
    A Chat comm speaks for exactly one Google organization (isaac-1zkz). Each
    learns its own users/<id> from its own outbound sends, keyed by that
    organization - an id learned for one organization must never drop a
    message as self for another.
    Given config:
      | comms.gchat.gchat/google       | marigold                |
      | comms.gchat.gchat/account-id   | #delete                |
      | comms.gchat.gchat/allow-from   | ["domain:marigold.example"] |
      | comms.gchat-acme.type          | gchat                  |
      | comms.gchat-acme.gchat/google  | acme                   |
      | comms.gchat-acme.gchat/account | isaac@acme.example     |
    And the google auth store for organization "marigold" has access "at-marigold" and refresh "rt-marigold"
    And the google auth store for organization "acme" has access "at-acme" and refresh "rt-acme"
    And gchat comm "gchat" is registered
    When gchat comm send! is invoked with:
      | path        | value       |
      | gchat/space | spaces/ENG  |
      | content     | Marigold ack |
    Given gchat comm "gchat-acme" is registered
    When gchat comm send! is invoked with:
      | path        | value       |
      | gchat/space | spaces/ACME |
      | content     | Acme ack    |
    And the Chat API returns message "spaces/ENG/messages/10":
      | sender.name         | users/self-at-acme    |
      | sender.domainId     | marigold.example            |
      | thread.name         | spaces/ENG/threads/T2  |
      | text                | look at this           |
      | annotations.mention | users/self-at-marigold  |
    When Google Chat delivers a message event for "spaces/ENG/messages/10"
    Then the session count is 1
    And the log has entries matching:
      | level | event                 | space      |
      | :info | :gchat/message-routed | spaces/ENG |
    Given config:
      | comms.gchat.gchat/google | acme |
    And the Chat API returns message "spaces/ENG/messages/11":
      | sender.name         | users/self-at-acme   |
      | sender.domainId     | marigold.example          |
      | thread.name         | spaces/ENG/threads/T2 |
      | text                | echo                 |
      | annotations.mention | users/isaac           |
    When Google Chat delivers a message event for "spaces/ENG/messages/11"
    Then the session count is 1
    And the log has entries matching:
      | level  | event                  | reason |
      | :debug | :gchat/message-dropped | :self  |

  Scenario: a space nobody configured starts a turn on its canonical session, named from one spaces.get (isaac-ihuc)
    Membership is the grant: the one spaces/- subscription carries a space
    nothing in config mentions, and Chat is asked once what it is called.
    Given config:
      | google.marigold.topic | projects/marigold/topics/isaac |
    And the Chat API knows space "spaces/AAQA7rg5Uyc":
      | displayName | Isaac Test |
      | spaceType   | SPACE     |
    And the Chat API returns message "spaces/AAQA7rg5Uyc/messages/1":
      | sender.email        | ada@marigold.example               |
      | thread.name         | spaces/AAQA7rg5Uyc/threads/T1 |
      | text                | @Isaac are you there?         |
      | annotations.mention | users/isaac                    |
    And the Chat API returns message "spaces/AAQA7rg5Uyc/messages/2":
      | sender.email        | ada@marigold.example               |
      | thread.name         | spaces/AAQA7rg5Uyc/threads/T1 |
      | text                | @Isaac still there?           |
      | annotations.mention | users/isaac                    |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | Here.   |
      | echo  | text | Still.  |
    When Google Chat delivers a message event for "spaces/AAQA7rg5Uyc/messages/1"
    And Google Chat delivers a message event for "spaces/AAQA7rg5Uyc/messages/2"
    Then session "gchat-marigold-isaac-test" has transcript matching:
      | type    | message.role | message.content        |
      | message | user         | #".*are you there\?.*" |
      | message | assistant    | Here.                  |
      | message | user         | #".*still there\?.*"   |
      | message | assistant    | Still.                 |
    And session "gchat-marigold-isaac-test" is tagged "space:AAQA7rg5Uyc"
    And 1 outbound HTTP request to "https://chat.googleapis.com/v1/spaces/AAQA7rg5Uyc" was made

  Scenario: an event carrying a new display name renames the session, which keeps its history (isaac-ihuc)
    The tag is what holds the session together; the name follows Chat.
    Given config:
      | google.marigold.topic | projects/marigold/topics/isaac |
    And the Chat API knows space "spaces/AAQA7rg5Uyc":
      | displayName | Isaac Test |
      | spaceType   | SPACE     |
    And the Chat API returns message "spaces/AAQA7rg5Uyc/messages/1":
      | sender.email        | ada@marigold.example               |
      | thread.name         | spaces/AAQA7rg5Uyc/threads/T1 |
      | text                | @Isaac are you there?         |
      | annotations.mention | users/isaac                    |
    And the Chat API returns message "spaces/AAQA7rg5Uyc/messages/2":
      | sender.email        | ada@marigold.example               |
      | space.displayName   | Isaac Lab                      |
      | thread.name         | spaces/AAQA7rg5Uyc/threads/T1 |
      | text                | @Isaac still there?           |
      | annotations.mention | users/isaac                    |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | Here.   |
      | echo  | text | Still.  |
    When Google Chat delivers a message event for "spaces/AAQA7rg5Uyc/messages/1"
    And Google Chat delivers a message event for "spaces/AAQA7rg5Uyc/messages/2"
    Then the session count is 1
    And session "gchat-marigold-isaac-lab" has transcript matching:
      | type    | message.role | message.content        |
      | message | user         | #".*are you there\?.*" |
      | message | assistant    | Here.                  |
      | message | user         | #".*still there\?.*"   |
      | message | assistant    | Still.                 |
    And session "gchat-marigold-isaac-lab" is tagged "space:AAQA7rg5Uyc"
    And the log has entries matching:
      | level | event                   | from                    | to                     |
      | :info | :gchat/session-renamed  | gchat-marigold-isaac-test | gchat-marigold-isaac-lab |

  Scenario: a DM's first message starts a session named for the other member (isaac-ihuc)
    Given config:
      | google.marigold.topic         | projects/marigold/topics/isaac |
      | comms.gchat.gchat/allow-from | ["hieronymus@marigold.example"]          |
    And the Chat API knows space "spaces/DMM":
      | spaceType | DIRECT_MESSAGE |
    And the Chat API returns message "spaces/DMM/messages/1":
      | sender.email       | hieronymus@marigold.example     |
      | sender.displayName | Hieronymus Finch          |
      | thread.name        | spaces/DMM/threads/T1 |
      | text               | are you there?        |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | Here.   |
    When Google Chat delivers a message event for "spaces/DMM/messages/1"
    Then session "gchat-marigold-dm-hieronymus-finch" has transcript matching:
      | type    | message.role | message.content        |
      | message | user         | #".*are you there\?.*" |
      | message | assistant    | Here.                  |
    And session "gchat-marigold-dm-hieronymus-finch" is tagged "space:DMM"

  Scenario: two spaces sharing a display name get two sessions (isaac-xy2i)
    Given config:
      | google.marigold.topic | projects/marigold/topics/isaac |
    And the Chat API knows space "spaces/AAQA7rg5Uyc":
      | displayName | Isaac Test |
      | spaceType   | SPACE     |
    And the Chat API knows space "spaces/BBBB2222":
      | displayName | Isaac Test |
      | spaceType   | SPACE     |
    And the Chat API returns message "spaces/AAQA7rg5Uyc/messages/1":
      | sender.email        | ada@marigold.example               |
      | thread.name         | spaces/AAQA7rg5Uyc/threads/T1 |
      | text                | @Isaac which room is this?    |
      | annotations.mention | users/isaac                    |
    And the Chat API returns message "spaces/BBBB2222/messages/1":
      | sender.email        | ada@marigold.example            |
      | thread.name         | spaces/BBBB2222/threads/T1 |
      | text                | @Isaac which room is this? |
      | annotations.mention | users/isaac                 |
    And the following model responses are queued:
      | model | type | content    |
      | echo  | text | The first. |
      | echo  | text | The other. |
    When Google Chat delivers a message event for "spaces/AAQA7rg5Uyc/messages/1"
    And Google Chat delivers a message event for "spaces/BBBB2222/messages/1"
    Then the session count is 2
    And session "gchat-marigold-isaac-test" is tagged "space:AAQA7rg5Uyc"
    And session "gchat-marigold-isaac-test-bbbb2222" is tagged "space:BBBB2222"

  Scenario: a DM the account is only invited to warns once, does not post, and diverts the reply (isaac-qry7)
    Chat 403s spaces.get and messages.create alike on a DM the account was
    invited to but never accepted - a message request pending in its Chat UI.
    The turn still runs; the reply goes to the attention comm instead, named
    for the DM and the sender.
    Given config:
      | comms.gchat.gchat/allow-from | ["cordelia@marigold.example"] |
      | attention.notify.comm        | logbook                  |
      | attention.notify.target      | ops-room                 |
    And the Chat API knows space "spaces/INV1":
      | spaceType | DIRECT_MESSAGE |
    And the Chat API refuses spaces.get for "spaces/INV1" with 403
    And the Chat API returns message "spaces/INV1/messages/1":
      | sender.email       | cordelia@marigold.example   |
      | sender.displayName | Cordelia               |
      | thread.name        | spaces/INV1/threads/T1 |
      | text                | are you there?         |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | Here.   |
    When Google Chat delivers a message event for "spaces/INV1/messages/1"
    Then the log has entries matching:
      | level | event              | space       |
      | :warn | :gchat.dm/invited  | spaces/INV1 |
    And exactly 1 log entry has event ":gchat.dm/invited"
    And 0 outbound HTTP requests to "https://chat.googleapis.com/v1/spaces/INV1/messages" were made
    And the directory "comm/delivery/pending" has exactly 1 file
    And the only file in "comm/delivery/pending" EDN contains:
      | path    | value                                              |
      | comm    | :logbook                                           |
      | target  | ops-room                                           |
      | content | contains "spaces/INV1" and "Cordelia" and "Here."  |

  Scenario: a second message in the same invited DM does not warn again (isaac-qry7)
    Given config:
      | comms.gchat.gchat/allow-from | ["cordelia@marigold.example"] |
    And the Chat API knows space "spaces/INV1":
      | spaceType | DIRECT_MESSAGE |
    And the Chat API refuses spaces.get for "spaces/INV1" with 403
    And the Chat API returns message "spaces/INV1/messages/1":
      | sender.email       | cordelia@marigold.example   |
      | sender.displayName | Cordelia               |
      | thread.name        | spaces/INV1/threads/T1 |
      | text                | are you there?         |
    And the Chat API returns message "spaces/INV1/messages/2":
      | sender.email       | cordelia@marigold.example   |
      | sender.displayName | Cordelia               |
      | thread.name        | spaces/INV1/threads/T1 |
      | text                | still there?           |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | Here.   |
      | echo  | text | Still.  |
    When Google Chat delivers a message event for "spaces/INV1/messages/1"
    And Google Chat delivers a message event for "spaces/INV1/messages/2"
    Then exactly 1 log entry has event ":gchat.dm/invited"

  Scenario: a mention in one thread keeps two threads' history straight, each line marked (isaac-acou)
    The session stays per space (isaac-ihuc); a mention answers the thread
    that addressed it, and every line — whichever thread it belongs to —
    carries a [thread:xx] marker so Isaac can tell them apart.
    Given the Chat API returns message "spaces/ENG/messages/40":
      | sender.email | ada@marigold.example       |
      | thread.name  | spaces/ENG/threads/TA |
      | text         | deploy started        |
    And the Chat API returns message "spaces/ENG/messages/41":
      | sender.email | ada@marigold.example       |
      | thread.name  | spaces/ENG/threads/TA |
      | text         | build is green        |
    And the Chat API returns message "spaces/ENG/messages/42":
      | sender.email | ada@marigold.example       |
      | thread.name  | spaces/ENG/threads/TB |
      | text         | anyone up for lunch?  |
    And the Chat API returns message "spaces/ENG/messages/43":
      | sender.email | ada@marigold.example       |
      | thread.name  | spaces/ENG/threads/TB |
      | text         | tacos again?          |
    And the Chat API returns message "spaces/ENG/messages/44":
      | sender.email        | ada@marigold.example        |
      | thread.name         | spaces/ENG/threads/TA  |
      | text                | @Isaac is it deployed? |
      | annotations.mention | users/isaac             |
    And the following model responses are queued:
      | model | type | content   |
      | echo  | text | Deployed. |
    When Google Chat delivers a message event for "spaces/ENG/messages/40"
    And Google Chat delivers a message event for "spaces/ENG/messages/41"
    And Google Chat delivers a message event for "spaces/ENG/messages/42"
    And Google Chat delivers a message event for "spaces/ENG/messages/43"
    And Google Chat delivers a message event for "spaces/ENG/messages/44"
    Then session "gchat-spaces-ENG" has transcript matching:
      | type    | message.role | message.content                                                                                                                                                                        |
      | message | user         | #"(?s)\[thread:TA\] ada@marigold\.example: deploy started.*\[thread:TA\] ada@marigold\.example: build is green.*\[thread:TB\] ada@marigold\.example: anyone up for lunch\?.*\[thread:TB\] ada@marigold\.example: tacos again\?.*\[thread:TA\] ada@marigold\.example: @Isaac is it deployed\?" |
      | message | assistant    | Deployed.                                                                                                                                                                              |
    And an outbound HTTP request to "https://chat.googleapis.com/v1/spaces/ENG/messages" matches:
      | body.thread.name | spaces/ENG/threads/TA |
      | body.text        | Deployed.              |

  Scenario: the gchat guidance frames the triggered turn exactly once (isaac-acou)
    Given the following model responses are queued:
      | model | type | content |
      | echo  | text | On it.  |
    When Google Chat delivers a message event for "spaces/ENG/messages/1"
    Then the last LLM request carries the gchat thread guidance exactly once

  Scenario: the guidance tells the crew where its own replies went and what a delivery note is
    Isaac, 2026-10-07: its own replies carry no thread marker, so it could
    not tell a question in another thread had been answered. A reply always
    posts into the thread of the message it answers, so the guidance says
    so, rather than marking the crew's own words (which it would copy into
    what it posts). It also says what a delivery note is (isaac-mve9/fm94).
    Given the following model responses are queued:
      | model | type | content |
      | echo  | text | On it.  |
    When Google Chat delivers a message event for "spaces/ENG/messages/1"
    Then the last LLM request matches:
      | key      | value                                                                                                   |
      | messages | #"(?s)Your own earlier replies carry no thread marker: each one went into the thread of the message it answered" |
      | messages | #"(?s)\[sent here by crew … from session …\] is something another crew or job posted into that thread"      |

  Scenario: an entry's explicit session overrides the canonical name (isaac-ihuc)
    Given config:
      | google.marigold.topic                                | projects/marigold/topics/isaac |
      | comms.gchat.gchat/spaces.spaces/AAQA7rg5Uyc.session | deploy-desk                    |
    And the Chat API knows space "spaces/AAQA7rg5Uyc":
      | displayName | Isaac Test |
      | spaceType   | SPACE     |
    And the Chat API returns message "spaces/AAQA7rg5Uyc/messages/1":
      | sender.email        | ada@marigold.example               |
      | thread.name         | spaces/AAQA7rg5Uyc/threads/T1 |
      | text                | @Isaac are you there?         |
      | annotations.mention | users/isaac                    |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | Here.   |
    When Google Chat delivers a message event for "spaces/AAQA7rg5Uyc/messages/1"
    Then session "deploy-desk" has transcript matching:
      | type    | message.role | message.content        |
      | message | user         | #".*are you there\?.*" |
      | message | assistant    | Here.                  |
    And the session count is 1

  # Inbound attachments (isaac-e2zb): a file a person attaches is downloaded under
  # the session's working directory before the turn, and the framed input
  # names it so the model can read it with the file tools.

  Scenario: an attachment on the addressing message is saved under the session working directory and the turn is told (isaac-e2zb)
    Given the crew "main" allows tools: "fs/*"
    And config:
      | comms.gchat.gchat/spaces.spaces/IA1.name | inbound-attach |
      | comms.gchat.gchat/spaces.spaces/IA1.crew | main           |
    And the Chat API returns message "spaces/IA1/messages/1":
      | sender.email                                | ada@marigold.example                        |
      | thread.name                                 | spaces/IA1/threads/T1                  |
      | text                                        | @Isaac what is this?                   |
      | annotations.mention                         | users/isaac                             |
      | attachment.0.contentName                    | report.pdf                             |
      | attachment.0.contentType                    | application/pdf                        |
      | attachment.0.attachmentDataRef.resourceName | spaces/IA1/attachments/att-1           |
    And the Chat API serves attachment "spaces/IA1/attachments/att-1" with content "%PDF-1.4 stub"
    And the following model responses are queued:
      | model | type | content        |
      | echo  | text | A PDF, got it. |
    When Google Chat delivers a message event for "spaces/IA1/messages/1"
    Then the file "attachments/1/report.pdf" under the session working directory contains "%PDF-1.4 stub"
    And session "gchat-spaces-IA1" has transcript matching:
      | type    | message.role | message.content                                                        |
      | message | user         | #"(?s).*\[attachment: report\.pdf \(application/pdf, .*\) at attachments/1/report\.pdf\].*" |
      | message | assistant    | A PDF, got it.                                                         |

  # Chat serves attachment bytes from the media endpoint (isaac-468y). The e2zb stub
  # accepted any URL, so the wrong path went unnoticed until isaac got a 404.

  Scenario: an attachment is downloaded from Chat's media endpoint (isaac-468y)
    Given the crew "main" allows tools: "fs/*"
    And config:
      | comms.gchat.gchat/spaces.spaces/IA2.name | media-attach |
      | comms.gchat.gchat/spaces.spaces/IA2.crew | main         |
    And the Chat API returns message "spaces/IA2/messages/1":
      | sender.email                                | ada@marigold.example              |
      | thread.name                                 | spaces/IA2/threads/T1        |
      | text                                        | @Isaac see attached          |
      | annotations.mention                         | users/isaac                   |
      | attachment.0.contentName                    | notes.txt                    |
      | attachment.0.contentType                    | text/plain                   |
      | attachment.0.attachmentDataRef.resourceName | spaces/IA2/attachments/att-2 |
    And the Chat API serves attachment "spaces/IA2/attachments/att-2" with content "meeting notes"
    And the following model responses are queued:
      | model | type | content   |
      | echo  | text | Read them. |
    When Google Chat delivers a message event for "spaces/IA2/messages/1"
    Then 1 outbound HTTP requests to "https://chat.googleapis.com/v1/media/spaces/IA2/attachments/att-2" were made
    And the file "attachments/1/notes.txt" under the session working directory contains "meeting notes"

  # Inbound attachments as bytes (isaac-ut4u): Chat media is raw bytes. A PNG
  # starts 0x89, which is not valid UTF-8; the file on disk must be those
  # bytes, not U+FFFD replacement characters.

  Scenario: a PNG attachment is saved byte-identical and the turn is told (isaac-ut4u)
    Given the crew "main" allows tools: "fs/*"
    And config:
      | comms.gchat.gchat/spaces.spaces/IA3.name | png-attach |
      | comms.gchat.gchat/spaces.spaces/IA3.crew | main       |
    And the Chat API returns message "spaces/IA3/messages/1":
      | sender.email                                | ada@marigold.example              |
      | thread.name                                 | spaces/IA3/threads/T1        |
      | text                                        | @Isaac what is this?         |
      | annotations.mention                         | users/isaac                   |
      | attachment.0.contentName                    | badge.png                    |
      | attachment.0.contentType                    | image/png                    |
      | attachment.0.attachmentDataRef.resourceName | spaces/IA3/attachments/att-3 |
    And the Chat API serves attachment "spaces/IA3/attachments/att-3" with bytes "89 50 4E 47 0D 0A 1A 0A"
    And the following model responses are queued:
      | model | type | content        |
      | echo  | text | A PNG, got it. |
    When Google Chat delivers a message event for "spaces/IA3/messages/1"
    Then 1 outbound HTTP requests to "https://chat.googleapis.com/v1/media/spaces/IA3/attachments/att-3" were made
    And the outbound HTTP request to "https://chat.googleapis.com/v1/media/spaces/IA3/attachments/att-3" used as bytes
    And the file "attachments/1/badge.png" under the session working directory has bytes "89 50 4E 47 0D 0A 1A 0A"
    And session "gchat-spaces-IA3" has transcript matching:
      | type    | message.role | message.content                                                                              |
      | message | user         | #"(?s).*\[attachment: badge\.png \(image/png, 8\) at attachments/1/badge\.png\].*"           |
      | message | assistant    | A PNG, got it.                                                                               |

  # Waiting room + consolidation (isaac-xoqn): a session mid-turn does not refuse the
  # next messages; prompts in one thread are answered together.

  Scenario: three quick messages in one DM thread get one consolidated reply (isaac-xoqn)
    Given config:
      | comms.gchat.gchat/spaces.spaces/DMQ.name | dm-queue |
      | comms.gchat.gchat/spaces.spaces/DMQ.crew | main     |
    And session "gchat-spaces-dmq" is in flight
    And the Chat API returns message "spaces/DMQ/messages/1":
      | sender.email        | ada@marigold.example        |
      | thread.name         | spaces/DMQ/threads/T1  |
      | text                | @Isaac first           |
      | annotations.mention | users/isaac             |
    And the Chat API returns message "spaces/DMQ/messages/2":
      | sender.email        | ada@marigold.example        |
      | thread.name         | spaces/DMQ/threads/T1  |
      | text                | @Isaac second          |
      | annotations.mention | users/isaac             |
    And the Chat API returns message "spaces/DMQ/messages/3":
      | sender.email        | ada@marigold.example        |
      | thread.name         | spaces/DMQ/threads/T1  |
      | text                | @Isaac third           |
      | annotations.mention | users/isaac             |
    And the following model responses are queued:
      | model | type | content              |
      | echo  | text | All three, answered. |
    When Google Chat delivers a message event for "spaces/DMQ/messages/1"
    And Google Chat delivers a message event for "spaces/DMQ/messages/2"
    And Google Chat delivers a message event for "spaces/DMQ/messages/3"
    And the in-flight turn on session "gchat-spaces-dmq" ends
    Then 1 outbound HTTP requests to "https://chat.googleapis.com/v1/spaces/DMQ/messages" were made
    And session "gchat-spaces-dmq" has transcript matching:
      | type    | message.role | message.content                             |
      | message | user         | #"(?s).*first.*second.*third.*"             |
      | message | assistant    | All three, answered.                        |
    And the log has entries matching:
      | level | event           | session          | count |
      | :info | :turn/coalesced | gchat-spaces-dmq | 3     |

  # --- isaac-vmcp: Chat names its own speakers; the stored message says who sent it ---
  # Every Chat line already carries its thread marker and speaker, and a turn's
  # text may hold several speakers' lines. The comm tells Agent so, and Agent
  # shows the text to the crew as Chat wrote it, with no label of its own in
  # front, while the stored message still records the sender.

  @wip
  Scenario: a mention's stored message says who sent it, and the crew reads Chat's own line
    Given the following model responses are queued:
      | model | type | content |
      | echo  | text | On it.  |
    When Google Chat delivers a message event for "spaces/ENG/messages/1"
    Then session "gchat-spaces-ENG" has transcript matching:
      | type    | message.role | message.from.kind | message.from.comm | message.from.email   |
      | message | user         | handle            | gchat             | ada@marigold.example |
    And the last LLM request matches:
      | key                  | value                                                                                                                     |
      | messages[-1].content | #"(?s)^<<ISAAC_TRUSTED>>.*<</ISAAC_TRUSTED>>\[thread:T1\] ada@marigold\.example: @Isaac can you look at the deploy\?$" |

  @wip
  Scenario: a mention after other chatter still opens with the chat context header
    Given the Chat API returns message "spaces/ENG/messages/60":
      | sender.email | ada@marigold.example  |
      | thread.name  | spaces/ENG/threads/T1 |
      | text         | the deploy is stuck   |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | On it.  |
    When Google Chat delivers a message event for "spaces/ENG/messages/60"
    And Google Chat delivers a message event for "spaces/ENG/messages/1"
    Then session "gchat-spaces-ENG" has transcript matching:
      | type    | message.role | message.from.kind | message.from.comm |
      | message | user         | handle            | gchat             |
    And the last LLM request matches:
      | key                  | value                                                                                                                                   |
      | messages[-1].content | #"(?s)^<<ISAAC_TRUSTED>>.*<</ISAAC_TRUSTED>>\[Chat context; not requests\].*the deploy is stuck.*@Isaac can you look at the deploy\?$" |
