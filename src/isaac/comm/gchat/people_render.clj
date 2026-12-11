(ns isaac.comm.gchat.people-render
  "Name a Chat sender with Agent's identifier, falling back to Google's name."
  (:require
    [isaac.agent.api :as api]
    [isaac.google.people :as people]))

(defn sender-label
  "Render a sender from a Chat message or gate identity; unknown handles retain Google's label."
  [message]
  (let [sender (:sender message)
        user   (or (:name sender) (:user sender))
        shown  (or (:displayName sender) (:display-name sender))
        entry  (or (when (and user (not (:email sender)))
                     (try (people/resolve user {:display-name shown}) (catch Exception _ nil)))
                   {:user user :display-name shown :email (:email sender)})
        handle (cond-> {:kind :handle :comm :gchat :id user}
                 (:email entry)        (assoc :email (:email entry))
                 (:display-name entry) (assoc :name (:display-name entry)))
        party  (api/identify handle)]
    (if (= :contact (:kind party))
      (or (:name party) (:id party))
      (people/render entry))))
