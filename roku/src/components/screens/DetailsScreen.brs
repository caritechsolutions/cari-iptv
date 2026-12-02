sub init()
    m.cfg = AppConfig()
    m.backdrop = m.top.findNode("backdrop")
    m.poster = m.top.findNode("poster")
    m.title = m.top.findNode("title")
    m.meta = m.top.findNode("meta")
    m.synopsis = m.top.findNode("synopsis")
    m.starring = m.top.findNode("starring")
    m.director = m.top.findNode("director")
    m.buttonsGroup = m.top.findNode("buttons")
    m.episodes = m.top.findNode("episodes")
    m.keys = m.top.findNode("keys")

    m.top.findNode("bg").color = HexColor(m.cfg.background)
    m.top.findNode("veil").color = HexColor(m.cfg.background, "73")
    m.top.findNode("posterPlate").color = HexColor(m.cfg.surface)
    m.meta.color = HexColor(m.cfg.primary)

    SetupRowList(m.episodes, m.cfg)
    m.episodes.numRows = 2
    m.episodes.itemSize = [1830, 335]
    m.episodes.drawFocusFeedback = false
    m.episodes.observeField("rowItemFocused", "onEpisodeFocused")
    m.episodes.observeField("rowItemSelected", "onEpisodeSelected")

    m.d = invalid
    m.buttons = []       ' { name, label, node, plate, text }
    m.cursor = 0
    m.area = "buttons"   ' buttons | episodes
    m.rows = []
end sub

sub onData()
    d = m.top.data
    if d = invalid then return
    sameTitle = (m.d <> invalid and m.d.type = d.type and m.d.id = d.id)
    m.d = d

    m.backdrop.uri = d.backdrop
    m.poster.uri = d.poster
    m.title.text = d.title
    meta = d.meta
    if d.locked then
        if meta <> "" then meta = "  ·  " + meta
        meta = "Subscription needed" + meta
    end if
    m.meta.text = meta
    m.synopsis.text = d.synopsis
    m.starring.text = ""
    if d.starring <> "" then m.starring.text = "Starring:  " + d.starring
    m.director.text = ""
    if d.director <> "" then
        if d.type = "series" then
            m.director.text = "Created by:  " + d.director
        else
            m.director.text = "Director:  " + d.director
        end if
    end if

    ' rows under the buttons: seasons of episodes, the cast, a person's titles
    m.rows = []
    if d.rows <> invalid then m.rows = d.rows
    if m.rows.Count() > 0 then
        keep = m.episodes.rowItemFocused
        FillRowList(m.episodes, m.rows)
        at = [0, 0]
        if sameTitle and keep <> invalid and keep.Count() = 2 and RowItemAt(m.rows, keep[0], keep[1]) <> invalid then
            at = [keep[0], keep[1]]
        else if d.type = "series" then
            ' open on the episode the Play button would start
            for r = 0 to m.rows.Count() - 1
                for c = 0 to m.rows[r].items.Count() - 1
                    it = m.rows[r].items[c]
                    if it.type = "episode" and it.id = d.playEpisodeId then at = [r, c]
                end for
            end for
        end if
        m.episodes.jumpToRowItem = at
        m.episodes.visible = true
    else
        m.episodes.visible = false
        m.area = "buttons"
    end if

    if not sameTitle then
        m.cursor = 0
        m.area = "buttons"
    end if
    buildButtons()
    ' a page with no buttons (a cast member) starts in its rows
    if m.buttons.Count() = 0 and m.rows.Count() > 0 then m.area = "episodes"
end sub

sub buildButtons()
    d = m.d
    defs = []
    if d.type = "person" then
        ' nothing to press: the page is the list of what they are in
    else if d.type = "programme" then
        if d.locked then
            defs.Push({ name: "locked", label: "Subscription needed" })
        else if d.replay <> invalid and d.replay.finish > 0 then
            ' it has aired: replay it, or go to the channel as it is now
            defs.Push({ name: "replay", label: d.replay.label })
            defs.Push({ name: "watch", label: d.playLabel })
        else if d.replay <> invalid then
            ' it is on now: join it live, or start it again
            defs.Push({ name: "watch", label: d.playLabel })
            defs.Push({ name: "replay", label: d.replay.label })
        else
            defs.Push({ name: "watch", label: d.playLabel })
        end if
    else
        if d.locked then
            defs.Push({ name: "locked", label: "Subscription needed" })
        else if not d.hasStream then
            defs.Push({ name: "none", label: "Coming soon" })
        else if d.type = "movie" then
            if d.resumeAt > 0 then
                defs.Push({ name: "resume", label: "Resume from " + ClockTime(d.resumeAt) })
                defs.Push({ name: "restart", label: "Start from the beginning" })
            else
                defs.Push({ name: "play", label: "Play" })
            end if
        else
            defs.Push({ name: "resume", label: d.playLabel })
        end if
        if d.inList then
            defs.Push({ name: "list", label: "Remove from My List" })
        else
            defs.Push({ name: "list", label: "Add to My List" })
        end if
    end if

    m.buttonsGroup.removeChildrenIndex(m.buttonsGroup.getChildCount(), 0)
    m.buttons = []
    x = 0
    for each b in defs
        g = m.buttonsGroup.createChild("Group")
        g.translation = [x, 0]
        plate = g.createChild("Rectangle")
        plate.height = 68
        text = g.createChild("Label")
        font = CreateObject("roSGNode", "Font")
        font.uri = "font:BoldSystemFontFile"
        font.size = 28
        text.font = font
        text.text = b.label
        text.height = 68
        text.vertAlign = "center"
        text.translation = [30, 0]
        w = text.boundingRect().width + 60
        plate.width = w
        b.plate = plate
        b.text = text
        m.buttons.Push(b)
        x = x + w + 20
    end for
    if m.cursor >= m.buttons.Count() then m.cursor = m.buttons.Count() - 1
    paint()
