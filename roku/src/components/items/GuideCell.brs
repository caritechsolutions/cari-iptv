sub init()
    m.cfg = AppConfig()
    m.base = m.top.findNode("base")
    m.tint = m.top.findNode("tint")
    m.title = m.top.findNode("title")
    m.time = m.top.findNode("time")
    m.track = m.top.findNode("track")
    m.bar = m.top.findNode("bar")
    m.frame = m.top.findNode("frame")
    m.base.color = HexColor(m.cfg.surface)
    m.bar.color = HexColor(m.cfg.primary)
    m.airingTint = HexColor(m.cfg.primary, "33")
    m.focusTint = HexColor(m.cfg.primary, "99")
end sub

sub render()
    c = m.top.cell
    if c = invalid then return
    w = c.w
    m.base.width = w
    m.tint.width = w

    if c.focused then
        m.tint.color = m.focusTint
        m.tint.visible = true
    else if c.airing then
        m.tint.color = m.airingTint
        m.tint.visible = true
    else
        m.tint.visible = false
    end if

    ' text only where there is room for it
    textW = w - 28
    if textW >= 40 then
        m.title.visible = true
        m.title.width = textW
        m.title.text = c.title
        if c.filler and not c.focused then
            m.title.color = "0xFFFFFF99"
        else
            m.title.color = "0xFFFFFFFF"
        end if
        m.time.visible = (textW >= 110)
        m.time.width = textW
        m.time.text = c.time
    else
        m.title.visible = false
        m.time.visible = false
    end if

    if c.airing then
        m.track.visible = true
        m.track.width = w
        m.bar.visible = true
        m.bar.width = (w * c.progress) \ 1000
    else
        m.track.visible = false
        m.bar.visible = false
    end if

    m.frame.visible = c.focused
    if c.focused then
        m.top.findNode("fTop").width = w
        m.top.findNode("fBottom").width = w
        m.top.findNode("fRight").translation = [w - 4, 0]
    end if

    if c.past and not c.focused then
        m.top.opacity = 0.5
    else
        m.top.opacity = 1.0
    end if
end sub
