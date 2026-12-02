sub init()
    m.cfg = AppConfig()
    m.bg = m.top.findNode("bg")
    m.home = m.top.findNode("home")
    m.link = m.top.findNode("link")
    m.player = m.top.findNode("player")
    m.details = m.top.findNode("details")
    m.detailsOpen = false    ' the details screen is up (possibly under the player)
    m.dirty = false          ' watch progress or My List changed: the home rows need reloading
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
    m.player.observeField("failed", "onPlayerFailed")
    m.home.observeField("guideVisible", "onGuideVisible")
    m.details.observeField("playRequest", "onDetailsPlay")
    m.details.observeField("listChanged", "onListChanged")
    m.details.observeField("openRequest", "onDetailsOpen")
    m.home.observeField("infoRequest", "onInfoRequest")
    m.detailStack = []       ' pages under the one on screen (title -> cast member -> title ...)
    m.player.observeField("progress", "onProgress")
    m.player.observeField("playNext", "onPlayNext")
    m.player.observeField("restartRequest", "onRestartRequest")
    m.player.observeField("liveRequest", "onLiveRequest")
    m.previewId = 0      ' channel playing in the guide's preview window (0 = none)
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
    m.home.visible = (name = "home") or (name = "player" and not m.detailsOpen)
    m.details.visible = (name = "details") or (name = "player" and m.detailsOpen)
    m.player.visible = (name = "player") or (name = "home" and m.previewId <> 0)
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
    m.ready = false
    showOnly("link")
    m.link.setFocus(true)
end sub

' ---------- deep links ----------
sub onLaunchArgs()
    m.deepLink = m.top.launchArgs
    if m.ready = true then runDeepLink()
end sub

' Opens what a deep link points at, once the viewer is signed in and the app is up.
' contentId is the title's number on the platform.
sub runDeepLink()
    d = m.deepLink
    m.deepLink = invalid
    if d = invalid or d.contentId = invalid then return
    id = Int(Val(d.contentId))
    if id <= 0 then return
    kind = d.mediaType
    if kind = "series" or kind = "season" then
        openDetails("series", id)
        return
    end if
    ctype = ""
    if kind = "movie" or kind = "shortformvideo" or kind = "tvspecial" then ctype = "movie"
    if kind = "episode" then ctype = "episode"
    if kind = "live" then ctype = "channel"
    if ctype = "" or m.playPending = true then return
    m.playPending = true
    m.zapDelta = 0
    RunApi({ op: "playback", tag: "playback", type: ctype, id: id, startAt: 0, ent: m.ent, checkLock: true }, "onPlayback")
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
        m.ready = true
        runDeepLink()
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
    m.detailsOpen = false
    m.detailStack = []
    setPreview(0)
    m.player.mini = false
    showLink()
end sub

' ---------- playback ----------
sub onPlayRequest(event as object)
    item = event.getData()
    if item = invalid then return
    if item.type = "movie" and item.direct = true then
        ' Play on the billboard: straight into the film
        if item.locked = true then
            lockedMessage()
            return
        end if
        if m.playPending = true then return
        m.playPending = true
        m.zapDelta = 0
        RunApi({ op: "playback", tag: "playback", type: "movie", id: item.id, startAt: 0, ent: m.ent }, "onPlayback")
        return
    end if
    if item.type = "movie" or item.type = "series" then
        openDetails(item.type, item.id)
        return
    end if
    if item.type <> "channel" then return
    if item.locked = true then
        lockedMessage()
        return
    end if
    if m.playPending = true then return
    m.zapDelta = 0
    if item.type = "channel" and item.fromGuide = true then
        ' in the guide: first OK tunes the preview window, OK on the same channel goes full screen
        if m.previewId = item.id then
            goFullScreen()
            return
        end if
        m.playPending = true
        RunApi({ op: "playback", tag: "preview", type: "channel", id: item.id, ent: m.ent }, "onPlayback")
        return
    end if
    m.playPending = true
    RunApi({ op: "playback", tag: "playback", type: item.type, id: item.id, ent: m.ent }, "onPlayback")
end sub

sub lockedMessage()
    message("Subscription needed", "This is part of a subscription package. Visit " + DisplayHost(m.cfg.apiBase) + " to subscribe, then come back and enjoy.")
end sub

