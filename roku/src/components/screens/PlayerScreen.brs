' Video playback.
'   Live TV : banner with now/next, Up/Down to change channel, and "mini" mode (the small
'             preview window over the programme guide).
'   Films / episodes : the app's own controls (OK shows them), Left/Right to move 10 seconds,
'             Skip Intro, and an Up Next countdown at the credits, as in the web player.

sub init()
    m.cfg = AppConfig()
    m.video = m.top.findNode("video")
    m.black = m.top.findNode("black")
    m.busy = m.top.findNode("busy")
    m.keys = m.top.findNode("keys")
    m.errorBox = m.top.findNode("errorBox")
    m.errorText = m.top.findNode("errorText")
    m.errorDetail = m.top.findNode("errorDetail")

    ' live banner
    m.banner = m.top.findNode("banner")
    m.bannerTimer = m.top.findNode("bannerTimer")
    m.top.findNode("bannerLine").color = HexColor(m.cfg.primary)
    m.top.findNode("logoPlate").color = HexColor(m.cfg.surface)
    m.bannerTimer.observeField("fire", "hideBanner")
    m.nowTrack = m.top.findNode("nowTrack")
    m.nowFill = m.top.findNode("nowFill")
    m.nowFill.color = HexColor(m.cfg.primary)
    m.nowStart = 0
    m.nowEnd = 0

    ' film / episode controls
    m.osd = m.top.findNode("osd")
    m.osdTimer = m.top.findNode("osdTimer")
    m.osdState = m.top.findNode("osdState")
    m.fill = m.top.findNode("fill")
    m.knob = m.top.findNode("knob")
    m.elapsed = m.top.findNode("elapsed")
    m.remaining = m.top.findNode("remaining")
    m.osdButtonsGroup = m.top.findNode("osdButtons")
    m.fill.color = HexColor(m.cfg.primary)
    m.osdTimer.observeField("fire", "onOsdTimer")
    m.osdButtons = []
    m.osdCursor = 0

    ' skip intro / up next
    m.skip = m.top.findNode("skip")
    m.top.findNode("skipPlate").color = HexColor(m.cfg.primary)
    m.upnext = m.top.findNode("upnext")
    m.top.findNode("nextPlate").color = HexColor(m.cfg.surface)
    m.top.findNode("nextLine").color = HexColor(m.cfg.primary)
    m.nextCountLabel = m.top.findNode("nextCount")
    m.nextButtonsGroup = m.top.findNode("nextButtons")
    m.nextTimer = m.top.findNode("nextTimer")
    m.nextTimer.observeField("fire", "onNextTick")
    m.nextButtons = []
    m.nextCursor = 0

    m.progressTimer = m.top.findNode("progressTimer")
    m.progressTimer.observeField("fire", "reportProgress")

    m.url = ""
    m.live = false
    m.item = invalid     ' the film / episode being played (invalid for live TV)
    resetVodState()

    m.video.observeField("state", "onState")
    m.video.observeField("position", "onPosition")

    ' HTTPS streams: trust the system certificate bundle
    agent = CreateObject("roHttpAgent")
    agent.SetCertificatesFile("common:/certs/ca-bundle.crt")
    agent.InitClientCertificates()
    m.video.setHttpAgent(agent)
end sub

sub resetVodState()
    m.panel = ""             ' which overlay has the remote: "" | "osd" | "upnext"
    m.skipDone = false       ' the intro has been skipped or has passed
    m.creditsSeen = false    ' Up Next was already offered at the credits
    m.nextAtEnd = false      ' Up Next is showing because the episode ended
    m.nextCount = 0
    m.seekTarget = invalid
    m.seekStamp = 0
    m.osd.visible = false
    m.skip.visible = false
    m.upnext.visible = false
    m.osdTimer.control = "stop"
    m.nextTimer.control = "stop"
end sub

