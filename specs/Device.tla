------------------------------- MODULE Device -------------------------------
(***************************************************************************)
(* The build on the device (docs/design.md, "The build on the device").    *)
(*                                                                         *)
(* The tabs of one browser share one store (IndexedDB). Each tab has a     *)
(* LiveView, which holds a build, and a hook, which writes the build to    *)
(* the store. After each edit, the LiveView sends a save to its hook, with *)
(* the key of the stored build that the edit comes from (the base), and    *)
(* does not wait for the answer. The hook takes the saves in order. For    *)
(* each one, it reads and writes in one transaction of the store (compare  *)
(* and set): it writes only if the stored key is the base. Else it sends   *)
(* the stored build back (a conflict), and the LiveView shows that build.  *)
(* In the transaction of a write, the hook tells the other tabs (a         *)
(* BroadcastChannel). The hook of each other tab then reads the store in   *)
(* its queue, and sends that build ("changed"). IndexedDB runs that read   *)
(* after the write: so the news comes also when the tab of the write       *)
(* closes before the end of its transaction.                               *)
(*                                                                         *)
(* The hook sends all that it sees of the store on one channel, in the     *)
(* order that it sees it: a conflict, a write of a different tab, the      *)
(* store at a restore. So toView is one queue for each tab.                *)
(*                                                                         *)
(* The key must name one build: the stamp of the build, which each edit    *)
(* makes new. With the revision as the key (ByStamp = FALSE), two saves of *)
(* one tab can lose an edit of a different tab.                            *)
(*                                                                         *)
(* When a LiveView takes a build from outside, the saves that it sent      *)
(* before come from a build that it does not show now. Their answers are   *)
(* old news. Each LiveView has an epoch, which it changes when it takes a  *)
(* build from outside, and a new LiveView has a new epoch. A conflict or   *)
(* an error of an old epoch changes nothing (ByEpoch = FALSE: each one     *)
(* does, and a tab can show an old build in the end).                      *)
(*                                                                         *)
(* Other events:                                                           *)
(* - Reconnect: the LiveView stops and a new one starts (the network, a    *)
(*   new deploy). The hook stays, with its queue. It reads the store after *)
(*   the saves of its queue, and sends it (a restore). A new read removes  *)
(*   the reads before it from the queue: an old read can come before saves *)
(*   of the queue, and then its restore is old. A LiveView takes only the  *)
(*   first restore.                                                        *)
(* - Reload: the page loads again. The hook and its queue go away.         *)
(* - Fail: a save fails (the device has no space, or the browser refuses  *)
(*   the database). The LiveView keeps its build, and takes the base of    *)
(*   that save as its base: the next edit saves all the build again. A     *)
(*   read can fail too: then the LiveView shows a new build, as for an     *)
(*   empty store.                                                          *)
(* - Clear: the user removes the data of the site. The browser closes the  *)
(*   database, and the hook opens it again. A conflict with an empty store *)
(*   does not empty the build: the LiveView saves its build again on the   *)
(*   empty store.                                                          *)
(*                                                                         *)
(* The store can start with a text that the page cannot read (Old = TRUE). *)
(* Each tab then shows a new build, and asks for a copy of the text with   *)
(* its next save. The hook keeps one copy, in the transaction of the save. *)
(* When a tab takes a build that it can read, a different tab wrote over   *)
(* the text, and kept the copy. So the tab does not ask for a copy now     *)
(* (ByTake = FALSE: it does, and the copy of that build goes over the copy *)
(* of the text).                                                           *)
(*                                                                         *)
(* When a read fails, the LiveView does not know the text, and does not    *)
(* ask for a copy. A text with a stamp is safe: the save gets a conflict.  *)
(* But a text with no stamp has the key of an empty store. So the hook     *)
(* keeps a copy of each text with no stamp, also when no tab asks for it   *)
(* (ByBare = FALSE: it does not, and the save writes over the text).       *)
(*                                                                         *)
(* A text with a stamp gives a conflict then. The LiveView has edits that  *)
(* are not in the store, and the text has no build to show. So the         *)
(* LiveView keeps its build, and saves it again on the text, with a copy   *)
(* (ByKeep = FALSE: it shows a new build, and the edits are lost).         *)
(*                                                                         *)
(* When the browser refuses the database, the hook does not see the store. *)
(* So the error has the base of the save, and not the key of an empty      *)
(* store (ByBase = FALSE: the next save gets a conflict with an older      *)
(* build of the same tab, and the page shows that build).                  *)
(*                                                                         *)
(* An edit here is a number. A build is the set of its edits, with a       *)
(* revision and a stamp. The stamp of a build is the number of the edit    *)
(* that made it: it is unique.                                             *)
(***************************************************************************)
EXTENDS Naturals, Sequences

