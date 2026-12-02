' Programme guide drawn by the app. All time arithmetic uses whole numbers (\ and mod):
' BrightScript's / works in single-precision floats, which cannot hold a timestamp exactly.

sub init()
    m.cfg = AppConfig()
    m.title = m.top.findNode("title")
    m.when = m.top.findNode("when")
    m.desc = m.top.findNode("desc")
    m.day = m.top.findNode("day")
    m.times = m.top.findNode("times")
    m.rowsGroup = m.top.findNode("rows")
    m.nowLine = m.top.findNode("nowLine")
    m.keys = m.top.findNode("keys")
    m.clock = m.top.findNode("clock")
    m.when.color = HexColor(m.cfg.primary)
    m.nowLine.color = HexColor(m.cfg.accent)
    m.top.findNode("previewBox").color = HexColor(m.cfg.surface)

    ' geometry (1920x1080 design space)
    m.COLW = 330        ' channel column
    m.TIMEX = 340       ' where the time area starts
    m.TIMEW = 1400      ' width of the time area
    m.SPAN = 7200       ' seconds across the time area (two hours)
    m.ROWH = 84
    m.PITCH = 90        ' row height + gap
    m.VISIBLE = 6       ' channel rows on screen

    ' half-hour marks
    m.timeLabels = []
    for i = 0 to 3
        label = m.times.createChild("Label")
        label.translation = [i * 350 + 4, 0]
        label.width = 340
        label.height = 44
        label.vertAlign = "center"
        label.color = "0xFFFFFFB3"
        font = CreateObject("roSGNode", "Font")
        font.uri = "font:SystemFontFile"
        font.size = 24
        label.font = font
        m.timeLabels.Push(label)
    end for

    ' channel rows (reused as the list scrolls)
    m.rowNodes = []
    for i = 0 to m.VISIBLE - 1
        g = m.rowsGroup.createChild("Group")
        g.translation = [0, i * m.PITCH]
        plate = g.createChild("Rectangle")
        plate.width = m.COLW
        plate.height = m.ROWH
        plate.color = HexColor(m.cfg.surface)
        logo = g.createChild("Poster")
        logo.translation = [12, 10]
        logo.width = 108
        logo.height = 64
        logo.loadWidth = 216
        logo.loadHeight = 128
        logo.loadDisplayMode = "scaleToFit"
        num = g.createChild("Label")
        num.translation = [134, 10]
        num.width = 186
        num.color = "0xFFFFFF8C"
        f1 = CreateObject("roSGNode", "Font")
        f1.uri = "font:SystemFontFile"
        f1.size = 20
        num.font = f1
        name = g.createChild("Label")
        name.translation = [134, 36]
        name.width = 186
        name.maxLines = 1
        f2 = CreateObject("roSGNode", "Font")
        f2.uri = "font:BoldSystemFontFile"
        f2.size = 24
        name.font = f2
        cells = g.createChild("Group")
        cells.translation = [m.TIMEX, 0]
        m.rowNodes.Push({ group: g, plate: plate, logo: logo, num: num, name: name, cells: cells, pool: [] })
    end for

    m.rows = []
    m.t0 = 0
    m.t1 = 0
    m.viewStart = 0
    m.topRow = 0
    m.fr = 0            ' focused channel (index into m.rows)
    m.fp = 0            ' focused programme (index into that channel's programmes)
    m.anchor = 0        ' the time the focus sits on; kept when moving between channels
    m.wantChannel = 0   ' a channel to move to once the guide data is in
    m.clock.observeField("fire", "onClock")

    ' extra information for the focused programme (poster, fuller description)
    m.art = m.top.findNode("art")
    m.detailsGroup = m.top.findNode("details")
    m.rest = m.top.findNode("rest")
    m.rest.observeField("fire", "lookUpFocused")
    m.extra = {}         ' title (lower case) -> { poster, synopsis, meta } or { none: true }
    m.extraCount = 0
    m.shownKey = ""
    m.infoWanted = ""    ' * was pressed before the lookup came back: open the page if there is one
    m.hint = m.top.findNode("hint")
    m.onTrack = m.top.findNode("onTrack")
    m.onFill = m.top.findNode("onFill")
    m.onFill.color = HexColor(m.cfg.primary)
end sub

function nowSec() as integer
    return CreateObject("roDateTime").AsSeconds()
end function

function clampView(v as integer) as integer
    v = (v \ 1800) * 1800
    if v > m.t1 - m.SPAN then v = m.t1 - m.SPAN
    if v < m.t0 then v = m.t0
    return v
