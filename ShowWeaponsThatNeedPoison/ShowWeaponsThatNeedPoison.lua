-- ShowWeaponsThatNeedPoison: shows your main-hand / off-hand weapon icons;
-- whichever has no poison (temporary weapon enchant) applied glows until you
-- reapply.

local ADDON = ...

local SLOTS = { MH = 16, OH = 17 }
local BASE_SIZE = 48 -- icon size in pixels at 100% scale
local DEFAULTS = {
    locked = false,
    scale = 100, -- percent, 0-200
    onlyRogue = true,
    -- When linked, the off-hand icon is attached to the main-hand icon on
    -- linkSide (TOP/LEFT/BOTTOM/RIGHT) with linkGap pixels (0-10) between them.
    linked = false,
    linkSide = "RIGHT",
    linkGap = 2,
    layoutVersion = 3,
    points = {
        MH = { "CENTER", "CENTER", -40, -150 },
        OH = { "CENTER", "CENTER", 40, -150 },
    },
}

-- Session-only (not saved): force both icons to show, glowing, regardless of
-- equipped weapons or poisons. Handy for testing on a low-level character.
local testMode = false

-- Cursor shown over our icons during poison targeting. Session-only override:
-- /swp cursor <name or texture path>, or /swp cursor off.
local cursorName = "Interface\\Cursor\\Cast"

local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant

local db
local icons = {}

-- Applies the valid-target cursor if the mouse is over one of our icons while
-- the game is waiting for a poison target.
local function refreshCursor()
    if not cursorName or not SpellIsTargeting() then return end
    for _, f in pairs(icons) do
        if f.hovered then
            SetCursor(cursorName)
            return
        end
    end
end

-- The game resets the cursor at points we can't see, so re-apply it at
-- several places in each frame's update (each frame's OnUpdate handlers run
-- in a fixed order), which leaves fewer gaps where the default cursor shows.
-- All of these return immediately unless an icon is hovered during targeting.
for _, owner in ipairs({ UIParent, WorldFrame }) do
    pcall(owner.HookScript, owner, "OnUpdate", refreshCursor)
end
local lockButton
local optionsRefresh, createOptionsPanel, openOptions -- defined in the options section
local applyTint -- defined after setGlow

local function copyDefaults(src, dst)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            copyDefaults(v, dst[k])
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

local function say(msg) print("|cff33ff99ShowWeaponsThatNeedPoison:|r " .. msg) end

---------------------------------------------------------------------------
-- Icon frames
---------------------------------------------------------------------------

local function pulseAnim(region, lowAlpha)
    local ag = region:CreateAnimationGroup()
    ag:SetLooping("BOUNCE")
    local a = ag:CreateAnimation("Alpha")
    a:SetFromAlpha(1)
    a:SetToAlpha(lowAlpha)
    a:SetDuration(0.5)
    return ag
end