CONSTANTS
  Tabs,         \* the open tabs of the browser
  MaxEdits,     \* the number of edits in a behavior
  MaxRestarts,  \* the number of reconnects and reloads in a behavior
  MaxFails,     \* the number of failed writes and reads in a behavior
  MaxClears,    \* the number of clears of the store in a behavior
  ByStamp,      \* TRUE: the key of a build is its stamp. FALSE: its revision.
  ByEpoch,      \* TRUE: an answer of an old epoch changes nothing.
  ByReads,      \* TRUE: a new read removes the old reads of the queue.
  ByCheck,      \* TRUE: the news of a write goes in its transaction. FALSE: after it.
  Old,          \* TRUE: the store starts with a text that the page cannot read.
  OldStamp,     \* the stamp of that text (0: it has no stamp)
  ByTake,       \* TRUE: a tab that takes a build does not ask for a copy.
  ByBare,       \* TRUE: the hook keeps a copy of each text with no stamp.
  ByKeep,       \* TRUE: a conflict with the text keeps the build of the tab.
  ByBase        \* TRUE: an error always has the base of its save.

VARIABLES
  store,      \* the stored build
  view,       \* view[t]: the build in the LiveView of tab t
  base,       \* base[t]: the key of the stored build that the next save of t comes from
  epoch,      \* epoch[t]: the epoch of the LiveView of t
  restoring,  \* restoring[t]: the LiveView of t waits for the restore
  toHook,     \* toHook[t]: the saves and the reads of the hook of t, in order
  toView,     \* toView[t]: what the hook of t saw of the store, in order
  next,       \* the number of the next edit
  fresh,      \* the number of the next epoch
  counts,     \* the restarts, fails and clears so far
  stored,     \* each edit that was in the store after the last clear (a history)
  ask,        \* ask[t]: the next save of t asks for a copy of the stored text
  unread,     \* unread[t]: t saw the text that the page cannot read
  copy        \* the device has the copy of that text

copies == <<ask, unread, copy>>
vars == <<store, view, base, epoch, restoring, toHook, toView, next, fresh, counts, stored, copies>>

Empty == [rev |-> 0, stamp |-> 0, edits |-> {}]
\* A text that the page cannot read. With no stamp, its key is the key of an
\* empty store.
Text == [rev |-> 0, stamp |-> OldStamp, edits |-> {0}]
\* The build that the page shows for a stored build: a new one for the text.
Shown(b) == IF b = Text THEN Empty ELSE b
Key(b) == IF ByStamp THEN b.stamp ELSE b.rev
Read == [kind |-> "read"]
Check == [kind |-> "check"]

Init ==
  /\ store = IF Old THEN Text ELSE Empty
  /\ view = [t \in Tabs |-> Empty]
  /\ base = [t \in Tabs |-> Key(Empty)]
  /\ epoch = [t \in Tabs |-> 0]
  /\ restoring = [t \in Tabs |-> TRUE]
  /\ toHook = [t \in Tabs |-> <<Read>>]
  /\ toView = [t \in Tabs |-> <<>>]
  /\ next = 1
  /\ fresh = 1
  /\ counts = [restarts |-> 0, fails |-> 0, clears |-> 0]
  /\ stored = {}
  /\ ask = [t \in Tabs |-> FALSE]
  /\ unread = [t \in Tabs |-> FALSE]
  /\ copy = FALSE