' ---------- start ----------
sub onContent()
    c = m.top.content
    if c = invalid or c.url = invalid or c.url = "" then return
    m.errorBox.visible = false
    m.top.failed = false
    m.url = c.url
    m.live = (c.live = true)
    resetVodState()

    node = CreateObject("roSGNode", "ContentNode")
    node.url = c.url
    node.streamFormat = StreamFormat(c.url)
    node.title = c.title
    if m.live then node.live = true

    m.video.control = "stop"
    m.video.enableUI = false
    m.video.content = node
    m.video.control = "play"

    m.progressTimer.control = "stop"
    m.item = invalid
    if not m.live then
        ' pick up where the viewer stopped, and keep the server told how far they are
        if c.startAt <> invalid and c.startAt > 0 then m.video.seek = c.startAt
        m.item = { type: c.type, id: c.id, nextEpisodeId: 0, nextTitle: "", introStart: -1, introEnd: -1, creditsStart: -1 }
        if c.nextEpisodeId <> invalid then m.item.nextEpisodeId = c.nextEpisodeId
        if c.nextTitle <> invalid then m.item.nextTitle = c.nextTitle
        if c.introStart <> invalid then m.item.introStart = c.introStart
        if c.introEnd <> invalid then m.item.introEnd = c.introEnd
        if c.creditsStart <> invalid then m.item.creditsStart = c.creditsStart
        m.top.findNode("osdTitle").text = c.title
        buildOsdButtons()
        m.progressTimer.control = "start"
    end if

    if m.live then
        name = c.title
        if c.number <> invalid and c.number > 0 then name = c.number.ToStr() + "   " + name
        m.top.findNode("channel").text = name
        m.top.findNode("logo").uri = c.logo
        nowText = "No programme information"
        if c.now <> invalid and c.now <> "" then nowText = "Now:   " + c.now
        m.top.findNode("now").text = nowText
        nextText = ""
        if c.nxt <> invalid and c.nxt <> "" then nextText = "Next:  " + c.nxt
        m.top.findNode("nxt").text = nextText
        m.nowStart = 0
        m.nowEnd = 0
        if c.nowStart <> invalid and c.nowEnd <> invalid and c.nowEnd > c.nowStart then
            m.nowStart = c.nowStart
            m.nowEnd = c.nowEnd
        end if
        if not m.top.mini then showBanner()
    else
        m.banner.visible = false
    end if
end sub

' Full screen, or the small preview window over the programme guide (same video, no reload)
sub applyMode()
    if m.top.mini then
        m.black.visible = false
        m.video.translation = [1290, 120]
        m.video.width = 540
        m.video.height = 304
        m.bannerTimer.control = "stop"
        m.banner.visible = false
        m.errorBox.visible = false
        m.busy.visible = false
    else
        m.black.visible = true
        m.video.translation = [0, 0]
        m.video.width = 1920
        m.video.height = 1080
        if m.live and m.video.content <> invalid then showBanner()
    end if
end sub

' ---------- live banner ----------
sub showBanner()
    ' how far through the programme on air (whole-number arithmetic: these are timestamps)
    now = CreateObject("roDateTime").AsSeconds()
    if m.nowEnd > m.nowStart and now >= m.nowStart and now < m.nowEnd then
        m.nowFill.width = ((now - m.nowStart) * 900) \ (m.nowEnd - m.nowStart)
        m.nowTrack.visible = true
        m.nowFill.visible = true
    else
        m.nowTrack.visible = false
        m.nowFill.visible = false
    end if
    m.banner.visible = true
    m.bannerTimer.control = "stop"
    m.bannerTimer.control = "start"
end sub

sub hideBanner()
    m.banner.visible = false
end sub

' ---------- buttons (controls bar and Up Next card) ----------
function makeButtons(group as object, labels as object) as object
    group.removeChildrenIndex(group.getChildCount(), 0)
    out = []
    x = 0
    for each b in labels
        g = group.createChild("Group")
        g.translation = [x, 0]
        plate = g.createChild("Rectangle")
        plate.height = 64
        text = g.createChild("Label")
        font = CreateObject("roSGNode", "Font")
        font.uri = "font:BoldSystemFontFile"
        font.size = 26
        text.font = font
        text.text = b.label
        text.height = 64
        text.vertAlign = "center"
        text.translation = [26, 0]
        w = text.boundingRect().width + 52
        plate.width = w
        out.Push({ name: b.name, plate: plate, text: text })
        x = x + w + 16
    end for
    return out
end function

