sub init()
    m.cfg = AppConfig()
    m.plate = m.top.findNode("plate")
    m.fallback = m.top.findNode("fallback")
    m.art = m.top.findNode("art")
    m.strip = m.top.findNode("strip")
    m.caption = m.top.findNode("caption")
    m.lockPlate = m.top.findNode("lockPlate")
    m.lockText = m.top.findNode("lockText")
    m.plate.color = HexColor(m.cfg.surface)
    ' the name is only a stand-in until (or unless) the picture arrives; logos are often
    ' see-through, so it must not stay behind them
    m.art.observeField("loadStatus", "onArtStatus")
    m.track = m.top.findNode("track")
    m.bar = m.top.findNode("bar")
    m.bar.color = HexColor(m.cfg.primary)
end sub

sub onArtStatus()
    m.fallback.visible = (m.art.uri = "" or m.art.loadStatus <> "ready")
end sub

sub render()
    c = m.top.itemContent
    w = m.top.width
    h = m.top.height
    if c = invalid or w <= 0 or h <= 0 then return
    style = c.cardStyle

    artH = h          ' image area height
    captionH = 0      ' text line under the image
    if style = "backdrop" then captionH = 48
    if style = "channel" then captionH = 44
    if style = "person" then captionH = 42
    artH = h - captionH

    m.plate.width = w
    m.plate.height = artH
    m.fallback.width = w - 24
    m.fallback.height = artH
    m.fallback.translation = [12, 0]
    m.fallback.text = c.title
    if style = "tile" then
        ' a category: just its name, larger, on a brand-tinted plate
        m.plate.color = HexColor(m.cfg.primary, "59")
        m.fallback.color = "0xFFFFFFFF"
    else
        m.plate.color = HexColor(m.cfg.surface)
        m.fallback.color = "0xFFFFFF99"
    end if

    if style = "channel" then
        ' logos keep their shape, with breathing room on the plate
        pad = 22
        m.art.loadDisplayMode = "scaleToFit"
        m.art.width = w - pad * 2
        m.art.height = artH - pad * 2
        m.art.translation = [pad, pad]
    else
        m.art.loadDisplayMode = "scaleToZoom"
        m.art.width = w
        m.art.height = artH
        m.art.translation = [0, 0]
    end if
    m.art.loadWidth = m.art.width
    m.art.loadHeight = m.art.height
    if m.art.uri <> c.imageUrl then m.art.uri = c.imageUrl
    onArtStatus()

    if style = "hero" then
        ' title over the bottom of the picture
        m.strip.visible = true
        m.strip.width = w
        m.strip.height = 52
        m.strip.translation = [0, h - 52]
        m.caption.visible = true
        m.caption.width = w - 32
        m.caption.height = 52
        m.caption.translation = [16, h - 52]
        m.caption.text = c.title
    else if captionH > 0 then
        m.strip.visible = false
        m.caption.visible = true
        m.caption.width = w
        m.caption.height = captionH
        m.caption.translation = [0, artH]
        m.caption.text = c.title
    else
        m.strip.visible = false
        m.caption.visible = false
    end if

    ' how far the viewer has got, along the bottom of the picture
    if c.progress > 0 then
        m.track.visible = true
        m.track.width = w
        m.track.translation = [0, artH - 6]
        m.bar.visible = true
        m.bar.width = (w * c.progress) / 1000
        m.bar.translation = [0, artH - 6]
    else
        m.track.visible = false
        m.bar.visible = false
    end if

    m.lockPlate.visible = c.locked
    m.lockText.visible = c.locked
end sub