' ---------- details screen (movies and shows) ----------
sub openDetails(ctype as string, id as integer)
    if m.detailsPending = true then return
    m.detailsPending = true
    RunApi({ op: "details", tag: "open", type: ctype, id: id, ent: m.ent }, "onDetails")
end sub

sub onDetails(event as object)
    m.detailsPending = false
    res = event.getData()
    if res.code = "UNAUTHORIZED" then
        showLink()
        return
    end if
    if not res.ok then
        if res.tag = "open" then message("Cannot open this right now", res.message)
        return
    end if
    if res.tag = "refresh" then
        ' fresh resume point after watching; only if that title is still the one on screen
        cur = m.details.data
        if not m.detailsOpen or cur = invalid or cur.id <> res.data.id or cur.type <> res.data.type then return
        m.details.data = res.data
        return
    end if
    ' a page opened from another page goes on top of it; Back returns to the one beneath
    if m.detailsOpen and m.details.data <> invalid then m.detailStack.Push(m.details.data)
    if m.detailStack.Count() > 12 then m.detailStack.Shift()
    ' the guide's preview window does not carry on underneath
    if m.previewId <> 0 then stopPreview()
    m.details.ent = m.ent
    m.details.data = res.data
    m.detailsOpen = true
    showOnly("details")
    m.details.callFunc("takeFocus")
end sub

sub closeDetails()
    if m.detailStack.Count() > 0 then
        m.details.data = m.detailStack.Pop()
        m.details.callFunc("takeFocus")
        return
    end if
    m.detailsOpen = false
    showOnly("home")
    if m.dirty then
        m.dirty = false
        m.home.callFunc("refresh")
    end if
    m.home.callFunc("takeFocus")
    ' back on the guide: the last channel picks up again in the preview window
    if m.home.guideVisible then onGuideVisible()
end sub

' A card on a details page: a cast member, or a title on a cast member's page
sub onDetailsOpen(event as object)
    it = event.getData()
    if it = invalid then return
    if it.type = "person" then
        if it.id <= 0 or m.detailsPending = true then return
        m.detailsPending = true
        RunApi({ op: "person", tag: "open", id: it.id, ent: m.ent }, "onDetails")
    else if it.type = "movie" or it.type = "series" then
        openDetails(it.type, it.id)
    else if it.type = "channel" then
        ' "Coming up on TV": watch that channel
        if m.playPending = true then return
        m.playPending = true
        m.zapDelta = 0
        RunApi({ op: "playback", tag: "playback", type: "channel", id: it.id, ent: m.ent }, "onPlayback")
    end if
end sub

' More information about a programme in the guide
sub onInfoRequest(event as object)
    p = event.getData()
    if p = invalid or m.detailsPending = true then return
    m.detailsPending = true
    RunApi({ op: "programme", tag: "open", programme: p, ent: m.ent }, "onDetails")
end sub

sub onDetailsPlay(event as object)
    item = event.getData()
    if item = invalid then return
    if item.locked = true then
        lockedMessage()
        return
    end if
    if m.playPending = true then return
    m.playPending = true
    m.zapDelta = 0
    if item.type = "timeshift" then
        ' a programme from its start: start-over of what is on, or catch-up of what has aired
        RunApi({ op: "timeshift", tag: "playback", id: item.id, start: item.start, finish: item.finish, title: item.title }, "onPlayback")
        return
    end if
    RunApi({ op: "playback", tag: "playback", type: item.type, id: item.id, startAt: item.startAt, ent: m.ent }, "onPlayback")
end sub

' Rewind pressed on live TV: the programme that is on, from its start
sub onRestartRequest(event as object)
    item = event.getData()
    if item = invalid or m.screen <> "player" or m.playPending = true then return
    m.playPending = true
    m.zapDelta = 0
    behind = 0
    if item.behind <> invalid then behind = item.behind
    RunApi({ op: "timeshift", tag: "playback", id: item.id, start: item.start, finish: 0, title: item.title, behind: behind }, "onPlayback")
end sub

' A replay goes back to live TV: full screen, or in the guide's preview window
sub onLiveRequest(event as object)
    id = event.getData()
    if id <= 0 or m.playPending = true then return
    if m.screen = "player" then
        m.playPending = true
        m.zapDelta = 0
        RunApi({ op: "playback", tag: "playback", type: "channel", id: id, ent: m.ent }, "onPlayback")
    else if m.screen = "home" and m.home.guideVisible and m.player.mini then
        m.playPending = true
        m.zapDelta = 0
        RunApi({ op: "playback", tag: "preview", type: "channel", id: id, ent: m.ent }, "onPlayback")
    end if