sub paintButtons(buttons as object, cursor as integer)
    for i = 0 to buttons.Count() - 1
        b = buttons[i]
        if i = cursor then
            b.plate.color = HexColor(m.cfg.primary)
            b.text.color = "0xFFFFFFFF"
        else
            b.plate.color = "0xFFFFFF26"
            b.text.color = "0xFFFFFFCC"
        end if
    end for
end sub

sub buildOsdButtons()
    defs = [
        { name: "restart", label: "Start over" }
        { name: "back10", label: "- 10 sec" }
        { name: "toggle", label: "Pause" }
        { name: "fwd10", label: "+ 10 sec" }
    ]
    if m.item <> invalid and m.item.nextEpisodeId > 0 then defs.Push({ name: "next", label: "Next episode" })
    m.osdButtons = makeButtons(m.osdButtonsGroup, defs)
    m.osdCursor = 2
    paintButtons(m.osdButtons, m.osdCursor)
end sub

' ---------- controls bar ----------
sub showOsd()
    if m.live or m.item = invalid then return
    if m.panel = "upnext" then return
    m.panel = "osd"
    m.osd.visible = true
    m.skip.visible = false
    updateOsd()
    paintButtons(m.osdButtons, m.osdCursor)
    m.osdTimer.control = "stop"
    m.osdTimer.control = "start"
end sub

'' The bar on its own, while the viewer moves through the film with Left / Right: it shows
' where they are but does not take the remote, so Left / Right keep moving.
sub showBar()
    if m.live or m.item = invalid or m.panel <> "" then return
    m.osd.visible = true
    m.skip.visible = false
    updateOsd()
    paintButtons(m.osdButtons, -1)
    m.osdTimer.control = "stop"
    m.osdTimer.control = "start"
end sub

sub hideOsd()
    m.osd.visible = false
    m.osdTimer.control = "stop"
    if m.panel = "osd" then m.panel = ""
end sub

sub onOsdTimer()
    ' stays up while paused, so the viewer can see where they stopped
    if m.video.state = "paused" then
        m.osdTimer.control = "start"
    else
        hideOsd()
    end if
end sub

sub updateOsd()
    watched = Int(m.video.position)
    dur = Int(m.video.duration)
    if dur <= 0 then
        m.fill.width = 0
        m.knob.translation = [82, 850]
        m.elapsed.text = ClockTime(watched)
        m.remaining.text = ""
    else
        if watched > dur then watched = dur
        w = (watched * 1740) \ dur
        m.fill.width = w
        m.knob.translation = [82 + w, 850]
        m.elapsed.text = ClockTime(watched)
        m.remaining.text = "-" + ClockTime(dur - watched)
    end if
    stateText = ""
    if m.video.state = "paused" then stateText = "Paused"
    if m.video.state = "buffering" then stateText = "Loading..."
    m.osdState.text = stateText
    ' the middle button says what OK will do
    for each b in m.osdButtons
        if b.name = "toggle" then
            label = "Pause"
            if m.video.state = "paused" then label = "Play"
            if b.text.text <> label then b.text.text = label
        end if
    end for
end sub

sub togglePause()
    if m.video.state = "paused" then
        m.video.control = "resume"
    else if m.video.state = "playing" or m.video.state = "buffering" then
        m.video.control = "pause"
    end if
end sub

sub seekBy(delta as integer)
    dur = Int(m.video.duration)
    ' quick repeated presses add up: start from the last place asked for until the player gets there
    base = Int(m.video.position)
    now = CreateObject("roDateTime").AsSeconds()
    if m.seekTarget <> invalid and now - m.seekStamp <= 2 then base = m.seekTarget
    target = base + delta
    m.seekStamp = now
    if dur > 0 and target > dur - 5 then target = dur - 5
    if target < 0 then target = 0
    m.seekTarget = target
    m.video.seek = target
end sub

sub osdAction(name as string)
    if name = "restart" then
        m.video.seek = 0
        m.skipDone = false
        m.creditsSeen = false
    else if name = "back10" then
        seekBy(-10)
    else if name = "fwd10" then
        seekBy(10)
    else if name = "toggle" then
        togglePause()
    else if name = "next" then
        goNext()
    end if
end sub