Save(t, b, e) == [kind |-> "save", build |-> b, base |-> base[t], epoch |-> e, copy |-> ask[t]]

\* A person changes the build in tab t. The LiveView sends the save at once,
\* and takes the new build as the base of the next save.
Edit(t) ==
  /\ ~restoring[t]
  /\ next <= MaxEdits
  /\ LET b == [rev |-> view[t].rev + 1, stamp |-> next, edits |-> view[t].edits \cup {next}]
     IN /\ view' = [view EXCEPT ![t] = b]
        /\ toHook' = [toHook EXCEPT ![t] = Append(@, Save(t, b, epoch[t]))]
        /\ base' = [base EXCEPT ![t] = Key(b)]
  /\ next' = next + 1
  /\ ask' = [ask EXCEPT ![t] = FALSE]
  /\ UNCHANGED <<store, epoch, restoring, toView, fresh, counts, stored, unread, copy>>

Tell(t, m) == Append(toView[t], m)

\* The hook of t takes the next save or read, in one transaction.
Hook(t) ==
  /\ toHook[t] /= <<>>
  /\ LET m == Head(toHook[t]) IN
       CASE m.kind = "read" ->
              /\ toView' = [toView EXCEPT ![t] = Tell(t, [kind |-> "restore", build |-> store])]
              /\ toHook' = [toHook EXCEPT ![t] = Tail(@)]
              /\ UNCHANGED <<store, stored, copy>>
         [] m.kind = "check" ->
              /\ toView' = [toView EXCEPT ![t] = Tell(t, [kind |-> "changed", build |-> store])]
              /\ toHook' = [toHook EXCEPT ![t] = Tail(@)]
              /\ UNCHANGED <<store, stored, copy>>
         [] m.kind = "news" ->
              \* The fault: the news after the transaction. A reload of the
              \* tab before this step loses it.
              /\ toView' = [u \in Tabs |->
                   IF u = t THEN toView[u]
                   ELSE Append(toView[u], [kind |-> "changed", build |-> m.build])]
              /\ toHook' = [toHook EXCEPT ![t] = Tail(@)]
              /\ UNCHANGED <<store, stored, copy>>
         [] Key(store) = m.base ->
              /\ store' = m.build
              /\ stored' = stored \cup m.build.edits
              /\ copy' = IF store /= Empty /\ (m.copy \/ (ByBare /\ Key(store) = Key(Empty)))
                         THEN store = Text ELSE copy
              /\ toHook' = [u \in Tabs |->
                   IF u = t
                   THEN IF ByCheck THEN Tail(toHook[u])
                        ELSE <<[kind |-> "news", build |-> m.build]>> \o Tail(toHook[u])
                   ELSE IF ByCheck THEN Append(toHook[u], Check) ELSE toHook[u]]
              /\ UNCHANGED toView
         [] OTHER ->
              /\ toView' = [toView EXCEPT ![t] =
                   Tell(t, [kind |-> "conflict", build |-> store, epoch |-> m.epoch])]
              /\ toHook' = [toHook EXCEPT ![t] = Tail(@)]
              /\ UNCHANGED <<store, stored, copy>>
  /\ UNCHANGED <<view, base, epoch, restoring, next, fresh, counts, ask, unread>>

