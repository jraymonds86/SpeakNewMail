(*
    SpeakNewMail.applescript — stay-open applet
    ────────────────────────────────────────────────────────────────────────
    Companion: SpeakNewMail.scpt (the rule stub) inspects each incoming
    message in Mail's own context — junk check, recency check, dedup — and
    forwards only the survivors here as two parallel lists (senders,
    subjects) via enqueueBatch. This applet never queries Mail about a
    specific message; it just queues and speaks.

    SPEAKING GATES (in the idle handler)
      • Audio gate — if anything else is playing audio (coreaudiod holds a
        power assertion), we DO NOT speak. This gate is absolute: the queue
        waits, indefinitely, for quiet. We never talk over your music/calls.
      • Mail-busy gate — if Mail is mid-sync we wait too, BUT this one is
        subject to maxQueueAgeSeconds, because Mail's busy flag occasionally
        sticks and we don't want to defer forever over a stale flag.

    Note: a long stretch of audio lets the queue grow, but announcements are
    capped at maxAnnouncePerBatch ("…and N more"), so you won't get an
    endless readout when the audio finally stops.

    Must be exported as a STAY-OPEN APPLICATION (Export → Application,
    ☑︎ Stay open after run handler). Set `debug` to false once it's working.

    Manual test (with the applet running):
       tell application "SpeakNewMail" to ¬
         enqueueBatch({"Test User"}, {"Q4 2025 results"})
*)

-- ───── User preferences ──────────────────────────────────────────────────

property theVoice : "Serena (Premium)"
property voiceVolume : "0.7"
property maxAnnouncePerBatch : 5
property idleInterval : 2
property maxQueueAgeSeconds : 30 -- applies to the Mail-busy gate only

property debug : true
property logPath : "~/SpeakNewMail.log"

-- ───── Internal state ────────────────────────────────────────────────────

property pendingMessages : {}
property queuedAt : missing value
property firstIdleSkipped : false

-- ───── Launch ────────────────────────────────────────────────────────────

on run
	logLine("applet launched")
end run

-- ───── Entry point from the stub ────────────────────────────────────────

on enqueueBatch(senderList, subjectList)
	set n to count of senderList
	logLine("enqueueBatch: " & n & " message(s)")
	repeat with i from 1 to n
		try
			my enqueueMessage(item i of senderList, item i of subjectList)
		on error errMsg
			logLine("  ! batch entry error: " & errMsg)
		end try
	end repeat
end enqueueBatch

on enqueueMessage(senderName, theSubject)
	if senderName is "" or senderName is missing value then
		set senderName to "unknown sender"
	end if
	set end of pendingMessages to {sndr:senderName, subj:theSubject}
	if queuedAt is missing value then set queuedAt to (current date)
	logLine("  queued: from=" & senderName & "  subj=" & theSubject & "  size=" & (count of pendingMessages))
end enqueueMessage

-- ───── Idle handler ──────────────────────────────────────────────────────

on idle
	if not firstIdleSkipped then
		set firstIdleSkipped to true
		logLine("idle: first tick skipped")
		return idleInterval
	end if
	
	if (count of pendingMessages) is 0 then
		logLine("idle: queue empty, quitting")
		quit
		return idleInterval
	end if
	
	-- Audio gate (absolute): never talk over other sound. Defer and retry.
	if isAudioPlaying() then
		logLine("idle: audio playing, deferring")
		return idleInterval
	end if
	
	-- Mail-busy gate (timed): wait while Mail syncs, but flush after
	-- maxQueueAgeSeconds in case the busy flag is stuck.
	set queueAge to ((current date) - queuedAt)
	set timedOut to (queueAge ≥ maxQueueAgeSeconds)
	if (not mailIsIdle()) and (not timedOut) then
		logLine("idle: mail busy, deferring (age=" & queueAge & "s)")
		return idleInterval
	end if
	
	speakQueue()
	set pendingMessages to {}
	set queuedAt to missing value
	return idleInterval
end idle

-- ───── Speech ────────────────────────────────────────────────────────────