end function

sub onData()
    d = m.top.data
    if d = invalid or d.rows = invalid then return
    m.rows = d.rows
    m.t0 = d.startSec
    m.t1 = d.endSec
    now = nowSec()
    m.viewStart = clampView(now)
    m.topRow = 0
    m.fr = 0
    m.anchor = now
    pickProgramme()
    ' open on the channel that is playing in the preview window, if there is one
    if m.wantChannel = 0 and m.top.playingId > 0 then m.wantChannel = m.top.playingId
    if not goToChannel() then render()
    m.clock.control = "start"
end sub

sub onPlaying()
    render()
end sub

sub onFocusChannel()
    m.wantChannel = m.top.focusChannel
    goToChannel()
end sub

' Move the highlight to the wanted channel, on the programme airing now, with a couple of
' channels showing above it. False when there is nothing to do (yet).
function goToChannel() as boolean
    if m.wantChannel <= 0 or m.rows.Count() = 0 then return false
    found = -1
    for i = 0 to m.rows.Count() - 1
        if m.rows[i].id = m.wantChannel then
            found = i
            exit for
        end if
    end for
    m.wantChannel = 0
    if found < 0 then return false
    m.fr = found
    first = found - 2
    if first > m.rows.Count() - m.VISIBLE then first = m.rows.Count() - m.VISIBLE
    if first < 0 then first = 0
    m.topRow = first
    m.anchor = nowSec()
    m.viewStart = clampView(m.anchor)
    pickProgramme()
    render()
    return true
end function

sub onActive()
    render()
end sub

sub onClock()
    if m.top.visible and m.rows.Count() > 0 then render()
end sub

' Focus the programme of the focused channel that is on at the anchor time
sub pickProgramme()
    if m.fr >= m.rows.Count() then return
    t = m.anchor
    if t < m.viewStart then t = m.viewStart
    if t >= m.viewStart + m.SPAN then t = m.viewStart + m.SPAN - 1
    idx = ProgrammeAt(m.rows[m.fr].programmes, t)
    if idx < 0 then idx = 0
    m.fp = idx
end sub

function dayLabel(sec as integer, now as integer) as string
    a = CreateObject("roDateTime")
    a.FromSeconds(sec)
    a.ToLocalTime()
    b = CreateObject("roDateTime")
    b.FromSeconds(now)
    b.ToLocalTime()
    if a.GetDayOfMonth() = b.GetDayOfMonth() then return "Today"
    return a.GetWeekday()
end function

sub render()
    if m.rows.Count() = 0 then return
    now = nowSec()
    vs = m.viewStart
    ve = vs + m.SPAN

    m.day.text = dayLabel(vs, now)
    for i = 0 to 3
        m.timeLabels[i].text = ClockLabel(vs + i * 1800)
    end for

    if now >= vs and now < ve then
        m.nowLine.translation = [m.TIMEX + ((now - vs) * m.TIMEW) \ m.SPAN, 50]
        m.nowLine.visible = true
    else
        m.nowLine.visible = false
    end if

    for i = 0 to m.VISIBLE - 1
        rn = m.rowNodes[i]
        idx = m.topRow + i
        if idx >= m.rows.Count() then
            rn.group.visible = false
        else
            rn.group.visible = true
            row = m.rows[idx]
            if rn.logo.uri <> row.image then rn.logo.uri = row.image
            numText = ""
            if row.number > 0 then numText = row.number.ToStr()
            if row.locked then
                if numText <> "" then numText = numText + "  ·  "
                numText = numText + "LOCKED"
            end if
            ' the channel playing in the preview window stands out in the channel column
            playing = (m.top.playingId > 0 and row.id = m.top.playingId)
            if playing then
                rn.plate.color = HexColor(m.cfg.primary)
                rn.num.color = "0xFFFFFFE6"
                if numText <> "" then numText = numText + "  ·  "
                numText = numText + "Watching"
            else
                rn.plate.color = HexColor(m.cfg.surface)
                rn.num.color = "0xFFFFFF8C"
            end if
            rn.num.text = numText
            rn.name.text = row.title
            if numText = "" then
                rn.name.translation = [134, 26]
            else
                rn.name.translation = [134, 36]
            end if

            progs = row.programmes
            j = ProgrammeAt(progs, vs)
            if j < 0 then j = 0
            used = 0
            while j < progs.Count()
                p = progs[j]
                if p.start >= ve then exit while
                s = p.start
                if s < vs then s = vs
                e = p.start + p.dur
                if e > ve then e = ve
                x = ((s - vs) * m.TIMEW) \ m.SPAN
                w = ((e - vs) * m.TIMEW) \ m.SPAN - x - 4
                if w >= 8 then
                    if used >= rn.pool.Count() then rn.pool.Push(rn.cells.createChild("GuideCell"))
                    cell = rn.pool[used]
                    cell.translation = [x, 0]
                    airing = (now >= p.start and now < p.start + p.dur)
                    progress = 0
                    if airing then progress = ((now - p.start) * 1000) \ p.dur
                    cell.cell = {
                        w: w
                        title: p.title
                        time: ClockLabel(p.start)
                        airing: airing
                        past: (p.start + p.dur <= now)
                        filler: p.filler
                        focused: (m.top.active and idx = m.fr and j = m.fp)
                        progress: progress
                    }
                    cell.visible = true
                    used = used + 1
                end if
                j = j + 1
            end while
            for k = used to rn.pool.Count() - 1
                rn.pool[k].visible = false
            end for
        end if
    end for

    showDetails(now)
