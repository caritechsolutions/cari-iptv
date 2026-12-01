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

    else if key = "OK" or key = "play" then
        row = m.rows[m.fr]
        m.top.selected = { type: "channel", id: row.id, title: row.title, locked: row.locked, fromGuide: true }
        return true
    end if
    return false
end function
