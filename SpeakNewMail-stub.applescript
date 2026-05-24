(*
    SpeakNewMail-stub.applescript — Mail rule stub
    ────────────────────────────────────────────────────────────────────────
    Mail's "Run AppleScript" rule picker only shows compiled .scpt files.
    This is the file Mail sees and invokes. It does all message inspection
    here, inside Mail's own process, then forwards plain text to
    SpeakNewMail.app.

    THE SETTLE DELAY (settleDelay) is critical. When new mail arrives, the
    message references Mail passes in theMessages can be POSITIONAL
    ("message 1 of inbox"), and at the instant the rule fires the new
    message isn't fully indexed yet — so "message 1" still resolves to
    whatever was previously on top (often the message you have selected).
    Waiting a few seconds lets Mail finish indexing so the references point
    at the actual new arrival. Without this delay the script narrates the
    wrong (usually selected) message. This mirrors the `delay 3.5` in the
    original working script.

    FILTERS APPLIED HERE
      • junk      — skipped unless announceJunk is true
      • recency   — only mail received within freshWindowSeconds (stops old
                    messages being read aloud during a sync / reconnect)
      • dedup     — skips any Message-ID already announced (capped file)

    INSTALL
       Save as compiled .scpt at:
         ~/Library/Application Scripts/com.apple.mail/SpeakNewMail.scpt
       Select "SpeakNewMail" in the rule's Run AppleScript picker.
       Install SpeakNewMail.app (stay-open applet) for it to forward to.
*)

property announceJunk : false
property settleDelay : 3.5 -- seconds; wait for Mail to index the new message
property freshWindowSeconds : 600 -- 10 minutes
property seenIdsPath : "~/.speaknewmail_seen"
property maxSeenIds : 1000

using terms from application "Mail"
	on perform mail action with messages theMessages
		-- Load-bearing: let Mail finish committing the new message so the
		-- references below resolve to it, not to the currently-selected one.
		delay settleDelay
		
		set nowDate to current date
		set seenIds to my loadSeenIds()
		set senderList to {}
		set subjectList to {}
		set idsToRemember to {}
		
		tell application "Mail"
			repeat with msg in theMessages
				try
					if announceJunk or (not (junk mail status of msg)) then
						set ageSeconds to nowDate - (date received of msg)
						if ageSeconds ≤ freshWindowSeconds then
							try
								set msgId to (message id of msg) as string
							on error
								set msgId to "int:" & ((id of msg) as string)
							end try
							if (seenIds does not contain msgId) and (idsToRemember does not contain msgId) then
								set end of senderList to (extract name from sender of msg)
								set end of subjectList to ((subject of msg) as string)
								set end of idsToRemember to msgId
							end if
						else
							my logStub("ignored old mail (" & (ageSeconds div 60) & " min old)")
						end if
					end if
				on error errMsg
					my logStub("extract error: " & errMsg)
				end try
			end repeat
		end tell
		
		if (count of senderList) is 0 then return
		
		try
			tell application "SpeakNewMail" to enqueueBatch(senderList, subjectList)
			my rememberIds(idsToRemember)
		on error errMsg
			my logStub("forward error: " & errMsg)
		end try
	end perform mail action with messages
end using terms from

on loadSeenIds()
	try
		set raw to do shell script "cat " & seenIdsPath & " 2>/dev/null"
		if raw is "" then return {}
		set savedTID to AppleScript's text item delimiters
		set AppleScript's text item delimiters to linefeed
		set theIds to text items of raw
		set AppleScript's text item delimiters to savedTID
		return theIds
	on error
		return {}
	end try
end loadSeenIds

on rememberIds(idList)
	if (count of idList) is 0 then return
	try
		set savedTID to AppleScript's text item delimiters
		set AppleScript's text item delimiters to linefeed
		set blob to idList as string
		set AppleScript's text item delimiters to savedTID
		do shell script "printf '%s\\n' " & quoted form of blob & " >> " & seenIdsPath & ¬
			" && tail -n " & maxSeenIds & " " & seenIdsPath & " > " & seenIdsPath & ".tmp" & ¬
			" && mv " & seenIdsPath & ".tmp " & seenIdsPath
	on error errMsg
		my logStub("rememberIds error: " & errMsg)
	end try
end rememberIds

on logStub(msg)
	try
		do shell script "printf '%s  stub: %s\\n' \"$(date '+%H:%M:%S')\" " & quoted form of (msg as string) & " >> ~/SpeakNewMail.log"
	end try
end logStub
