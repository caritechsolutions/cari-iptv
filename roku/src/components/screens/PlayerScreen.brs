sub init()
    m.cfg = AppConfig()
    m.video = m.top.findNode("video")
    m.errorBox = m.top.findNode("errorBox")
    m.errorText = m.top.findNode("errorText")
    m.errorDetail = m.top.findNode("errorDetail")
    m.banner = m.top.findNode("banner")
    m.black = m.top.findNode("black")
    m.keys = m.top.findNode("keys")
    m.bannerTimer = m.top.findNode("bannerTimer")
    m.top.findNode("bannerLine").color = HexColor(m.cfg.primary)
    m.top.findNode("logoPlate").color = HexColor(m.cfg.surface)
    m.url = ""
    m.live = false
    m.video.observeField("state", "onState")
    m.bannerTimer.observeField("fire", "hideBanner")
    m.progressTimer = m.top.findNode("progressTimer")
    m.progressTimer.observeField("fire", "reportProgress")
    m.item = invalid     ' the film / episode being played (invalid for live TV)

    ' HTTPS streams: trust the system certificate bundle
    agent = CreateObject("roHttpAgent")
    agent.SetCertificatesFile("common:/certs/ca-bundle.crt")
    agent.InitClientCertificates()
    m.video.setHttpAgent(agent)
end sub

sub onContent()
    c = m.top.content
    if c = invalid or c.url = invalid or c.url = "" then return
    m.errorBox.visible = false
    m.top.failed = false
    m.url = c.url
    m.live = (c.live = true)

    node = CreateObject("roSGNode", "ContentNode")
    node.url = c.url
    node.streamFormat = StreamFormat(c.url)
    node.title = c.title
    if m.live then node.live = true

    m.video.control = "stop"
    ' live TV uses its own banner; films keep Roku's progress bar
    m.video.enableUI = (not m.live) and (not m.top.mini)
    m.video.content = node
    m.video.control = "play"

    m.progressTimer.control = "stop"
    m.item = invalid
    if not m.live then
        ' pick up where the viewer stopped, and keep the server told how far they are
        if c.startAt <> invalid and c.startAt > 0 then m.video.seek = c.startAt
        m.item = { type: c.type, id: c.id, nextEpisodeId: 0 }
        if c.nextEpisodeId <> invalid then m.item.nextEpisodeId = c.nextEpisodeId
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
        m.video.enableUI = false
        m.bannerTimer.control = "stop"
        m.banner.visible = false
        m.errorBox.visible = false
    else
        m.black.visible = true
        m.video.translation = [0, 0]
        m.video.width = 1920
        m.video.height = 1080
        m.video.enableUI = not m.live
        if m.live and m.video.content <> invalid then showBanner()
    end if
end sub

sub showBanner()
    m.banner.visible = true
    m.bannerTimer.control = "stop"
    m.bannerTimer.control = "start"
end sub

sub hideBanner()
    m.banner.visible = false
end sub

' Live: the remote goes to our own node so Up/Down/OK reach onKeyEvent below.
' Films: the video node takes it, so pause / rewind / fast-forward work as usual.
function takeFocus() as boolean
    if m.live then
        m.keys.setFocus(true)
    else
        m.video.setFocus(true)
    end if
    return true
end function

function stopPlayback() as boolean
    reportProgress()
    m.progressTimer.control = "stop"
    m.item = invalid
    m.video.control = "stop"
    m.video.content = invalid
    m.bannerTimer.control = "stop"
    m.banner.visible = false
    return true
end function

' The scene decides what closing means: back to the guide's preview window, or stop
sub closePlayer()
    m.errorBox.visible = false
    m.top.closed = true
end sub

sub onState()
    state = m.video.state
    if state = "error" then
        m.errorText.text = m.video.errorMsg + " (code " + m.video.errorCode.ToStr() + ")"
        ' technical detail for support: what the player reported, and for which address
        detail = ""
        if m.video.errorStr <> invalid then detail = m.video.errorStr
        info = m.video.errorInfo
        if info <> invalid then detail = detail + "  " + FormatJson(info)
        m.errorDetail.text = detail + "  " + m.url
        m.banner.visible = false
        m.errorBox.visible = not m.top.mini
        m.top.failed = true
    else if state = "finished" then
        if m.live or m.video.position < 2 then
            ' a live channel never "finishes", and a film does not end at 0:00
            m.errorText.text = "The stream stopped before it started."
            m.errorDetail.text = m.url
            m.banner.visible = false
            m.errorBox.visible = not m.top.mini
            m.top.failed = true
        else
            ' watched to the end: record it as finished, then the next episode or back out
            nextId = 0
            if m.item <> invalid then
                nextId = m.item.nextEpisodeId
                dur = Int(m.video.duration)
                if dur > 0 then m.top.progress = { type: m.item.type, id: m.item.id, position: dur, duration: dur }
                m.item = invalid
            end if
            m.progressTimer.control = "stop"
            if nextId > 0 then
                m.top.playNext = nextId
            else
                closePlayer()
            end if
        end if
    end if
end sub

sub reportProgress()
    if m.item = invalid then return
    watched = Int(m.video.position)
    dur = Int(m.video.duration)
    ' nothing useful to say before playback has really started
    if watched < 5 or dur <= 0 then return
    m.top.progress = { type: m.item.type, id: m.item.id, position: watched, duration: dur }
end sub

function onKeyEvent(key as string, press as boolean) as boolean
    if not press then return false
    if key = "back" then
        closePlayer()
        return true
    end if
    if m.live then
        if key = "up" or key = "down" then
            m.top.findNode("now").text = "Changing channel..."
            m.top.findNode("nxt").text = ""
            showBanner()
            if key = "up" then
                m.top.zap = 1
            else
                m.top.zap = -1
            end if
            return true
        else if key = "OK" or key = "options" then
            if m.banner.visible then
                hideBanner()
            else
                showBanner()
            end if
            return true
        end if
    end if
    return false
end function