' ---------- skip intro / up next ----------
sub onPosition()
    if m.live or m.item = invalid then return
    t = Int(m.video.position)
    if m.osd.visible then updateOsd()

    ' Skip Intro while inside the intro
    it = m.item
    if it.introStart >= 0 and t >= it.introStart and t < it.introEnd - 1 then
        if not m.skipDone and m.panel = "" and not m.osd.visible then m.skip.visible = true
    else
        m.skip.visible = false
        if it.introEnd > 0 and t >= it.introEnd then m.skipDone = true
    end if

    ' Up Next when the credits start
    if it.creditsStart > 0 and it.nextEpisodeId > 0 and not m.creditsSeen and t >= it.creditsStart then
        m.creditsSeen = true
        showUpNext(false)
    end if
end sub

sub skipIntro()
    if m.item = invalid or m.item.introEnd <= 0 then return
    m.video.seek = m.item.introEnd
    m.skipDone = true
    m.skip.visible = false
end sub

sub showUpNext(atEnd as boolean)
    if m.item = invalid or m.item.nextEpisodeId <= 0 then return
    hideOsd()
    m.skip.visible = false
    m.nextAtEnd = atEnd
    m.panel = "upnext"
    m.top.findNode("nextTitle").text = m.item.nextTitle
    second = "Watch credits"
    if atEnd then second = "Close"
    m.nextButtons = makeButtons(m.nextButtonsGroup, [{ name: "now", label: "Play now" }, { name: "cancel", label: second }])
    m.nextCursor = 0
    paintButtons(m.nextButtons, m.nextCursor)
    m.nextCount = 15
    m.nextCountLabel.text = "Starts in 15 seconds"
    m.upnext.visible = true
    m.nextTimer.control = "start"
end sub

sub onNextTick()
    m.nextCount = m.nextCount - 1
    if m.nextCount <= 0 then
        goNext()
    else if m.nextCount = 1 then
        m.nextCountLabel.text = "Starts in 1 second"
    else
        m.nextCountLabel.text = "Starts in " + m.nextCount.ToStr() + " seconds"
    end if
end sub

sub closeUpNext()
    m.nextTimer.control = "stop"
    m.upnext.visible = false
    if m.panel = "upnext" then m.panel = ""
end sub

' Leave this episode as finished and ask for the next one
sub goNext()
    if m.item = invalid or m.item.nextEpisodeId <= 0 then return
    nextId = m.item.nextEpisodeId
    dur = Int(m.video.duration)
    if dur > 0 then m.top.progress = { type: m.item.type, id: m.item.id, position: dur, duration: dur }
    m.item = invalid
    m.progressTimer.control = "stop"
    closeUpNext()
    hideOsd()
    m.top.playNext = nextId
end sub

' ---------- focus / stop ----------
' The remote goes to our own node, so every key reaches onKeyEvent below
function takeFocus() as boolean
    m.keys.setFocus(true)
    return true
end function

function stopPlayback() as boolean
    reportProgress()
    m.progressTimer.control = "stop"
    m.item = invalid
    resetVodState()
    m.video.control = "stop"
    m.video.content = invalid
    m.bannerTimer.control = "stop"
    m.banner.visible = false
    m.busy.visible = false
    return true
end function

' The scene decides what closing means: back to the guide's preview window, or stop
sub closePlayer()
    m.errorBox.visible = false
    m.top.closed = true
end sub

sub reportProgress()
    if m.item = invalid then return
    watched = Int(m.video.position)
    dur = Int(m.video.duration)
    ' nothing useful to say before playback has really started
    if watched < 5 or dur <= 0 then return
    m.top.progress = { type: m.item.type, id: m.item.id, position: watched, duration: dur }
end sub

' ---------- player state ----------
sub showError(text as string, detail as string)
    resetVodState()
    m.busy.visible = false
    m.banner.visible = false
    m.errorText.text = text
    m.errorDetail.text = detail
    m.errorBox.visible = not m.top.mini
    m.top.failed = true
end sub