end sub

sub showDetails(now as integer)
    if m.fr >= m.rows.Count() then return
    row = m.rows[m.fr]
    if m.fp >= row.programmes.Count() then return
    p = row.programmes[m.fp]
    m.title.text = p.title
    line = ClockLabel(p.start) + " - " + ClockLabel(p.start + p.dur)
    if now >= p.start and now < p.start + p.dur then line = "On now  ·  " + line
    name = row.title
    if row.number > 0 then name = row.number.ToStr() + "  " + name
    line = line + "  ·  " + name
    if row.locked then line = line + "  ·  Subscription needed"
    m.when.text = line
    m.desc.text = p.desc
    ' progress of a programme that is on now
    if now >= p.start and now < p.start + p.dur then
        m.onFill.width = ((now - p.start) * 420) \ p.dur
        m.onTrack.visible = true
        m.onFill.visible = true
    else
        m.onTrack.visible = false
        m.onFill.visible = false
    end if

    ' extra information: straight away if already looked up, otherwise once focus rests
    m.rest.control = "stop"
    key = LCase(p.title)
    if key <> m.infoWanted then m.infoWanted = ""
    m.shownKey = key
    known = invalid
    if not p.filler then known = m.extra[key]
    applyExtra(known, p)
    if not p.filler and known = invalid then m.rest.control = "start"
end sub

' Poster and fuller description beside the programme details, when the service has them
sub applyExtra(x as dynamic, p as object)
    if x <> invalid and x.poster <> invalid and x.poster <> "" then
        if m.art.uri <> x.poster then m.art.uri = x.poster
        m.art.visible = true
        m.detailsGroup.translation = [264, 160]
        m.title.width = 980
        m.when.width = 980
        m.desc.width = 980
    else
        m.art.visible = false
        m.detailsGroup.translation = [90, 160]
        m.title.width = 1150
        m.when.width = 1150
        m.desc.width = 1150
    end if
    if x <> invalid and x.synopsis <> invalid and x.synopsis <> "" and (p.desc = "" or Len(x.synopsis) > Len(p.desc)) then m.desc.text = x.synopsis
    ' the * key is offered only when there is something more to show
    if x <> invalid and x.enriched = true then
        m.hint.text = "OK: watch here      * : more information"
    else
        m.hint.text = "OK: watch here"
    end if
end sub

function focusedProgramme() as dynamic
    if m.fr >= m.rows.Count() then return invalid
    row = m.rows[m.fr]
    if m.fp >= row.programmes.Count() then return invalid
    p = row.programmes[m.fp]
    out = { title: p.title, desc: p.desc, start: p.start, dur: p.dur, channelId: row.id, channelTitle: row.title, locked: row.locked, filler: p.filler,
            shift: 0, realStart: 0, realEnd: 0 }
    if row.shift <> invalid then out.shift = row.shift
    if p.realStart <> invalid then out.realStart = p.realStart
    if p.realEnd <> invalid then out.realEnd = p.realEnd
    return out
end function

' A programme that has already begun on a channel that keeps its past: it can be replayed
function canReplay(p as dynamic) as boolean
    if p = invalid or p.filler = true or p.locked = true then return false
    if p.shift <= 0 or p.realStart <= 0 then return false
    now = nowSec()
    return p.realStart < now and p.realStart >= now - p.shift * 3600 + 120
end function

