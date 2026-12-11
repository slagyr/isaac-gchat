(ns isaac.comm.gchat.handler-spec
  (:require
    [isaac.agent.api :as api]
    [isaac.comm.gchat.chat-api :as chat-api]
    [isaac.comm.gchat.guidance :as guidance]
    [isaac.comm.gchat.inbound-attachment :as inbound-attachment]
    [isaac.foundation.fs :as fs]
    [isaac.foundation.nexus :as nexus]
    [isaac.comm.gchat.handler :as sut]
    [isaac.comm.gchat.lookup :as lookup]
    [isaac.comm.gchat.transcript :as transcript]
    [isaac.foundation.logger :as log]
    [speclj.core :refer :all]))

(def cfg
  {:comms {:gchat {:gchat/account    "isaac@marigold.example"
                   :gchat/account-id "users/isaac"
                   :gchat/allow-from ["ada@marigold.example"]
                   :gchat/spaces     {:spaces/ENG {:name "Engineering" :crew "main"}}}}})

(def mention-msg
  {:name         "spaces/ENG/messages/1"
   :sender       {:email "ada@marigold.example"}
   :thread       {:name "spaces/ENG/threads/T1"}
   :text         "@Isaac can you look at the deploy?"
   :space        {:type "SPACE" :name "spaces/ENG"}
   :annotations  {:mention "users/isaac"}})

