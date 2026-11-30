sub init()
    m.cfg = AppConfig()
    m.bg = m.top.findNode("bg")
    m.home = m.top.findNode("home")
    m.link = m.top.findNode("link")
    m.player = m.top.findNode("player")
    m.loading = m.top.findNode("loading")
    m.errorBox = m.top.findNode("errorBox")
    m.errorText = m.top.findNode("errorText")
    m.bg.color = HexColor(m.cfg.background)
    m.top.backgroundColor = HexColor(m.cfg.background)
    m.top.backgroundUri = ""
    m.launched = false
    m.ent = invalid

    m.link.observeField("linked", "onLinked")
    m.home.observeField("playRequest", "onPlayRequest")
    m.home.observeField("signedOut", "onSignedOut")
    m.home.observeField("authLost", "onSignedOut")
    m.player.observeField("closed", "onPlayerClosed")
    m.player.observeField("zap", "onZap")
    m.zapDelta = 0
    m.zapTries = 0

    if HasSession() then
        bootstrap()
    else
        showLink()
    end if
end sub

' ---------- which screen is up ----------
sub showOnly(name as string)
    m.loading.visible = (name = "loading")
    m.errorBox.visible = (name = "error")
    m.link.visible = (name = "link")
    m.home.visible = (name = "home" or name = "player")
    m.player.visible = (name = "player")
    m.link.active = (name = "link")
    m.screen = name
    if name = "loading" or name = "error" then m.top.setFocus(true)
    if not m.launched and name <> "loading" then
        ' Roku measures launch time up to this beacon
        m.launched = true
        m.top.signalBeacon("AppLaunchComplete")
    end if
end sub

sub showLink()
    showOnly("link")
    m.link.setFocus(true)
end sub

sub bootstrap()
    showOnly("loading")
    RunApi({ op: "bootstrap", tag: "bootstrap" }, "onBootstrap")
end sub

sub onBootstrap(event as object)
    res = event.getData()
    if res.ok then
        m.ent = res.data.ent
        m.home.setup = res.data
        showOnly("home")
        m.home.callFunc("takeFocus")
    else if res.code = "UNAUTHORIZED" then
        showLink()
    else
        m.errorText.text = res.message
        showOnly("error")
    end if
end sub

sub onLinked()
    bootstrap()
end sub

sub onSignedOut()
    m.player.callFunc("stopPlayback")
    showLink()
end sub

' ---------- playback ----------
sub onPlayRequest(event as object)
    item = event.getData()
    if item = invalid then return
    if item.locked = true then
        message("Subscription needed", "This title is part of a subscription package. Visit " + DisplayHost(m.cfg.apiBase) + " to subscribe, then come back and enjoy.")
        return
    end if
    if item.type = "series" then
        message(item.title, "Episode browsing for TV shows arrives in the next build of this app.")
        return
    end if
    if item.type <> "channel" and item.type <> "movie" then return
    if m.playPending = true then return
    m.playPending = true
    m.zapDelta = 0
    RunApi({ op: "playback", tag: "playback", type: item.type, id: item.id, ent: m.ent }, "onPlayback")
end sub

' Live TV: next / previous channel from inside the player
sub onZap(event as object)
    delta = event.getData()
    cur = m.player.content
    if delta = 0 or cur = invalid or m.playPending = true or m.screen <> "player" then return
    m.playPending = true
    m.zapDelta = delta
    m.zapTries = 0
    RunApi({ op: "playback", tag: "zap", type: "channel", id: cur.id, zap: delta, ent: m.ent }, "onPlayback")
end sub

sub onPlayback(event as object)
    m.playPending = false
    res = event.getData()
    if res.ok then
        if m.zapDelta <> 0 and m.screen <> "player" then return   ' viewer left while the channel was changing
        showOnly("player")
        m.player.content = res.data
        m.player.callFunc("takeFocus")
    else if res.code = "UNAUTHORIZED" then
        showLink()
    else if res.code = "UNSUPPORTED_CODEC" and m.zapDelta <> 0 and m.zapTries < 40 and res.data <> invalid then
        ' channel surfing skips channels this model cannot decode
        m.zapTries = m.zapTries + 1
        m.playPending = true
        RunApi({ op: "playback", tag: "zap", type: "channel", id: res.data.id, zap: m.zapDelta, ent: m.ent }, "onPlayback")
    else
        message("Cannot play this right now", res.message)
    end if
end sub

sub onPlayerClosed()
    if m.screen <> "player" then return
    showOnly("home")
    m.home.callFunc("takeFocus")
end sub

' ---------- dialogs / keys ----------
sub message(title as string, text as string)
    dlg = CreateObject("roSGNode", "StandardMessageDialog")
    dlg.title = title
    dlg.message = [text]
    dlg.buttons = ["OK"]
    dlg.observeField("buttonSelected", "onDialogButton")
    m.top.dialog = dlg
end sub

sub onDialogButton()
    if m.top.dialog <> invalid then m.top.dialog.close = true
end sub

function onKeyEvent(key as string, press as boolean) as boolean
    if not press then return false
    if m.screen = "error" and key = "OK" then
        if HasSession() then
            bootstrap()
        else
            showLink()
        end if
        return true
    end if
    return false
end function