end sub

sub onListChanged()
    m.dirty = true
end sub

' The player reports how far the viewer is; saved on the server so every device can resume
sub onProgress(event as object)
    p = event.getData()
    if p = invalid then return
    if p.type = "timeshift" then return      ' replayed TV has no resume point to keep
    m.dirty = true
    RunApi({ op: "progress", tag: "progress", type: p.type, id: p.id, position: p.position, duration: p.duration }, "onProgressSaved")
end sub

sub onProgressSaved(event as object)
    res = event.getData()
    if res.code = "UNAUTHORIZED" then onSignedOut()
end sub

' An episode ended and another follows
sub onPlayNext(event as object)
    id = event.getData()
    if id <= 0 or m.screen <> "player" or m.playPending = true then return
    m.playPending = true
    m.zapDelta = 0
    RunApi({ op: "playback", tag: "playback", type: "episode", id: id, startAt: 0, ent: m.ent }, "onPlayback")
end sub

' ---------- live preview window over the programme guide ----------
sub onGuideVisible()
    if m.home.guideVisible then
        ' pick up where the viewer left off
        last = Val(RegRead("last_channel"), 10)
        if last > 0 and m.previewId = 0 and m.playPending <> true and m.screen = "home" then
            m.playPending = true
            RunApi({ op: "playback", tag: "previewQuiet", type: "channel", id: last, ent: m.ent }, "onPlayback")
        end if
    else
        stopPreview()
    end if
end sub

' The channel in the guide's preview window (0 = none); the guide marks its row
sub setPreview(id as integer)
    m.previewId = id
    m.home.playingChannel = id
end sub

sub stopPreview()
    if m.screen = "player" then return
    m.player.callFunc("stopPlayback")
    setPreview(0)
    m.player.visible = false
    m.player.mini = false
end sub

sub goFullScreen()
    showOnly("player")
    m.player.mini = false
    m.player.callFunc("takeFocus")
end sub

sub onPlayerFailed()
    if m.player.failed and m.player.mini then stopPreview()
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
    preview = (res.tag = "preview" or res.tag = "previewQuiet")
    if res.ok and preview then
        if not m.home.guideVisible or m.screen <> "home" then return   ' viewer moved on meanwhile
        m.player.mini = true
        m.player.content = res.data
        setPreview(res.data.id)
        RegWrite("last_channel", res.data.id.ToStr())
        m.player.visible = true
        if res.tag = "previewQuiet" then m.home.focusChannel = res.data.id
    else if res.ok then
        if m.zapDelta <> 0 and m.screen <> "player" then return   ' viewer left while the channel was changing
        showOnly("player")
        m.player.mini = false
        m.player.content = res.data
        m.player.callFunc("takeFocus")
        if res.data.live = true then
            RegWrite("last_channel", res.data.id.ToStr())
            if m.home.guideVisible then setPreview(res.data.id)
        end if
    else if res.tag = "previewQuiet" and res.code <> "UNAUTHORIZED" then
        ' resuming the last channel failed quietly: the guide just shows its hint
        return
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
    c = m.player.content
    if m.detailsOpen then
        ' back to the page the viewer came from; its resume point is brought up to date
        m.player.callFunc("stopPlayback")
        setPreview(0)
        m.player.mini = false
        showOnly("details")
        m.details.callFunc("takeFocus")
        cur = m.details.data
        if cur <> invalid and (cur.type = "movie" or cur.type = "series") then
            RunApi({ op: "details", tag: "refresh", type: cur.type, id: cur.id, ent: m.ent }, "onDetails")
        end if
        return
    end if
    if m.home.guideVisible and c <> invalid and (c.live = true or c.type = "timeshift") and not m.player.failed then
        ' back from full screen to the guide: the channel keeps playing in the preview window
        ' (a replay carries on from where it is, it does not jump to live)
        setPreview(c.id)
        m.player.mini = true
        m.home.focusChannel = c.id
    else
        m.player.callFunc("stopPlayback")
        setPreview(0)
        m.player.mini = false
    end if
    showOnly("home")
    if m.dirty then
        m.dirty = false
        m.home.callFunc("refresh")
    end if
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
    if m.screen = "details" and key = "back" then
        closeDetails()
        return true
    end if
    return false
end function
