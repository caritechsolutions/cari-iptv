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
    artH = h - captionH

    m.plate.width = w
    m.plate.height = artH
    m.fallback.width = w - 24
    m.fallback.height = artH
    m.fallback.translation = [12, 0]
    m.fallback.text = c.title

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

    if style = "hero" then
        ' title over the bottom of the picture
        m.strip.visible = true
        m.strip.width = w
        m.strip.height = 64
        m.strip.translation = [0, h - 64]
        m.caption.visible = true
        m.caption.width = w - 40
        m.caption.height = 64
        m.caption.translation = [20, h - 64]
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

    m.lockPlate.visible = c.locked
    m.lockText.visible = c.locked
end sub