\* A task of the hook of t fails, and the store does not change. A save
\* fails after its read (the device has no space), or before it (the browser
\* refuses the database): the error has the base of the save. A read that
\* fails gives an empty store at a restore, and no news after a write of a
\* different tab.
Fail(t) ==
  /\ counts.fails < MaxFails
  /\ toHook[t] /= <<>>
  /\ LET m == Head(toHook[t]) IN
       CASE m.kind = "save" ->
              \E key \in {m.base} \cup (IF ByBase THEN {} ELSE {Key(Empty)}) :
                toView' = [toView EXCEPT ![t] =
                  Tell(t, [kind |-> "error", key |-> key, epoch |-> m.epoch])]
         [] m.kind = "read" ->
              toView' = [toView EXCEPT ![t] = Tell(t, [kind |-> "restore", build |-> Empty])]
         [] OTHER -> UNCHANGED toView
  /\ toHook' = [toHook EXCEPT ![t] = Tail(@)]
  /\ counts' = [counts EXCEPT !.fails = @ + 1]
  /\ UNCHANGED <<store, view, base, epoch, restoring, next, fresh, stored, copies>>

Current(t, m) == m.epoch = epoch[t] \/ ~ByEpoch

\* The page takes a stored build. It asks for a copy of a text that it
\* cannot read, and only of that text.
Asks(t, b) ==
  /\ ask' = [ask EXCEPT ![t] = b = Text \/ (~ByTake /\ @)]
  /\ unread' = [unread EXCEPT ![t] = b = Text \/ (~ByTake /\ @)]

\* Takes a build from outside: a new epoch.
Take(t, b) ==
  /\ Asks(t, b)
  /\ view' = [view EXCEPT ![t] = Shown(b)]
  /\ base' = [base EXCEPT ![t] = Key(b)]
  /\ epoch' = [epoch EXCEPT ![t] = fresh]
  /\ fresh' = fresh + 1

\* The LiveView of t takes the next message of its hook.
View(t) ==
  /\ toView[t] /= <<>>
  /\ LET m == Head(toView[t]) IN
       CASE m.kind = "restore" /\ restoring[t] ->
              /\ Asks(t, m.build)
              /\ view' = [view EXCEPT ![t] = Shown(m.build)]
              /\ base' = [base EXCEPT ![t] = Key(m.build)]
              /\ restoring' = [restoring EXCEPT ![t] = FALSE]
              /\ toView' = [toView EXCEPT ![t] = Tail(@)]
              /\ UNCHANGED <<epoch, fresh, toHook>>
         [] m.kind = "changed" ->
              \* While it waits for the restore, the LiveView takes no write
              \* of a different tab: the restore comes after it, with it.
              /\ IF ~restoring[t] /\ m.build.rev > view[t].rev
                 THEN Take(t, m.build)
                 ELSE UNCHANGED <<view, base, epoch, fresh, ask, unread>>
              /\ toView' = [toView EXCEPT ![t] = Tail(@)]
              /\ UNCHANGED <<restoring, toHook>>
         [] m.kind = "conflict" /\ Current(t, m) /\ ~restoring[t]
              /\ (m.build = Empty \/ (ByKeep /\ m.build = Text)) ->
              \* The store is empty, or has the text: save the build again on
              \* it, with a copy of the text.
              /\ base' = [base EXCEPT ![t] = Key(view[t])]
              /\ epoch' = [epoch EXCEPT ![t] = fresh]
              /\ fresh' = fresh + 1
              /\ toHook' = [toHook EXCEPT ![t] =
                   Append(@, [kind |-> "save", build |-> view[t], base |-> Key(m.build),
                              epoch |-> fresh, copy |-> ask[t] \/ m.build = Text])]
              /\ ask' = [ask EXCEPT ![t] = FALSE]
              /\ unread' = [unread EXCEPT ![t] = @ \/ m.build = Text]
              /\ toView' = [toView EXCEPT ![t] = Tail(@)]
              /\ UNCHANGED <<view, restoring>>
         [] m.kind = "conflict" /\ Current(t, m) ->
              /\ Take(t, m.build)
              /\ toView' = [toView EXCEPT ![t] = Tail(@)]
              /\ UNCHANGED <<restoring, toHook>>
         [] m.kind = "error" /\ Current(t, m) ->
              \* Keep the build. The next save comes from the stored build.
              \* If the text is still there, the save asks for the copy again.
              \* (The LiveView forgets the text after its own save too: here
              \* it knows the text longer, and that is not a fault.)
              /\ ask' = [ask EXCEPT ![t] = @ \/ (unread[t] /\ m.key = Key(Text))]
              /\ base' = [base EXCEPT ![t] = m.key]
              /\ epoch' = [epoch EXCEPT ![t] = fresh]
              /\ fresh' = fresh + 1
              /\ toView' = [toView EXCEPT ![t] = Tail(@)]
              /\ UNCHANGED <<view, restoring, toHook, unread>>
         [] OTHER ->
              \* An answer of an old epoch, or a second restore.
              /\ toView' = [toView EXCEPT ![t] = Tail(@)]
              /\ UNCHANGED <<view, base, epoch, fresh, restoring, toHook, ask, unread>>
  /\ UNCHANGED <<store, next, counts, stored, copy>>

