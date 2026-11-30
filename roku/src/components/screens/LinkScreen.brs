sub init()
    m.cfg = AppConfig()
    m.code = m.top.findNode("code")
    m.expires = m.top.findNode("expires")
    m.status = m.top.findNode("status")
    m.pollTimer = m.top.findNode("pollTimer")
    m.tickTimer = m.top.findNode("tickTimer")
    m.retryTimer = m.top.findNode("retryTimer")

    m.top.findNode("heading").text = "Sign in to " + m.cfg.appName
    url = m.top.findNode("url")
    url.text = DisplayHost(m.cfg.apiBase) + "/link"
    url.color = HexColor(m.cfg.primary)
    m.top.findNode("panel").color = HexColor(m.cfg.surface)
    m.top.findNode("version").text = "Version " + m.cfg.version

    m.pollTimer.observeField("fire", "onPollTimer")
    m.tickTimer.observeField("fire", "onTick")
    m.retryTimer.observeField("fire", "onRetry")
    m.deviceCode = ""
    m.interval = 5
    m.expiresAt = 0
end sub

sub onActive()
    if m.top.active then
        startLink()
    else
        m.pollTimer.control = "stop"
        m.tickTimer.control = "stop"
        m.retryTimer.control = "stop"
        m.deviceCode = ""
    end if
end sub

function deviceName() as string
    di = CreateObject("roDeviceInfo")
    name = di.GetFriendlyName()
    if name = invalid or name = "" then name = di.GetModelDisplayName()
    if name = invalid or name = "" then name = "Roku TV"
    return name
end function

sub onRetry()
    startLink()
end sub

sub startLink(note = "" as string)
    if not m.top.active then return
    m.pollTimer.control = "stop"
    m.deviceCode = ""
    m.code.text = "· · · ·"
    m.expires.text = ""
    m.status.text = note
    if note = "" then m.status.text = "Getting your code..."
    RunApi({ tag: "start", method: "POST", path: "/auth/device/start", auth: false, body: { device_name: deviceName(), device_type: "tv" } }, "onStart")
end sub

sub onStart(event as object)
    if not m.top.active then return
    res = event.getData()
    if not res.ok or res.data = invalid then
        m.status.text = res.message + "  Trying again shortly..."
        m.retryTimer.control = "start"
        return
    end if
    m.deviceCode = res.data.device_code
    m.code.text = spaced(res.data.user_code)
    m.interval = Int2(res.data.interval)
    if m.interval < 3 then m.interval = 5
    m.expiresAt = NowSeconds() + Int2(res.data.expires_in)
    m.status.text = "Waiting for you to enter the code. This screen updates by itself."
    onTick()
    m.tickTimer.control = "start"
    schedulePoll()
end sub

' "ABCD-EFGH" -> "A B C D - E F G H" so the code is easy to read from the sofa
function spaced(code as string) as string
    out = ""
    for i = 1 to Len(code)
        if i > 1 then out = out + " "
        out = out + Mid(code, i, 1)
    end for
    return out
end function

sub schedulePoll()
    m.pollTimer.control = "stop"
    m.pollTimer.duration = m.interval
    m.pollTimer.control = "start"
end sub

sub onPollTimer()
    if not m.top.active or m.deviceCode = "" then return
    RunApi({ tag: m.deviceCode, method: "POST", path: "/auth/device/poll", auth: false, saveSession: true, body: { device_code: m.deviceCode } }, "onPoll")
end sub

sub onPoll(event as object)
    res = event.getData()
    if not m.top.active or res.tag <> m.deviceCode then return
    if res.ok then
        m.tickTimer.control = "stop"
        m.status.text = "Signed in. Loading..."
        m.deviceCode = ""
        m.top.linked = true
    else if res.code = "AUTHORIZATION_PENDING" then
        schedulePoll()
    else if res.code = "SLOW_DOWN" then
        m.interval = m.interval + 5
        schedulePoll()
    else if res.code = "NETWORK" then
        m.status.text = "Reconnecting to the server..."
        schedulePoll()
    else if res.code = "ACCESS_DENIED" then
        startLink("That sign-in was declined. Getting a new code...")
    else
        ' expired or unknown: get a fresh code
        startLink()
    end if
end sub

sub onTick()
    if m.deviceCode = "" then return
    remaining = m.expiresAt - NowSeconds()
    if remaining <= 0 then
        startLink()
        return
    end if
    mins = Int(remaining / 60)
    secs = remaining mod 60
    s = secs.ToStr()
    if secs < 10 then s = "0" + s
    m.expires.text = "Code expires in " + mins.ToStr() + ":" + s
end sub