sub lookUpFocused()
    p = focusedProgramme()
    if p = invalid or p.filler then return
    if m.extra.DoesExist(LCase(p.title)) then return
    RunApi({ op: "programme", tag: LCase(p.title), programme: p, ent: m.top.ent }, "onExtra")
end sub

sub onExtra(event as object)
    res = event.getData()
    if not res.ok or res.data = invalid then return
    ' keep the store small: start again after a few hundred titles
    if m.extraCount > 300 then
        m.extra = {}
        m.extraCount = 0
    end if
    entry = { none: true }
    if res.data.enriched = true then entry = { enriched: true, poster: res.data.poster, synopsis: res.data.synopsis }
    m.extra[res.tag] = entry
    m.extraCount = m.extraCount + 1
    if res.tag = m.shownKey then
        p = focusedProgramme()
        if p <> invalid and LCase(p.title) = res.tag then
            applyExtra(entry, p)
            ' * was pressed while this was being looked up
            if m.infoWanted = res.tag and entry.enriched = true then m.top.infoRequest = p
        end if
    end if
    if m.infoWanted = res.tag then m.infoWanted = ""
end sub

function takeFocus() as boolean
    m.keys.setFocus(true)
    return true
end function

function onKeyEvent(key as string, press as boolean) as boolean
    if not press or m.rows.Count() = 0 then return false
    progs = m.rows[m.fr].programmes

    if key = "right" then
        if m.fp < progs.Count() - 1 then
            m.fp = m.fp + 1
            p = progs[m.fp]
            m.anchor = p.start
            ' keep the newly focused programme out of the last half hour of the screen
            if p.start >= m.viewStart + m.SPAN - 1800 then m.viewStart = clampView(p.start - 1800)
            render()
        end if
        return true

    else if key = "left" then
        p = progs[m.fp]
        if p.start < m.viewStart then
            ' the focused programme began before the left edge: bring its start into view
            target = m.viewStart - 5400
            if p.start > target then target = p.start
            m.viewStart = clampView(target)
        else if m.fp > 0 then
            m.fp = m.fp - 1
            p = progs[m.fp]
            if p.start < m.viewStart then
                target = m.viewStart - 5400
                if p.start > target then target = p.start
                m.viewStart = clampView(target)
            end if
        end if
        m.anchor = p.start
        if m.anchor < m.viewStart then m.anchor = m.viewStart
        render()
        return true

    else if key = "down" then
        if m.fr < m.rows.Count() - 1 then
            m.fr = m.fr + 1
            if m.fr >= m.topRow + m.VISIBLE then m.topRow = m.fr - m.VISIBLE + 1
            pickProgramme()
            render()
        end if
        return true

    else if key = "up" then
        if m.fr = 0 then return false     ' top row: let the menu take over
        m.fr = m.fr - 1
        if m.fr < m.topRow then m.topRow = m.fr
        pickProgramme()
        render()
        return true

    else if key = "fastforward" or key = "rewind" then
        ' page two hours forward / back
        if key = "fastforward" then
            m.viewStart = clampView(m.viewStart + m.SPAN)
        else
            m.viewStart = clampView(m.viewStart - m.SPAN)
        end if
        m.anchor = m.viewStart
        pickProgramme()
        render()
        return true

    else if key = "replay" then
        ' back to what is on now
        m.anchor = nowSec()
        m.viewStart = clampView(m.anchor)
        pickProgramme()
        render()
        return true

    else if key = "options" or key = "info" then
        ' more information about the focused programme
        ' ... only when the service has more to show for it
        p = focusedProgramme()
        if p <> invalid and not p.filler then
            known = m.extra[LCase(p.title)]
            if canReplay(p) then
                ' its page has the Restart / Watch from the start button, enriched or not
                m.top.infoRequest = p
            else if known = invalid then
                ' not looked up yet: ask now, and open the page if something comes back
                m.infoWanted = LCase(p.title)
                m.rest.control = "stop"
                lookUpFocused()
            else if known.enriched = true then
                m.top.infoRequest = p
            end if
        end if
        return true

    else if key = "OK" or key = "play" then
        ' a programme that has finished and can still be replayed opens its page (Watch from
        ' the start); anything else tunes the channel
        p = focusedProgramme()
        if p <> invalid and canReplay(p) and p.realEnd <= nowSec() then
            m.top.infoRequest = p
            return true
        end if
        row = m.rows[m.fr]
        m.top.selected = { type: "channel", id: row.id, title: row.title, locked: row.locked, fromGuide: true }
        return true
    end if
    return false
end function