\* A new LiveView for tab t, with a new epoch. keep: the hook stays, with
\* its queue (a reconnect), or goes away (a reload).
Restart(t, keep) ==
  /\ counts.restarts < MaxRestarts
  /\ view' = [view EXCEPT ![t] = Empty]
  /\ base' = [base EXCEPT ![t] = Key(Empty)]
  /\ epoch' = [epoch EXCEPT ![t] = fresh]
  /\ fresh' = fresh + 1
  /\ restoring' = [restoring EXCEPT ![t] = TRUE]
  /\ toHook' = [toHook EXCEPT ![t] =
       IF ~keep THEN <<Read>>
       ELSE IF ByReads THEN Append(SelectSeq(@, LAMBDA m : m.kind /= "read"), Read)
       ELSE Append(@, Read)]
  /\ toView' = [toView EXCEPT ![t] = <<>>]
  /\ counts' = [counts EXCEPT !.restarts = @ + 1]
  /\ ask' = [ask EXCEPT ![t] = FALSE]
  /\ unread' = [unread EXCEPT ![t] = FALSE]
  /\ UNCHANGED <<store, next, stored, copy>>

\* The user removes the data of the site, with the copy.
Clear ==
  /\ counts.clears < MaxClears
  /\ store' = Empty
  /\ stored' = {}
  /\ copy' = FALSE
  /\ counts' = [counts EXCEPT !.clears = @ + 1]
  /\ UNCHANGED <<view, base, epoch, restoring, toHook, toView, next, fresh, ask, unread>>

Next ==
  \/ \E t \in Tabs :
       Edit(t) \/ Hook(t) \/ Fail(t) \/ View(t) \/ Restart(t, TRUE) \/ Restart(t, FALSE)
  \/ Clear

Spec == Init /\ [][Next]_vars /\ \A t \in Tabs : WF_vars(Hook(t)) /\ WF_vars(View(t))

TypeOK ==
  /\ store = Text \/ store.edits \subseteq 1..MaxEdits
  /\ \A t \in Tabs : view[t].edits \subseteq 1..MaxEdits
  /\ \A t \in Tabs : restoring[t] \in BOOLEAN

\* An edit that was in the store stays in the store (until a clear).
NoLostUpdate == stored \subseteq store.edits

\* The text that the page cannot read stays on the device: in the store, or
\* as the copy (until a clear).
TextStays == Old /\ counts.clears = 0 => store = Text \/ copy

\* With one tab, no other person changes the build. Then the page shows each
\* edit, until a reconnect or a reload.
EditsStay ==
  \A t \in Tabs : Tabs = {t} /\ counts.restarts = 0 => 1..(next - 1) \subseteq view[t].edits

\* When the edits stop and the messages arrive, each tab shows the stored
\* build. Only with no fail and no clear: then a tab keeps its build until
\* its next edit.
Converge == <>[](\A t \in Tabs : view[t] = Shown(store))
=============================================================================