local function createIcon(key, label)
    local f = CreateFrame("Frame", "ShowWeaponsThatNeedPoison" .. key, UIParent)
    f.key = key
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)

    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetAllPoints()
    f.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    -- Glow: pulsing additive border around the icon.
    f.glow = f:CreateTexture(nil, "OVERLAY")
    f.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    f.glow:SetBlendMode("ADD")
    f.glow:SetPoint("CENTER")
    f.glow:SetVertexColor(0.4, 1, 0.2)
    f.glow:Hide()
    f.glowAnim = pulseAnim(f.glow, 0.25)

    -- Shine: soft inner flash pulsing with the border.
    f.shine = f:CreateTexture(nil, "OVERLAY")
    f.shine:SetAllPoints()
    f.shine:SetColorTexture(0.5, 1, 0.3, 0.3)
    f.shine:SetBlendMode("ADD")
    f.shine:Hide()
    f.shineAnim = pulseAnim(f.shine, 0.1)

    -- Remaining time of the current poison.
    f.time = f:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    f.time:SetPoint("BOTTOM", 0, 2)

    -- Label shown while unlocked.
    f.label = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.label:SetPoint("CENTER")
    f.label:SetText(label)
    f.label:Hide()

    -- All mouse handling lives on a secure button laid over the icon. It has
    -- to be secure because the game only lets secure code pick a weapon while
    -- you are choosing a target for a poison (calling PickupInventoryItem
    -- from addon code is blocked).
    --
    -- Protected frames drag their parent and anchor target into the same
    -- combat restrictions, which would stop us hiding the icon in combat. So
    -- the button is NOT a child of the icon and is NOT anchored to it: it
    -- hangs off UIParent and syncHit() copies the icon's position, size and
    -- visibility onto it whenever we're out of combat.
    local hit = CreateFrame("Button", "ShowWeaponsThatNeedPoison" .. key .. "Hit", UIParent, "SecureActionButtonTemplate")
    hit:SetFrameStrata("MEDIUM")
    hit:SetFrameLevel(f:GetFrameLevel() + 5)
    hit:Hide()
    hit:EnableMouse(true)
    hit:RegisterForClicks("LeftButtonUp")
    hit:SetAttribute("useOnKeyDown", false)
    hit:RegisterForDrag("LeftButton")
    f.hit = hit

    -- Hover highlight.
    local highlight = hit:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
    highlight:SetBlendMode("ADD")

    hit:SetScript("OnDragStart", function()
        if db.locked then return end
        -- When linked, the off-hand icon is attached to the main-hand one, so
        -- dragging either icon moves the pair by moving the main hand.
        f.dragTarget = (db.linked and f.key == "OH") and icons.MH or f
        f.dragTarget:StartMoving()
    end)
    hit:SetScript("OnDragStop", function()
        local target = f.dragTarget or f
        target:StopMovingOrSizing()
        local point, _, relPoint, x, y = target:GetPoint(1)
        db.points[target.key] = { point, relPoint, x, y }
        f.dragTarget = nil
        for _, icon in pairs(icons) do icon.syncHit(icon) end
    end)

    -- Weapon tooltip on hover.
    hit:SetScript("OnEnter", function(self)
        if not f:IsShown() then return end -- stale button over a hidden icon (combat)
        f.hovered = true
        applyTint(f)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if GameTooltip:SetInventoryItem("player", SLOTS[f.key]) then
            if SpellIsTargeting() then
                GameTooltip:AddLine("Click to apply to this weapon", 0.4, 1, 0.2)
            end
            GameTooltip:Show()
        else
            GameTooltip:Hide() -- nothing equipped (placeholder icon)
        end
    end)
    hit:SetScript("OnLeave", function()
        f.hovered = false
        applyTint(f)
        GameTooltip:Hide()
        if cursorName then SetCursor(nil) end -- back to the game's own cursor
    end)

    -- While picking a poison target, give the mouse cursor the "valid target"
    -- look over this icon (the game does this itself over the character
    -- sheet's weapon slots, but not over addon frames). Only ever applied
    -- while hovering one of our icons. Re-applied every frame because the
    -- game resets the cursor.
    hit:SetScript("OnUpdate", refreshCursor)

    -- Apply a poison: after right-clicking a poison the game waits for a
    -- weapon to be picked, and "/use <slot>" picks it. The click only does
    -- something while the game is waiting for that choice; otherwise it would
    -- "use" the weapon (some have on-use effects). Secure attributes can't be
    -- changed in combat, so this works out of combat only.
    hit:SetScript("PreClick", function(self)
        if InCombatLockdown() then return end
        if SpellIsTargeting() then
            self:SetAttribute("type1", "macro")
            self:SetAttribute("macrotext1", "/use " .. SLOTS[f.key])
        else
            self:SetAttribute("type1", nil)
        end
    end)
    hit:SetScript("PostClick", function(self)
        if not InCombatLockdown() then self:SetAttribute("type1", nil) end
    end)

    -- Copies the icon's position, scale and visibility onto its click button.
    -- Out of combat only (protected frames can't be changed in combat); it is
    -- re-run after combat ends, and cached so it only touches the button when
    -- something changed.
    function f.syncHit(self)
        if InCombatLockdown() then return end
        local show = self:IsShown()
        if show then
            local x, y = self:GetCenter()
            local scale = self:GetScale()
            if x and (hit.sx ~= x or hit.sy ~= y or hit.sscale ~= scale) then
                hit.sx, hit.sy, hit.sscale = x, y, scale
                hit:SetScale(scale)
                hit:SetSize(BASE_SIZE, BASE_SIZE)
                hit:ClearAllPoints()
                hit:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
            end
        end
        if hit:IsShown() ~= show then hit:SetShown(show) end
    end

    return f
end

local function syncAllHits()
    for _, f in pairs(icons) do f:syncHit() end
end

local function setGlow(f, on)
    if on then
        if not f.glow:IsShown() then
            f.glow:Show() f.shine:Show()
            f.glowAnim:Play() f.shineAnim:Play()
        end
    elseif f.glow:IsShown() then
        f.glowAnim:Stop() f.shineAnim:Stop()
        f.glow:Hide() f.shine:Hide()
    end
end

-- The glow is green normally (this weapon needs a poison). While the game is
-- waiting for a weapon to be picked for a poison and the mouse is over the
-- icon, it turns yellow (click to apply here).
function applyTint(f)
    if f.hovered and SpellIsTargeting() then
        f.glow:SetVertexColor(1, 0.85, 0.2)
        f.shine:SetColorTexture(1, 0.85, 0.2, 0.3)
    else
        f.glow:SetVertexColor(0.4, 1, 0.2)
        f.shine:SetColorTexture(0.5, 1, 0.3, 0.3)
    end
end

-- Slider says 0-200%; the game rejects a scale of exactly 0, so 0% is clamped
-- to 1% (effectively invisible).
local function effectiveScale()
    return math.max(db.scale, 1) / 100
end

-- Where the off-hand icon sits relative to the main-hand icon when linked:
-- { off-hand anchor point, main-hand anchor point, x direction, y direction }
local LINK_ANCHORS = {
    RIGHT  = { "LEFT",   "RIGHT",  1,  0 },
    LEFT   = { "RIGHT",  "LEFT",  -1,  0 },
    TOP    = { "BOTTOM", "TOP",    0,  1 },
    BOTTOM = { "TOP",    "BOTTOM", 0, -1 },
}

local function positionLockButton()
    if not lockButton then return end
    -- Sit below the linked pair (below the off hand if it is underneath).
    local anchor, x = icons.MH, 40
    if db.linked then
        local a = LINK_ANCHORS[db.linkSide]
        if db.linkSide == "BOTTOM" then anchor = icons.OH end
        x = a[3] * (BASE_SIZE + db.linkGap) / 2 * effectiveScale()
    end
    lockButton:ClearAllPoints()
    lockButton:SetPoint("TOP", anchor, "BOTTOM", x, -20)
end

local function layout()
    for _, f in pairs(icons) do
        f:SetSize(BASE_SIZE, BASE_SIZE)
        f.glow:SetSize(BASE_SIZE * 1.9, BASE_SIZE * 1.9)
        f:SetScale(effectiveScale())
        f:ClearAllPoints()
        if db.linked and f.key == "OH" then
            local a = LINK_ANCHORS[db.linkSide]
            f:SetPoint(a[1], icons.MH, a[2], a[3] * db.linkGap, a[4] * db.linkGap)
        else
            local p = db.points[f.key]
            f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
        end
    end
    positionLockButton()
    if lockButton then lockButton:SetShown(not db.locked) end
    syncAllHits()
end

-- Changes scale while keeping each icon's centre where it is on screen.
local function setScale(pct)
    pct = math.max(0, math.min(200, math.floor(pct + 0.5)))
    if db.scale == pct then return end
    -- Measure every icon before changing any scale: a linked off-hand icon
    -- moves when the main hand rescales.
    local centres = {}
    for _, f in pairs(icons) do
        local x, y = f:GetCenter()
        if x then centres[f] = { x * f:GetScale(), y * f:GetScale() } end
    end
    local newScale = math.max(pct, 1) / 100
    for f, c in pairs(centres) do
        db.points[f.key] = { "CENTER", "BOTTOMLEFT", c[1] / newScale, c[2] / newScale }
    end
    db.scale = pct
    layout()
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

-- Rogues learn the passive "Poisons" ability at level 20; until then there is
-- nothing to remind them about.
local POISONS_SPELL_ID = 2842

local function knowsPoisons()
    if IsPlayerSpell then return IsPlayerSpell(POISONS_SPELL_ID) end
    return IsSpellKnown(POISONS_SPELL_ID)
end

local function isWeapon(slot)
    local id = GetInventoryItemID("player", slot)
    if not id then return false end
    if not GetItemInfoInstant then return true end
    local _, _, _, _, _, classID = GetItemInfoInstant(id)
    return classID == 2 -- weapon (not shield / held-in-off-hand)
end

local function update()
    if not db then return end
    if db.onlyRogue and select(2, UnitClass("player")) ~= "ROGUE" then
        for _, f in pairs(icons) do f:Hide() end
        if lockButton then lockButton:Hide() end
        syncAllHits()
        return
    end

    local poisonsKnown = knowsPoisons()
    local hasMH, mhExp, _, _, hasOH, ohExp = GetWeaponEnchantInfo()
    local info = {
        MH = { has = hasMH, exp = mhExp },
        OH = { has = hasOH, exp = ohExp },
    }

    for key, f in pairs(icons) do
        local slot = SLOTS[key]
        local tex = GetInventoryItemTexture("player", slot)
        local st = info[key]
        f.label:SetShown(not db.locked)

        if testMode then
            f:Show()
            f.icon:SetTexture(tex or "Interface\\Icons\\Ability_Poisons")
            f.icon:SetDesaturated(false)
            f.icon:SetAlpha(1)
            f.time:SetText("")
            setGlow(f, true)
        elseif poisonsKnown and tex and isWeapon(slot) and not st.has then
            -- Weapon with no poison: show it glowing.
            f:Show()
            f.icon:SetTexture(tex)
            f.icon:SetDesaturated(false)
            f.icon:SetAlpha(1)
            f.time:SetText("")
            setGlow(f, true)
        elseif not db.locked then
            -- Unlocked: keep a dimmed placeholder visible (even if poisoned
            -- or no weapon) so the icon can be positioned.
            f:Show()
            f.icon:SetTexture(tex or "Interface\\Icons\\Ability_Poisons")
            f.icon:SetDesaturated(true)
            f.icon:SetAlpha(0.5)
            f.time:SetText("")
            setGlow(f, false)
        else
            if GameTooltip:IsOwned(f.hit) then GameTooltip:Hide() end
            f:Hide()
            setGlow(f, false)
        end

        -- An icon hidden under the mouse never gets OnLeave.
        if f.hovered and not f:IsShown() then f.hovered = false end
        applyTint(f)
    end
    syncAllHits()
end

---------------------------------------------------------------------------
-- Setup, events, slash commands
---------------------------------------------------------------------------

local function createLockButton()
    local b = CreateFrame("Button", "ShowWeaponsThatNeedPoisonLockButton", UIParent, "UIPanelButtonTemplate")
    b:SetSize(120, 24)
    b:SetText("Lock position")
    b:SetPoint("TOP", icons.MH, "BOTTOM", 40, -20)
    b:SetScript("OnClick", function()
        db.locked = true
        layout() update()
        say("locked. Use /swp unlock to move again.")
    end)
    return b
end

---------------------------------------------------------------------------
-- Options panel (Esc > Options > AddOns)
---------------------------------------------------------------------------

local PANEL_NAME = "ShowWeaponsThatNeedPoison"
local optionsCategory

function optionsRefresh() end -- replaced once the panel exists

function createOptionsPanel()
    local panel = CreateFrame("Frame")
    panel.name = PANEL_NAME

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(PANEL_NAME)

    -- Layout, top to bottom: lock, scale, reset, then the linking options.
    -- Everything is placed from the panel's top-left so edges line up:
    -- controls at x=16 (sliders x=20, as their bar has a small inset), and the
    -- link sub-options indented to x=40.
    local function place(frame, x, y)
        frame:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
    end

    local slider = CreateFrame("Slider", "ShowWeaponsThatNeedPoisonScaleSlider", panel, "OptionsSliderTemplate")
    place(slider, 20, -110)
    slider:SetWidth(260)
    slider:SetMinMaxValues(0, 200)
    slider:SetValueStep(1)
    if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
    _G[slider:GetName() .. "Low"]:SetText("0%")
    _G[slider:GetName() .. "High"]:SetText("200%")
    local sliderText = _G[slider:GetName() .. "Text"]

    local refreshing = false
    slider:SetScript("OnValueChanged", function(_, value)
        if refreshing then return end
        setScale(value)
        sliderText:SetText("Icon scale: " .. db.scale .. "%")
    end)

    -- Link the two icons: off hand attaches to the main hand on one side.
    local link = CreateFrame("CheckButton", "ShowWeaponsThatNeedPoisonLinkCheck", panel, "UICheckButtonTemplate")
    place(link, 16, -200)
    _G[link:GetName() .. "Text"]:SetText("Link the two icons together")

    local sideLabel = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    place(sideLabel, 44, -236)
    sideLabel:SetText("Off hand sits on the main hand's:")

    local SIDES = { { "TOP", "Top" }, { "LEFT", "Left" }, { "BOTTOM", "Bottom" }, { "RIGHT", "Right" } }
    local sideButtons = {}
    local function refreshLinkWidgets() end -- assigned below
    for i, s in ipairs(SIDES) do
        -- Radio button: a CheckButton skinned with Blizzard's radio texture
        -- (unchecked / checked / highlight laid out side by side). Only one
        -- side is ever selected; refreshLinkWidgets enforces that.
        local b = CreateFrame("CheckButton", "ShowWeaponsThatNeedPoisonSide" .. s[1], panel)
        b:SetSize(16, 16)
        place(b, 44 + (i - 1) * 80, -258)
        b:SetNormalTexture("Interface\\Buttons\\UI-RadioButton")
        b:GetNormalTexture():SetTexCoord(0, 0.25, 0, 1)
        b:SetCheckedTexture("Interface\\Buttons\\UI-RadioButton")
        b:GetCheckedTexture():SetTexCoord(0.25, 0.5, 0, 1)
        b:SetHighlightTexture("Interface\\Buttons\\UI-RadioButton", "ADD")
        b:GetHighlightTexture():SetTexCoord(0.5, 0.75, 0, 1)
        b.text = b:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        b.text:SetPoint("LEFT", b, "RIGHT", 4, 0)
        b.text:SetText(s[2])
        b.side = s[1]
        b:SetScript("OnClick", function(self)
            db.linkSide = self.side
            layout()
            refreshLinkWidgets()
        end)
        sideButtons[i] = b
    end

    local gap = CreateFrame("Slider", "ShowWeaponsThatNeedPoisonGapSlider", panel, "OptionsSliderTemplate")
    place(gap, 44, -325)
    gap:SetWidth(200)
    gap:SetMinMaxValues(0, 10)
    gap:SetValueStep(1)
    if gap.SetObeyStepOnDrag then gap:SetObeyStepOnDrag(true) end
    _G[gap:GetName() .. "Low"]:SetText("0")
    _G[gap:GetName() .. "High"]:SetText("10")
    local gapText = _G[gap:GetName() .. "Text"]
    gap:SetScript("OnValueChanged", function(_, value)
        if refreshing then return end
        db.linkGap = math.floor(value + 0.5)
        gapText:SetText("Gap between icons: " .. db.linkGap)
        layout()
    end)

    function refreshLinkWidgets()
        link:SetChecked(db.linked)
        for _, b in ipairs(sideButtons) do
            b:SetChecked(db.linkSide == b.side)
            if db.linked then b:Enable() else b:Disable() end
            b:SetAlpha(db.linked and 1 or 0.5)
        end
        gap:SetAlpha(db.linked and 1 or 0.5)
        gap:EnableMouse(db.linked)
        sideLabel:SetAlpha(db.linked and 1 or 0.5)
        gapText:SetText("Gap between icons: " .. db.linkGap)
    end

    link:SetScript("OnClick", function(self)
        db.linked = self:GetChecked() and true or false
        layout()
        refreshLinkWidgets()
    end)

    local lock = CreateFrame("CheckButton", "ShowWeaponsThatNeedPoisonLockCheck", panel, "UICheckButtonTemplate")
    place(lock, 16, -48)
    _G[lock:GetName() .. "Text"]:SetText("Lock icon positions")
    lock:SetScript("OnClick", function(self)
        db.locked = self:GetChecked() and true or false
        layout() update()
    end)

    local reset = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    reset:SetSize(160, 24)
    reset:SetText("Reset position and scale")
    place(reset, 20, -150)
    reset:SetScript("OnClick", function()
        db.points = CopyTable(DEFAULTS.points)
        db.scale = DEFAULTS.scale
        layout() optionsRefresh()
    end)

    function optionsRefresh()
        refreshing = true
        slider:SetValue(db.scale)
        gap:SetValue(db.linkGap)
        refreshing = false
        refreshLinkWidgets()
        sliderText:SetText("Icon scale: " .. db.scale .. "%")
        lock:SetChecked(db.locked)
    end
    panel:SetScript("OnShow", optionsRefresh)

    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        optionsCategory = Settings.RegisterCanvasLayoutCategory(panel, PANEL_NAME)
        Settings.RegisterAddOnCategory(optionsCategory)
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
        optionsCategory = panel
    end
end

function openOptions()
    if Settings and Settings.OpenToCategory and optionsCategory and optionsCategory.GetID then
        Settings.OpenToCategory(optionsCategory:GetID())
    elseif InterfaceOptionsFrame_OpenToCategory and optionsCategory then
        InterfaceOptionsFrame_OpenToCategory(optionsCategory)
        InterfaceOptionsFrame_OpenToCategory(optionsCategory) -- first call can miss
    else
        say("open Esc > Options > AddOns > " .. PANEL_NAME)
    end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "CURSOR_CHANGED" or event == "CURSOR_UPDATE" then
        refreshCursor()
        return
    end
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON then return end
        ShowWeaponsThatNeedPoisonDB = ShowWeaponsThatNeedPoisonDB or {}
        db = ShowWeaponsThatNeedPoisonDB
        local version = db.layoutVersion or 1
        -- v1.0.0 defaults overlapped the two icons; reset saved positions once.
        if version < 2 then db.points = nil end
        -- v3: pixel size replaced by a percentage scale.
        if version < 3 then
            if type(db.size) == "number" and not db.scale then
                db.scale = math.max(0, math.min(200, math.floor(db.size / BASE_SIZE * 100 + 0.5)))
            end
            db.size = nil
        end
        db.layoutVersion = DEFAULTS.layoutVersion
        copyDefaults(DEFAULTS, db)

        icons.MH = createIcon("MH", "MH")
        icons.OH = createIcon("OH", "OH")
        lockButton = createLockButton()
        layout()
        createOptionsPanel()

        self:UnregisterEvent("ADDON_LOADED")
        self:RegisterEvent("PLAYER_ENTERING_WORLD")
        self:RegisterEvent("UNIT_INVENTORY_CHANGED")
        self:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
        self:RegisterEvent("SPELLS_CHANGED") -- learning Poisons
        self:RegisterEvent("PLAYER_REGEN_ENABLED") -- leave combat: resync click buttons
        self:RegisterEvent("CURRENT_SPELL_CAST_CHANGED") -- poison targeting starts/stops
        -- The game resets the cursor on its own schedule; re-apply ours as
        -- soon as it does (the event name differs between client versions).
        pcall(self.RegisterEvent, self, "CURSOR_CHANGED")
        pcall(self.RegisterEvent, self, "CURSOR_UPDATE")
        -- Enchant expiry fires no event, so poll.
        C_Timer.NewTicker(0.5, update)
    end
    update()
end)

SLASH_SHOWWEAPONSTHATNEEDPOISON1 = "/swp"
SLASH_SHOWWEAPONSTHATNEEDPOISON2 = "/poison"
SlashCmdList.SHOWWEAPONSTHATNEEDPOISON = function(msg)
    if not db then return end
    local cmd, arg = msg:match("^(%S*)%s*(.-)$")
    cmd = cmd:lower()
    if cmd == "lock" then
        db.locked = true layout() update() say("locked.")
    elseif cmd == "unlock" then
        db.locked = false layout() update() say("unlocked - drag the icons, then click Lock.")
    elseif cmd == "scale" then
        local n = tonumber(arg)
        if n and n >= 0 and n <= 200 then
            setScale(n)
            if optionsRefresh then optionsRefresh() end
            say("scale " .. db.scale .. "%")
        else
            say("usage: /swp scale 0-200 (100 = default)")
        end
    elseif cmd == "link" then
        local v = arg:lower()
        if v == "on" then db.linked = true
        elseif v == "off" then db.linked = false
        else db.linked = not db.linked end
        layout() if optionsRefresh then optionsRefresh() end
        say(db.linked and "icons linked." or "icons unlinked.")
    elseif cmd == "side" then
        local side = arg:upper()
        if LINK_ANCHORS[side] then
            db.linkSide = side
            layout() if optionsRefresh then optionsRefresh() end
            say("off hand sits on the main hand's " .. side:lower() .. ".")
        else
            say("usage: /swp side top|left|bottom|right")
        end
    elseif cmd == "gap" then
        local n = tonumber(arg)
        if n and n >= 0 and n <= 10 then
            db.linkGap = math.floor(n + 0.5)
            layout() if optionsRefresh then optionsRefresh() end
            say("gap " .. db.linkGap)
        else
            say("usage: /swp gap 0-10")
        end
    elseif cmd == "options" or cmd == "config" then
        openOptions()
    elseif cmd == "reset" then
        db.points = CopyTable(DEFAULTS.points)
        layout() say("positions reset.")
    elseif cmd == "test" then
        testMode = not testMode update()
        say(testMode and "test mode ON - both icons forced visible (resets on reload)." or "test mode off.")
    elseif cmd == "cursor" then
        -- Session-only: lets the cursor shown over our icons be tried out
        -- without editing the addon. An invalid name shows a black square.
        if arg == "" then
            say("cursor over icons: " .. tostring(cursorName) .. " (usage: /swp cursor <name or texture path> | off)")
        elseif arg:lower() == "off" then
            cursorName = nil
            SetCursor(nil)
            say("cursor override off.")
        else
            cursorName = arg
            say("cursor over icons set to " .. arg .. " (until reload).")
        end
    elseif cmd == "status" then
        local mh, mhExp, _, _, oh, ohExp = GetWeaponEnchantInfo()
        say(("class=%s poisonsKnown=%s locked=%s MH tex=%s OH tex=%s"):format(select(2, UnitClass("player")),
            tostring(knowsPoisons()), tostring(db.locked),
            tostring(GetInventoryItemTexture("player", 16)), tostring(GetInventoryItemTexture("player", 17))))
        say(("enchant MH=%s(%s) OH=%s(%s)"):format(tostring(mh), tostring(mhExp), tostring(oh), tostring(ohExp)))
    elseif cmd == "all" then
        db.onlyRogue = not db.onlyRogue update()
        say(db.onlyRogue and "only active on Rogues." or "active on all classes (for testing).")
    else
        say("/swp options | unlock | lock | scale <0-200> | link | side <x> | gap <0-10> | reset | test | cursor | status | all")
    end
end