sub onState()
    state = m.video.state
    m.busy.visible = (state = "buffering" and not m.top.mini and not m.errorBox.visible)
    if m.osd.visible then updateOsd()

    if state = "error" then
        ' technical detail for support: what the player reported, and for which address
        detail = ""
        if m.video.errorStr <> invalid then detail = m.video.errorStr
        info = m.video.errorInfo
        if info <> invalid then detail = detail + "  " + FormatJson(info)
        showError(m.video.errorMsg + " (code " + m.video.errorCode.ToStr() + ")", detail + "  " + m.url)

    else if state = "finished" then
        if m.live or m.video.position < 2 then
            ' a live channel never "finishes", and a film does not end at 0:00
            showError("The stream stopped before it started.", m.url)
        else if m.item <> invalid and m.item.nextEpisodeId > 0 and not m.creditsSeen then
            ' no credits marker: offer the next episode now that this one has ended
            dur = Int(m.video.duration)
            if dur > 0 then m.top.progress = { type: m.item.type, id: m.item.id, position: dur, duration: dur }
            m.creditsSeen = true
            showUpNext(true)
        else if m.panel = "upnext" then
            ' the credits ran out while Up Next was counting: let it finish counting
            m.nextAtEnd = true
        else
            if m.item <> invalid then
                dur = Int(m.video.duration)
                if dur > 0 then m.top.progress = { type: m.item.type, id: m.item.id, position: dur, duration: dur }
                m.item = invalid
            end if
            m.progressTimer.control = "stop"
            closePlayer()
        end if
    end if
end sub

' ---------- remote ----------
function onKeyEvent(key as string, press as boolean) as boolean
    if not press then return false

    if m.errorBox.visible then
        if key = "back" then closePlayer()
        return true
    end if

    ' ----- live TV -----
    if m.live then
        if key = "back" then
            closePlayer()
        else if key = "up" or key = "down" then
            m.top.findNode("now").text = "Changing channel..."
            m.top.findNode("nxt").text = ""
            m.nowEnd = 0
            showBanner()
            if key = "up" then
                m.top.zap = 1
            else
                m.top.zap = -1
            end if
        else if key = "OK" or key = "options" then
            if m.banner.visible then
                hideBanner()
            else
                showBanner()
            end if
        end if
        return true
    end if

    ' ----- Up Next card -----
    if m.panel = "upnext" then
        if key = "left" or key = "right" then
            m.nextCursor = 1 - m.nextCursor
            paintButtons(m.nextButtons, m.nextCursor)
        else if key = "OK" or key = "play" then
            if m.nextButtons[m.nextCursor].name = "now" then
                goNext()
            else
                dismissUpNext()
            end if
        else if key = "back" then
            dismissUpNext()
        end if
        return true
    end if

    ' ----- controls bar -----
    if m.panel = "osd" then
        m.osdTimer.control = "stop"
        m.osdTimer.control = "start"
        if key = "left" then
            if m.osdCursor > 0 then m.osdCursor = m.osdCursor - 1
            paintButtons(m.osdButtons, m.osdCursor)
        else if key = "right" then
            if m.osdCursor < m.osdButtons.Count() - 1 then m.osdCursor = m.osdCursor + 1
            paintButtons(m.osdButtons, m.osdCursor)
        else if key = "OK" then
            osdAction(m.osdButtons[m.osdCursor].name)
            updateOsd()
        else if key = "play" then
            togglePause()
        else if key = "rewind" or key = "replay" then
            seekBy(-30)
        else if key = "fastforward" then
            seekBy(30)
        else if key = "back" or key = "up" or key = "down" then
            hideOsd()
        end if
        return true
    end if

    ' ----- just watching -----
    if key = "back" then
        closePlayer()
    else if key = "OK" then
        if m.skip.visible then
            skipIntro()
        else
            showOsd()
        end if
    else if key = "play" then
        togglePause()
        showBar()
    else if key = "left" then
        seekBy(-10)
        showBar()
    else if key = "right" then
        seekBy(10)
        showBar()
    else if key = "rewind" or key = "replay" then
        seekBy(-30)
        showBar()
    else if key = "fastforward" then
        seekBy(30)
        showBar()
    else if key = "down" or key = "up" or key = "options" then
        showOsd()
    end if
    return true
end function

' "Watch credits" (keep playing) or, once the episode has ended, leave the player
sub dismissUpNext()
    atEnd = m.nextAtEnd
    closeUpNext()
    if atEnd or m.video.state = "finished" then
        m.item = invalid
        m.progressTimer.control = "stop"
        closePlayer()
    end if
end sub