end sub

sub paint()
    for i = 0 to m.buttons.Count() - 1
        b = m.buttons[i]
        if m.area = "buttons" and i = m.cursor then
            b.plate.color = HexColor(m.cfg.primary)
            b.text.color = "0xFFFFFFFF"
        else
            b.plate.color = HexColor(m.cfg.surface)
            b.text.color = "0xFFFFFFB3"
        end if
    end for
    m.episodes.drawFocusFeedback = (m.area = "episodes")
end sub

' ---------- rows ----------
sub onEpisodeFocused()
    if m.area <> "episodes" then return
    f = m.episodes.rowItemFocused
    if f = invalid or f.Count() < 2 then return
    it = RowItemAt(m.rows, f[0], f[1])
    if it = invalid then return
    if it.type = "episode" then
        line = "Season " + it.season.ToStr() + ", episode " + it.title
        if it.runtime > 0 then line = line + "  ·  " + it.runtime.ToStr() + " min"
        m.meta.text = line
        m.synopsis.text = it.synopsis
    else
        ' a cast member, or a title on a person's page: name and role on the highlighted line
        line = it.title
        if it.subtitle <> invalid and it.subtitle <> "" then line = line + "  ·  " + it.subtitle
        m.meta.text = line
        if m.d <> invalid then m.synopsis.text = m.d.synopsis
    end if
end sub

sub onEpisodeSelected()
    s = m.episodes.rowItemSelected
    if s = invalid or s.Count() < 2 then return
    it = RowItemAt(m.rows, s[0], s[1])
    if it = invalid then return
    if it.type = "episode" then
        m.top.playRequest = { type: "episode", id: it.id, startAt: it.resumeAt, locked: m.d.locked, title: m.d.title }
    else if it.id > 0 then
        m.top.openRequest = it
    end if
end sub

' ---------- actions ----------
sub activate()
    if m.cursor < 0 or m.cursor >= m.buttons.Count() then return
    b = m.buttons[m.cursor]
    d = m.d
    if b.name = "locked" then
        m.top.playRequest = { type: d.type, id: d.id, startAt: 0, locked: true, title: d.title }
    else if b.name = "replay" then
        m.top.playRequest = { type: "timeshift", id: d.id, start: d.replay.start, finish: d.replay.finish, startAt: 0, locked: false, title: d.title }
    else if b.name = "watch" then
        ' a guide programme: tune its channel
        m.top.playRequest = { type: "channel", id: d.id, startAt: 0, locked: false, title: d.title }
    else if b.name = "play" or b.name = "restart" or b.name = "resume" then
        startAt = 0
        if b.name = "resume" then startAt = d.resumeAt
        if d.type = "movie" then
            m.top.playRequest = { type: "movie", id: d.id, startAt: startAt, locked: false, title: d.title }
        else
            m.top.playRequest = { type: "episode", id: d.playEpisodeId, startAt: startAt, locked: false, title: d.title }
        end if
    else if b.name = "list" then
        RunApi({ op: "watchlist", tag: "list", type: d.type, id: d.id }, "onListToggled")
    end if
end sub

sub onListToggled(event as object)
    res = event.getData()
    if not res.ok or res.data = invalid or m.d = invalid then return
    m.d.inList = (res.data.in_watchlist = true)
    buildButtons()
    m.top.listChanged = true
end sub

' ---------- focus / keys ----------
function takeFocus() as boolean
    if m.area = "episodes" and m.episodes.visible then
        m.episodes.setFocus(true)
        paint()
        onEpisodeFocused()
        return true
    else
        m.area = "buttons"
        m.keys.setFocus(true)
    end if
    paint()
    return true
end function

sub restoreSummary()
    if m.d = invalid then return
    meta = m.d.meta
    if m.d.locked then
        if meta <> "" then meta = "  ·  " + meta
        meta = "Subscription needed" + meta
    end if
    m.meta.text = meta
    m.synopsis.text = m.d.synopsis
end sub

function onKeyEvent(key as string, press as boolean) as boolean
    if not press or m.d = invalid then return false

    if m.area = "buttons" then
        if key = "left" then
            if m.cursor > 0 then m.cursor = m.cursor - 1
            paint()
            return true
        else if key = "right" then
            if m.cursor < m.buttons.Count() - 1 then m.cursor = m.cursor + 1
            paint()
            return true
        else if key = "OK" or key = "play" then
            activate()
            return true
        else if key = "down" then
            if m.episodes.visible then
                m.area = "episodes"
                m.episodes.setFocus(true)
                paint()
                onEpisodeFocused()
            end if
            return true
        end if
        return false     ' Back closes this screen (handled by the scene)
    end if

    ' in the rows: Up at the top row, or Back, returns to the buttons (or, on a page
    ' without buttons, Back closes it)
    if m.buttons.Count() = 0 then return false
    if key = "up" or key = "back" then
        m.area = "buttons"
        m.keys.setFocus(true)
        paint()
        restoreSummary()
        return true
    end if
    return false
end function