on speakQueue()
	set msgCount to count of pendingMessages
	logLine("speaking " & msgCount & " message(s)")
	
	if msgCount is 1 then
		speak("You have mail. One new message.")
	else
		speak("You have mail. " & (msgCount as string) & " new messages.")
	end if
	
	set processedCount to 0
	repeat with msgRecord in pendingMessages
		if processedCount ≥ maxAnnouncePerBatch then exit repeat
		set processedCount to processedCount + 1
		
		set senderName to sanitize(sndr of msgRecord)
		set rawSubject to subj of msgRecord
		set msgKind to classifySubject(rawSubject)
		set cleanSubject to sanitize(stripReplyPrefix(rawSubject))
		
		if cleanSubject is "" then
			speak("New " & msgKind & " from " & senderName & ". No subject.")
		else
			speak("New " & msgKind & " from " & senderName & ". Subject, " & cleanSubject & ".")
		end if
	end repeat
	
	if processedCount < msgCount then
		speak("And " & ((msgCount - processedCount) as string) & " more.")
	end if
	
	logLine("speaking done")
end speakQueue

on speak(txt)
	try
		say "[[volm " & voiceVolume & "]]" & txt using theVoice
	on error
		say txt
	end try
end speak

-- ───── Subject helpers ───────────────────────────────────────────────────

on classifySubject(s)
	if s starts with "Re:" or s starts with "RE:" or s starts with "re:" then return "reply"
	if s starts with "Fwd:" or s starts with "FWD:" or s starts with "fwd:" then return "forward"
	if s starts with "Fw:" or s starts with "FW:" or s starts with "fw:" then return "forward"
	return "message"
end classifySubject

on stripReplyPrefix(s)
	repeat
		set didStrip to false
		repeat with pfx in {"Re: ", "RE: ", "re: ", "Fwd: ", "FWD: ", "fwd: ", "Fw: ", "FW: ", "fw: "}
			set p to pfx as string
			if s starts with p then
				if (length of s) > (length of p) then
					set s to text ((length of p) + 1) thru -1 of s
				else
					set s to ""
				end if
				set didStrip to true
			end if
		end repeat
		if not didStrip then exit repeat
	end repeat
	return s
end stripReplyPrefix

-- ───── Speech sanitization ───────────────────────────────────────────────
-- TTS reads " after a number as "inches" and ' as "feet", and treats
-- [[ ]] as inline speech commands. Strip / normalize before speaking.

on sanitize(s)
	set s to my replaceText(s, "\"", " ")
	set s to my replaceText(s, "“", " ")
	set s to my replaceText(s, "”", " ")
	set s to my replaceText(s, "‘", " ")
	set s to my replaceText(s, "’", "'")
	set s to my replaceText(s, "[[", " ")
	set s to my replaceText(s, "]]", " ")
	set s to my replaceText(s, "<", " ")
	set s to my replaceText(s, ">", " ")
	set s to my collapseWhitespace(s)
	return s
end sanitize

on replaceText(src, find, repl)
	if src does not contain find then return src
	set savedTID to AppleScript's text item delimiters
	set AppleScript's text item delimiters to find
	set parts to text items of src
	set AppleScript's text item delimiters to repl
	set joined to parts as string
	set AppleScript's text item delimiters to savedTID
	return joined
end replaceText

on collapseWhitespace(s)
	repeat while s contains "  "
		set s to my replaceText(s, "  ", " ")
	end repeat
	if s is " " then return ""
	if s is "" then return s
	if s starts with " " then set s to text 2 thru -1 of s
	if s is "" then return s
	if s ends with " " then set s to text 1 thru -2 of s
	return s
end collapseWhitespace

-- ───── Environment checks ───────────────────────────────────────────────

on mailIsIdle()
	try
		tell application "Mail" to set bgCount to background activity count
		return bgCount is 0
	on error
		return true
	end try
end mailIsIdle

-- coreaudiod holds a power assertion while audio is actively playing,
-- so this is a reliable proxy for "something else is making sound".
on isAudioPlaying()
	try
		set pmsetOutput to do shell script "pmset -g assertions"
		return pmsetOutput contains "coreaudiod"
	on error
		return false
	end try
end isAudioPlaying

-- ───── Logging ───────────────────────────────────────────────────────────

on logLine(msg)
	if not debug then return
	try
		do shell script "printf '%s  %s\\n' \"$(date '+%H:%M:%S')\" " & quoted form of (msg as string) & " >> " & logPath
	end try
end logLine