(describe "gchat handler"

  (with-stubs)

  (it "dispatches a mention and logs message-routed"
    (let [dispatched (atom nil)]
      (with-redefs [sut/-load-cfg         (fn [] (get-in cfg [:comms :gchat]))
                    lookup/space-info     (fn [_ _ _] {})
                    chat-api/get-message! (fn [_] mention-msg)
                    api/get-session       (fn [_] nil)
                    api/create-session!   (fn [id _] {:name id})
                    api/dispatch!         (fn [req] (reset! dispatched req))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/ENG/messages/1"}}})
          (should= "gchat-spaces-eng" (:session-key @dispatched))
          (should= true (:names-speakers @dispatched))
          (should (some #(= :gchat/message-routed (:event %)) @log/captured-logs))))))

  (it "names a sender without a directory name or email by Google user id alone"
    (let [dispatched (atom nil)
          message    (-> mention-msg
                         (assoc :sender {:name "users/118"})
                         (assoc :text "@Isaac can you look?"))
          slice      (assoc-in cfg [:comms :gchat :gchat/allow-from] ["users/118"])]
      (with-redefs [sut/-load-cfg         (fn [] (get-in slice [:comms :gchat]))
                    lookup/space-info     (fn [_ _ _] {})
                    chat-api/get-message! (fn [_] message)
                    api/get-session       (fn [_] nil)
                    api/create-session!   (fn [id _] {:name id})
                    api/dispatch!         (fn [req] (reset! dispatched req))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/ENG/messages/1"}}})
          (should= {:kind :handle :comm :gchat :id "users/118" :authenticated true}
                   (:from @dispatched))))))

  (it "uses the Chat thread as the dispatch coalesce key"
    (let [dispatched (atom nil)]
      (with-redefs [sut/-load-cfg         (fn [] (get-in cfg [:comms :gchat]))
                    lookup/space-info     (fn [_ _ _] {})
                    chat-api/get-message! (fn [_] mention-msg)
                    api/get-session       (fn [_] nil)
                    api/create-session!   (fn [id _] {:name id})
                    api/dispatch!         (fn [req] (reset! dispatched req))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/ENG/messages/1"}}})
          (should= "spaces/ENG/threads/T1" (:coalesce-key @dispatched))))))

  (it "marks the input with the message's thread and carries the standing guidance"
    (let [dispatched (atom nil)]
      (with-redefs [sut/-load-cfg         (fn [] (get-in cfg [:comms :gchat]))
                    lookup/space-info     (fn [_ _ _] {})
                    chat-api/get-message! (fn [_] mention-msg)
                    api/get-session       (fn [_] nil)
                    api/create-session!   (fn [id _] {:name id})
                    api/dispatch!         (fn [req] (reset! dispatched req))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/ENG/messages/1"}}})
          (should= "[thread:T1] ada@marigold.example: @Isaac can you look at the deploy?"
                   (:input @dispatched))
          (should= (guidance/text :thread false) (:guidance @dispatched))))))

  (it "names the triggering and heard speakers through Agent's identifier"
    (let [dispatched (atom nil)
          heard      (-> mention-msg
                         (assoc :sender {:name "users/ada" :email "ada@marigold.example"})
                         (assoc :text "the deploy is stuck" :annotations nil))
          current    (-> mention-msg
                         (assoc :sender {:name "users/grace" :email "grace@marigold.example"})
                         (assoc :text "@Isaac can you look?"))
          slice      (assoc-in cfg [:comms :gchat :gchat/allow-from]
                               ["ada@marigold.example" "grace@marigold.example"])
          seen       (atom [])]
      (with-redefs [sut/-load-cfg         (fn [] (get-in slice [:comms :gchat]))
                    lookup/space-info     (fn [_ _ _] {})
                    chat-api/get-message! (fn [name] (if (= name "heard") heard current))
                    transcript/since-reply (fn [_] [(transcript/entry {:sender "ada@marigold.example"
                                                                          :identity {:user "users/ada" :email "ada@marigold.example"}
                                                                          :thread "spaces/ENG/threads/T1"
                                                                          :text "the deploy is stuck"})])
                    api/identify          (fn [handle]
                                            (swap! seen conj handle)
                                            (if (= "users/ada" (:id handle))
                                              {:kind :contact :name "Ada Lovelace" :id "ada"}
                                              handle))
                    api/get-session       (fn [_] nil)
                    api/create-session!   (fn [id _] {:name id})
                    api/dispatch!         (fn [req] (reset! dispatched req))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "heard"}}})
          (sut/handle-event {:data {:message {:name "current"}}})
          (should-contain "[thread:T1] Ada Lovelace: the deploy is stuck" (:input @dispatched))
          (should-contain "[thread:T1] grace@marigold.example: @Isaac can you look?" (:input @dispatched))
          (should (some #(= {:kind :handle :comm :gchat :id "users/ada"
                            :email "ada@marigold.example"} %) @seen))))))

  (it "does not dispatch when the gate drops"
    (let [dispatched (atom false)]
      (with-redefs [sut/-load-cfg         (fn [] (get-in cfg [:comms :gchat]))
                    lookup/space-info     (fn [_ _ _] {})
                    chat-api/get-message! (fn [_] (assoc mention-msg :annotations nil :text "lunch"))
                    api/dispatch!         (fn [_] (reset! dispatched true))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/ENG/messages/2"}}})
          (should-not @dispatched)))))

  (it "a space nobody listed opens its canonical session, tagged with the space id"
    (let [created (atom nil)
          slice   {:gchat/account    "isaac@marigold.example"
                   :gchat/account-id "users/isaac"
                   :gchat/allow-from ["ada@marigold.example"]}]
      (with-redefs [sut/-load-cfg         (fn [] slice)
                    chat-api/get-message! (fn [_] (-> mention-msg
                                                      (assoc :name "spaces/AAQA7rg5Uyc/messages/1")
                                                      (assoc :space {:type "SPACE" :name "spaces/AAQA7rg5Uyc"})))
                    lookup/space-info     (fn [_ _ _] {:displayName "Isaac Test"})
                    api/get-session       (fn [_] nil)
                    api/create-session!   (fn [id opts] (reset! created [id opts]) {:name id})
                    api/dispatch!         (fn [_])]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/AAQA7rg5Uyc/messages/1"}}})
          (should= "gchat-isaac-test" (first @created))
          (should= #{:space:AAQA7rg5Uyc} (:tags (second @created)))))))

  (it "a renamed space renames the session its tag already names"
    (let [dispatched (atom nil)
          renamed    (atom nil)
          slice      {:gchat/account    "isaac@marigold.example"
                      :gchat/account-id "users/isaac"
                      :gchat/allow-from ["ada@marigold.example"]}]
      (with-redefs [sut/-load-cfg         (fn [] slice)
                    chat-api/get-message! (fn [_] (-> mention-msg
                                                      (assoc :name "spaces/AAQA7rg5Uyc/messages/2")
                                                      (assoc :space {:type "SPACE" :name "spaces/AAQA7rg5Uyc"})))
                    lookup/space-info     (fn [_ _ _] {:displayName "Isaac Lab"})
                    sut/-sessions         (fn [] [{:id   "gchat-isaac-test"
                                                   :name "gchat-isaac-test"
                                                   :tags #{:space:AAQA7rg5Uyc}}])
                    sut/-rename-session!  (fn [from to] (reset! renamed [from to]))
                    api/get-session       (fn [_] {:name "gchat-isaac-lab"})
                    api/dispatch!         (fn [req] (reset! dispatched req))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/AAQA7rg5Uyc/messages/2"}}})
          (should= ["gchat-isaac-test" "gchat-isaac-lab"] @renamed)
          (should= "gchat-isaac-lab" (:session-key @dispatched))))))

  (it "a rename the store refuses leaves the session where it is"
    (let [dispatched (atom nil)
          slice      {:gchat/account    "isaac@marigold.example"
                      :gchat/account-id "users/isaac"
                      :gchat/allow-from ["ada@marigold.example"]}]
      (with-redefs [sut/-load-cfg         (fn [] slice)
                    chat-api/get-message! (fn [_] (-> mention-msg
                                                      (assoc :name "spaces/AAQA7rg5Uyc/messages/2")
                                                      (assoc :space {:type "SPACE" :name "spaces/AAQA7rg5Uyc"})))
                    lookup/space-info     (fn [_ _ _] {:displayName "Isaac Lab"})
                    sut/-sessions         (fn [] [{:id   "gchat-isaac-test"
                                                   :name "gchat-isaac-test"
                                                   :tags #{:space:AAQA7rg5Uyc}}])
                    sut/-rename-session!  (fn [_ _] (throw (ex-info "a turn is in progress" {})))
                    api/get-session       (fn [_] {:name "gchat-isaac-test"})
                    api/dispatch!         (fn [req] (reset! dispatched req))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/AAQA7rg5Uyc/messages/2"}}})
          (should= "gchat-isaac-test" (:session-key @dispatched))
          (should (some #(= :gchat/session-rename-failed (:event %)) @log/captured-logs))))))

  (it "dispatches on the operator's defaults.crew when the space and the comm name none (isaac-rfmh)"
    (let [dispatched (atom nil)
          host       {:comms    {:gchat {:gchat/account    "isaac@marigold.example"
                                         :gchat/account-id "users/isaac"
                                         :gchat/allow-from ["ada@marigold.example"]}}
                      :defaults {:frequencies {:crew :isaac}}
                      :google   {:marigold {:topic "projects/marigold/topics/isaac"}}}]
      (with-redefs [sut/-load-cfg         (fn [] (get-in host [:comms :gchat]))
                    sut/full-config       (fn [] host)
                    chat-api/get-message! (fn [_] mention-msg)
                    lookup/space-info     (fn [_ _ _] {})
                    api/get-session       (fn [_] nil)
                    api/create-session!   (fn [id _] {:name id})
                    api/dispatch!         (fn [req] (reset! dispatched req))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/ENG/messages/1"}}})
          (should= "isaac" (:crew @dispatched))))))

  (it "the session name says which organization's space it is, on a host with one"
    (let [created (atom nil)
          one-org {:comms  {:gchat {:gchat/account    "isaac@marigold.example"
                                    :gchat/account-id "users/isaac"
                                    :gchat/allow-from ["ada@marigold.example"]}}
                   :google {:marigold {:topic "projects/marigold/topics/isaac"}}}]
      (with-redefs [sut/-load-cfg         (fn [] (get-in one-org [:comms :gchat]))
                    sut/full-config       (fn [] one-org)
                    chat-api/get-message! (fn [_] (-> mention-msg
                                                      (assoc :name "spaces/AAQA7rg5Uyc/messages/1")
                                                      (assoc :space {:type "SPACE" :name "spaces/AAQA7rg5Uyc"})))
                    lookup/space-info     (fn [_ _ _] {:displayName "Isaac Test"})
                    api/get-session       (fn [_] nil)
                    api/create-session!   (fn [id opts] (reset! created [id opts]) {:name id})
                    api/dispatch!         (fn [_])]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/AAQA7rg5Uyc/messages/1"}}})
          (should= "gchat-marigold-isaac-test" (first @created))))))

  (it "a membership event is noted and nothing else"
    (let [dispatched (atom false)]
      (with-redefs [api/dispatch! (fn [_] (reset! dispatched true))]
        (log/capture-logs
          (sut/acknowledge-event {:type "google.workspace.chat.membership.v1.deleted"
                                  :data {:space "spaces/AAQA7rg5Uyc"}})
          (should-not @dispatched)
          (should (some #(= :gchat/event-noted (:event %)) @log/captured-logs))))))

  (it "a DM the account is only invited to is dispatched with :invited? on the origin (isaac-qry7)"
    (let [dispatched (atom nil)
          dm-msg     (-> mention-msg
                         (assoc :name "spaces/INV1/messages/1")
                         (assoc :annotations nil)
                         (assoc :space {:type "DIRECT_MESSAGE" :name "spaces/INV1"}))]
      (with-redefs [sut/-load-cfg         (fn [] (get-in cfg [:comms :gchat]))
                    lookup/space-info     (fn [_ _ _] {:spaceType "DIRECT_MESSAGE" :invited? true})
                    chat-api/get-message! (fn [_] dm-msg)
                    api/get-session       (fn [_] nil)
                    api/create-session!   (fn [id _] {:name id})
                    api/dispatch!         (fn [req] (reset! dispatched req))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/INV1/messages/1"}}})
          (should= true (get-in @dispatched [:origin :invited?]))))))

  (it "the dispatched origin carries the triggering message's own resource name (isaac-1bq1)"
    (let [dispatched (atom nil)]
      (with-redefs [sut/-load-cfg         (fn [] (get-in cfg [:comms :gchat]))
                    lookup/space-info     (fn [_ _ _] {})
                    chat-api/get-message! (fn [_] mention-msg)
                    api/get-session       (fn [_] nil)
                    api/create-session!   (fn [id _] {:name id})
                    api/dispatch!         (fn [req] (reset! dispatched req))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/ENG/messages/1"}}})
          (should= "spaces/ENG/messages/1" (get-in @dispatched [:origin :message]))))))

  (it "a routed DM the account has joined carries no :invited? key"
    (let [dispatched (atom nil)
          dm-msg     (-> mention-msg
                         (assoc :name "spaces/DM2/messages/1")
                         (assoc :annotations nil)
                         (assoc :space {:type "DIRECT_MESSAGE" :name "spaces/DM2"}))]
      (with-redefs [sut/-load-cfg         (fn [] (get-in cfg [:comms :gchat]))
                    lookup/space-info     (fn [_ _ _] {:spaceType "DIRECT_MESSAGE"})
                    chat-api/get-message! (fn [_] dm-msg)
                    api/get-session       (fn [_] nil)
                    api/create-session!   (fn [id _] {:name id})
                    api/dispatch!         (fn [req] (reset! dispatched req))]
        (log/capture-logs
          (sut/handle-event {:data {:message {:name "spaces/DM2/messages/1"}}})
          (should-not (contains? (:origin @dispatched) :invited?))))))

  (it "logs fetch-failed when Chat API throws"
    (with-redefs [chat-api/get-message! (fn [_] (throw (ex-info "boom" {})))]
      (log/capture-logs
        (sut/handle-event {:data {:message {:name "spaces/ENG/messages/1"}}})
        (should (some #(and (= :error (:level %))
                            (= :gchat/fetch-failed (:event %)))
                      @log/captured-logs)))))
  )

(describe "gchat inbound attachments (isaac-e2zb)"
  (it "sanitizes a filename, saves the download, and frames it for the session"
    (let [fs* (fs/mem-fs)]
      (nexus/-with-nexus {:fs fs*}
        (with-redefs [chat-api/download-attachment! (constantly (.getBytes "hello" "UTF-8"))]
          (should= ["[attachment: note.txt (text/plain, 5) at attachments/1/note.txt]"]
                   (inbound-attachment/save-all! "/work" "1"
                                                 [{:contentName "../note.txt" :contentType "text/plain"
                                                   :attachmentDataRef {:resourceName "a"}}]))
          (should= "hello" (fs/slurp fs* "/work/attachments/1/note.txt"))))))

  (it "saves a PNG byte-identically"
    (let [fs*     (fs/mem-fs)
          payload (byte-array (map unchecked-byte [0x89 0x50 0x4e 0x47]))]
      (nexus/-with-nexus {:fs fs*}
        (with-redefs [chat-api/download-attachment! (constantly payload)]
          (should= ["[attachment: badge.png (image/png, 4) at attachments/1/badge.png]"]
                   (inbound-attachment/save-all! "/work" "1"
                                                 [{:contentName "badge.png" :contentType "image/png"
                                                   :attachmentDataRef {:resourceName "a"}}]))
          (should= (seq payload) (seq (fs/read-bytes fs* "/work/attachments/1/badge.png" 0 4)))))))

  (it "does not save an attachment above the cap"
    (let [fs* (fs/mem-fs)]
      (nexus/-with-nexus {:fs fs*}
        (with-redefs [inbound-attachment/MAX-BYTES 4
                      chat-api/download-attachment! (constantly (.getBytes "hello" "UTF-8"))]
          (should= ["[attachment: report.pdf (too large, not saved)]"]
                   (inbound-attachment/save-all! "/work" "1"
                                                 [{:contentName "report.pdf"
                                                   :attachmentDataRef {:resourceName "a"}}]))
          (should-not (fs/exists? fs* "/work/attachments/1/report.pdf"))))))

  (it "logs once and frames a failed download while continuing"
    (let [fs* (fs/mem-fs)]
      (nexus/-with-nexus {:fs fs*}
        (with-redefs [chat-api/download-attachment! (fn [_] (throw (ex-info "gone" {})))]
          (log/capture-logs
            (should= ["[attachment: report.pdf (download failed)]"]
                     (inbound-attachment/save-all! "/work" "1"
                                                   [{:contentName "report.pdf"
                                                     :attachmentDataRef {:resourceName "a"}}]))
            (should= 1 (count (filter #(= :gchat.attachment/download-failed (:event %))
                                       @log/captured-logs)))))))))
