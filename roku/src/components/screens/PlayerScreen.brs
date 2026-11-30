sub init()
    m.video = m.top.findNode("video")
    m.errorBox = m.top.findNode("errorBox")
    m.errorText = m.top.findNode("errorText")
    m.errorDetail = m.top.findNode("errorDetail")
    m.url = ""
    m.live = false
    m.video.observeField("state", "onState")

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
    m.url = c.url
    m.live = (c.live = true)

    node = CreateObject("roSGNode", "ContentNode")
    node.url = c.url
    node.streamFormat = StreamFormat(c.url)
    node.title = c.title
    if c.live = true then node.live = true

    m.video.control = "stop"
    m.video.content = node
    m.video.control = "play"
end sub

function takeFocus() as boolean
    m.video.setFocus(true)
    return true
end function

function stopPlayback() as boolean
    m.video.control = "stop"
    m.video.content = invalid
    return true
end function

sub closePlayer()
    stopPlayback()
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
        m.errorBox.visible = true
        m.top.setFocus(true)
    else if state = "finished" then
        if m.live or m.video.position < 2 then
            ' a live channel never "finishes", and a film does not end at 0:00
            m.errorText.text = "The stream stopped before it started."
            m.errorDetail.text = m.url
            m.errorBox.visible = true
        else
            closePlayer()
        end if
    end if
end sub

function onKeyEvent(key as string, press as boolean) as boolean
    if not press then return false
    if key = "back" then
        closePlayer()
        return true
    end if
    return false
end function
