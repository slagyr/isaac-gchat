Feature: Google Chat names each speaker through Agent's lookup
  Chat knows which Google account wrote a message. Who that person is
  belongs to whatever identifiers the host has installed (contacts). For
  every line it writes, the comm hands the speaker's handle to Agent's
  lookup: a speaker an identifier knows is shown by that name, and anyone
  else is shown as Google reports them. Chat depends only on Agent.

  Tracked by isaac-dfup.

  Background:
    Given default Grover setup in "/test/gchat-speakers"
    And config:
      | log.output                               | memory                                              |
      | comms.gchat.gchat/account                | isaac@marigold.example                              |
      | comms.gchat.gchat/account-id             | users/isaac                                         |
      | comms.gchat.gchat/allow-from             | ["ada@marigold.example" "grace@marigold.example"] |
      | comms.gchat.gchat/spaces.spaces/ENG.name | Engineering                                         |
      | comms.gchat.gchat/spaces.spaces/ENG.crew | main                                                |
      | sessions.naming-strategy                 | sequential                                          |
    And the Chat API returns message "spaces/ENG/messages/1":
      | sender.name  | users/ada             |
      | sender.email | ada@marigold.example  |
      | thread.name  | spaces/ENG/threads/T1 |
      | text         | the deploy is stuck   |
    And the Chat API returns message "spaces/ENG/messages/2":
      | sender.name         | users/grace               |
      | sender.email        | grace@marigold.example    |
      | thread.name         | spaces/ENG/threads/T1     |
      | text                | @Isaac can you look?      |
      | annotations.mention | users/isaac               |
    And the following model responses are queued:
      | model | type | content |
      | echo  | text | On it.  |

  @wip
  Scenario: a speaker an identifier knows is shown by that name, and others as Google reports them
    Given the party behind gchat handle "users/ada" is known as "Ada Lovelace"
    When Google Chat delivers a message event for "spaces/ENG/messages/1"
    And Google Chat delivers a message event for "spaces/ENG/messages/2"
    Then session "gchat-spaces-ENG" has transcript matching:
      | type    | message.role | message.content                                                                                                         |
      | message | user         | #"(?s).*\[thread:T1\] Ada Lovelace: the deploy is stuck.*\[thread:T1\] grace@marigold\.example: @Isaac can you look\?" |
      | message | assistant    | On it.                                                                                                                  |

  @wip
  Scenario: the message that starts the turn is named the same way
    Given the party behind gchat handle "users/grace" is known as "Grace Hopper"
    When Google Chat delivers a message event for "spaces/ENG/messages/2"
    Then session "gchat-spaces-ENG" has transcript matching:
      | type    | message.role | message.content                                     |
      | message | user         | #"\[thread:T1\] Grace Hopper: @Isaac can you look\?" |
      | message | assistant    | On it.                                              |
