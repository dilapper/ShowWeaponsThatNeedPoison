-- MhmmRoguePoisonReminder: shows your main-hand / off-hand weapon icons;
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
    -- Direction the poison pop-out opens from an icon (TOP/BOTTOM/LEFT/RIGHT).
    flyoutSide = "TOP",
    -- Tint the weapon icons' borders by item rarity; off gives them the plain
    -- border the poisons have.
    showRarity = true,
    layoutVersion = 3,
    points = {
        MH = { "CENTER", "CENTER", -40, -150 },
        OH = { "CENTER", "CENTER", 40, -150 },
    },
}

-- Session-only (not saved): force both icons to show, glowing, regardless of
-- equipped weapons or poisons. Handy for testing on a low-level character.
local testMode = false

local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant

local db
local icons = {}
local lockButton
local optionsRefresh, createOptionsPanel, openOptions -- defined in the options section
local applyTint -- defined after setGlow
local showFlyout, hideFlyout -- defined in the poison pop-out section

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

local function say(msg) print("|cff33ff99Mhmm Rogue Poison Reminder:|r " .. msg) end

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

-- The border frame draws its visible ring a little inside the frame's edge, so
-- the icon art is inset by this much to stay inside the ring.
local ICON_INSET = 2
-- Item quality whose border colour the poisons have: Common (white). Weapons use
-- it too when "show weapon rarity" is off.
local PLAIN_QUALITY = 1

-- Blizzard's standard item-slot border (the frame seen on equipment and bag
-- slots), sized to the frame and tinted with the item's rarity colour.
local function setBorderQuality(frame, quality)
    local r, g, b = 1, 1, 1
    local color = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    if color then r, g, b = color.r, color.g, color.b end
    frame.border:SetVertexColor(r, g, b)
end

-- With above = true the border lives on its own child frame so it draws over
-- the glow's child frame (child frames draw over their parent's textures).
local function addBorder(frame, above)
    local host = frame
    if above then
        host = CreateFrame("Frame", nil, frame)
        host:SetAllPoints(frame)
        host:SetFrameLevel(frame:GetFrameLevel() + 3)
    end
    frame.border = host:CreateTexture(nil, "OVERLAY", nil, 6)
    frame.border:SetAllPoints(frame)
    frame.border:SetTexture("Interface\\Common\\WhiteIconFrame")
    setBorderQuality(frame, nil)
end

-- The game shows "Equipped" comparison tooltips beside a weapon tooltip. They
-- are just noise for the weapon icons, so hide them while one is hovered.
local function hideCompareTooltips()
    if ShoppingTooltip1 then ShoppingTooltip1:Hide() end
    if ShoppingTooltip2 then ShoppingTooltip2:Hide() end
end

if GameTooltip_ShowCompareItem then
    hooksecurefunc("GameTooltip_ShowCompareItem", function()
        for _, icon in pairs(icons) do
            if GameTooltip:IsOwned(icon.hit) then hideCompareTooltips() return end
        end
    end)
end

local function createIcon(key, label)
    local f = CreateFrame("Frame", "MhmmRoguePoisonReminder" .. key, UIParent)
    f.key = key
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)

    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    addBorder(f, true)

    -- Glow: pulsing additive border around the icon.
    -- The glow texture is bigger than the icon (and lopsided), so it sits on a
    -- frame nested inside a clipping frame the size of the icon: the glow shows
    -- only within the icon's bounds, never outside the border.
    f.glowClip = CreateFrame("Frame", nil, f)
    f.glowClip:SetAllPoints(f)
    if f.glowClip.SetClipsChildren then f.glowClip:SetClipsChildren(true) end
    local glowHost = CreateFrame("Frame", nil, f.glowClip)
    glowHost:SetAllPoints(f.glowClip)
    f.glow = glowHost:CreateTexture(nil, "OVERLAY")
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

    -- Trim the green glow and shine to the border's rounded outer shape. The
    -- clip above is square, which would leave green in the rounded corners and
    -- 1px past the ring. Blizzard's item slots use the same icon mask.
    if f.CreateMaskTexture and f.glow.AddMaskTexture then
        local function maskFor(host, region)
            local mask = host:CreateMaskTexture()
            mask:SetTexture("Interface\\Common\\common-iconmask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            mask:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
            mask:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
            region:AddMaskTexture(mask)
        end
        maskFor(glowHost, f.glow)
        maskFor(f, f.shine)
    end

    f.icon:SetPoint("TOPLEFT", ICON_INSET, -ICON_INSET)
    f.icon:SetPoint("BOTTOMRIGHT", -ICON_INSET, ICON_INSET)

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
    local hit = CreateFrame("Button", "MhmmRoguePoisonReminder" .. key .. "Hit", UIParent, "SecureActionButtonTemplate")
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
        showFlyout(f)
        -- Keep the weapon tooltip clear of a pop-out opening to the right.
        GameTooltip:SetOwner(self, db.flyoutSide == "RIGHT" and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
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
    end)

    -- Backstop for clients that show the comparison tooltips another way.
    hit:SetScript("OnUpdate", function()
        if f.hovered then hideCompareTooltips() end
    end)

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
    if (f.hovered and SpellIsTargeting()) or f.flyHover then
        f.glow:SetVertexColor(1, 0.85, 0.2)
        f.shine:SetColorTexture(1, 0.85, 0.2, 0.3)
    else
        f.glow:SetVertexColor(0.4, 1, 0.2)
        f.shine:SetColorTexture(0.5, 1, 0.3, 0.3)
    end
end

---------------------------------------------------------------------------
-- Poison pop-out
---------------------------------------------------------------------------
-- Hovering an icon (when no poison has been picked yet) opens a pop-out of the
-- poisons in your bags. Clicking one applies it to that weapon.
--
-- The buttons are secure (only secure code can pick a weapon for a poison), so
-- like the click buttons on the icons they are neither children of nor
-- anchored to the icons, and they can only be shown, hidden or changed out of
-- combat. In combat the pop-out simply doesn't open.

local FLY_SIZE = BASE_SIZE -- same size as the icons (both follow the icon scale)
local FLY_PAD = 2 -- space between buttons
local FLY_GAP = 18 -- space between the icon and the first button; holds the arrow
local MAX_FLY = 8

-- Unit direction (x, y) for each side the pop-out can open towards.
local FLY_DIR = { TOP = { 0, 1 }, BOTTOM = { 0, -1 }, LEFT = { -1, 0 }, RIGHT = { 1, 0 } }

-- Rotation (radians) of the arrow so it points the way the pop-out opens, i.e.
-- from the weapon towards the poisons. The "bag-arrow" atlas points LEFT at 0 and
-- UP at 3*pi/2 (Blizzard's bag bar toggle uses the same values).
local FLY_ROT = { LEFT = 0, BOTTOM = math.pi / 2, RIGHT = math.pi, TOP = 3 * math.pi / 2 }

-- The anchor point on the opposite side, for attaching a button to the one before it.
local OPPOSITE = { TOP = "BOTTOM", BOTTOM = "TOP", LEFT = "RIGHT", RIGHT = "LEFT" }

-- Rogue poisons are recognised by name (ranks are roman-numeral suffixes), in
-- the order they are listed in the pop-out.
local POISON_FAMILIES = {
    "Instant Poison", "Deadly Poison", "Crippling Poison",
    "Mind-numbing Poison", "Wound Poison", "Anesthetic Poison",
}

local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local getNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots

local function poisonFamily(name)
    for i, family in ipairs(POISON_FAMILIES) do
        if name:sub(1, #family) == family then return i end
    end
end

-- itemID, count, icon, link for a bag slot, on either bag API.
local function bagItem(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then return info.itemID, info.stackCount or 1, info.iconFileID, info.hyperlink end
    elseif GetContainerItemInfo then
        local icon, count, _, _, _, _, link = GetContainerItemInfo(bag, slot)
        if link then return tonumber(link:match("item:(%d+)")), count or 1, icon, link end
    end
end

-- Poisons in the bags, one entry per item with the total count across stacks.
local function findPoisons()
    local seen, list = {}, {}
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, getNumSlots(bag) or 0 do
            local id, count, icon, link = bagItem(bag, slot)
            if id then
                local entry = seen[id]
                if entry then
                    entry.count = entry.count + count
                elseif entry == nil then
                    local name, _, quality, _, minLevel = getItemInfo(id)
                    local family = name and poisonFamily(name)
                    if family then
                        entry = { id = id, icon = icon, link = link, count = count,
                                  family = family, level = minLevel or 0, quality = quality }
                        list[#list + 1] = entry
                    end
                    seen[id] = entry or false -- remember non-poisons too
                end
            end
        end
    end
    -- Within a family, the highest rank first.
    table.sort(list, function(a, b)
        if a.family ~= b.family then return a.family < b.family end
        if a.level ~= b.level then return a.level > b.level end
        return a.id > b.id
    end)
    return list
end

local flyout
local flyButtons = {}

local function createFlyButton(i)
    local b = CreateFrame("Button", "MhmmRoguePoisonReminderFly" .. i, flyout, "SecureActionButtonTemplate")
    b:SetSize(FLY_SIZE, FLY_SIZE)
    b:SetClampedToScreen(true)
    b:RegisterForClicks("LeftButtonUp")
    b:SetAttribute("useOnKeyDown", false)

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", ICON_INSET, -ICON_INSET)
    b.icon:SetPoint("BOTTOMRIGHT", -ICON_INSET, ICON_INSET)
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    addBorder(b)

    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    b.count:SetPoint("BOTTOMRIGHT", -2, 2)

    local highlight = b:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
    highlight:SetBlendMode("ADD")

    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(self.link)
        -- Hovering a pop-out poison lights up the weapon it would go on.
        local owner = flyout and flyout.owner
        if owner then owner.flyHover = true applyTint(owner) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
        GameTooltip:Hide()
        local owner = flyout and flyout.owner
        if owner then owner.flyHover = false applyTint(owner) end
    end)
    -- The macro has already run by now; close the pop-out.
    b:SetScript("PostClick", function() hideFlyout() end)
    return b
end

function hideFlyout()
    if flyout and flyout:IsShown() and not InCombatLockdown() then flyout:Hide() end
end

-- Opens the pop-out for icon f. Does nothing in combat, while a poison is
-- already picked (the icon is clickable then), or while positioning icons.
function showFlyout(f)
    if InCombatLockdown() or SpellIsTargeting() or not db.locked then return end
    local list = findPoisons()
    if #list == 0 then hideFlyout() return end
    local x = f:GetCenter()
    if not x then return end

    if not flyout then
        flyout = CreateFrame("Frame", "MhmmRoguePoisonReminderFlyout", UIParent)
        flyout:SetFrameStrata("HIGH")
        -- Arrow between the icon and the poisons, pointing the way the pop-out opens.
        flyout.arrow = flyout:CreateTexture(nil, "OVERLAY")
        flyout.arrowOK = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("bag-arrow") ~= nil
        if flyout.arrowOK then flyout.arrow:SetAtlas("bag-arrow") end
        flyout:SetScript("OnHide", function(self)
            if self.owner then self.owner.flyHover = false applyTint(self.owner) end
        end)
        flyout:Hide()
        -- Close once the mouse has been off the icons and buttons for a moment.
        flyout:SetScript("OnUpdate", function(self, elapsed)
            if InCombatLockdown() then
                self:SetAlpha(0) -- can't hide secure buttons in combat; at least don't show them
                return
            end
            self:SetAlpha(1)
            if SpellIsTargeting() then self:Hide() return end
            local over = false
            for _, icon in pairs(icons) do
                if icon.hit:IsMouseOver() then over = true end
            end
            for _, b in ipairs(flyButtons) do
                if b:IsShown() and b:IsMouseOver() then over = true end
            end
            if over then
                self.idle = 0
            else
                self.idle = (self.idle or 0) + elapsed
                if self.idle > 0.3 then self:Hide() end
            end
        end)
    end

    local scale = f:GetScale()
    local side = FLY_DIR[db.flyoutSide] and db.flyoutSide or "TOP"
    local dir = FLY_DIR[side]
    for i = 1, MAX_FLY do
        local entry, b = list[i], flyButtons[i]
        if entry then
            if not b then
                b = createFlyButton(i)
                flyButtons[i] = b
            end
            b.link = entry.link or ("item:" .. entry.id)
            b.icon:SetTexture(entry.icon)
            setBorderQuality(b, entry.quality)
            b.count:SetText(entry.count)
            b:SetAttribute("type1", "macro")
            b:SetAttribute("macrotext1", "/use item:" .. entry.id .. "\n/use " .. SLOTS[f.key])
            -- Same scale as the icon, so distances here are in icon units.
            b:SetScale(scale)
            -- Attached to the icon's click button (then to the previous button), so
            -- every button shares the icon's centre line exactly, with no separately
            -- rounded coordinates.
            b:ClearAllPoints()
            if i == 1 then
                b:SetPoint(OPPOSITE[side], f.hit, side, dir[1] * FLY_GAP, dir[2] * FLY_GAP)
            else
                b:SetPoint(OPPOSITE[side], flyButtons[i - 1], side, dir[1] * FLY_PAD, dir[2] * FLY_PAD)
            end
            b:Show()
        elseif b then
            b:Hide()
        end
    end
    if flyout.arrowOK then
        flyout.arrow:SetSize(10 * scale, 16 * scale)
        flyout.arrow:ClearAllPoints()
        flyout.arrow:SetPoint("CENTER", f.hit, side,
            dir[1] * FLY_GAP / 2 * scale, dir[2] * FLY_GAP / 2 * scale)
        if flyout.arrow.SetRotation then flyout.arrow:SetRotation(FLY_ROT[db.flyoutSide] or FLY_ROT.TOP) end
        flyout.arrow:Show()
    end
    flyout.owner = f
    flyout.idle = 0
    flyout:Show()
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
        setBorderQuality(f, db.showRarity and GetInventoryItemQuality("player", slot) or PLAIN_QUALITY)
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
    local b = CreateFrame("Button", "MhmmRoguePoisonReminderLockButton", UIParent, "UIPanelButtonTemplate")
    b:SetSize(120, 24)
    b:SetText("Lock position")
    b:SetPoint("TOP", icons.MH, "BOTTOM", 40, -20)
    b:SetScript("OnClick", function()
        db.locked = true
        layout() update()
        say("locked. Use /mhmmpoison unlock to move again.")
    end)
    return b
end

---------------------------------------------------------------------------
-- Options panel (Esc > Options > AddOns)
---------------------------------------------------------------------------

local PANEL_NAME = "Mhmm Rogue Poison Reminder"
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

    local slider = CreateFrame("Slider", "MhmmRoguePoisonReminderScaleSlider", panel, "OptionsSliderTemplate")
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
    local link = CreateFrame("CheckButton", "MhmmRoguePoisonReminderLinkCheck", panel, "UICheckButtonTemplate")
    place(link, 16, -200)
    _G[link:GetName() .. "Text"]:SetText("Link the two icons together")

    local sideLabel = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    place(sideLabel, 44, -236)
    sideLabel:SetText("Off hand sits on the main hand's:")

    -- A row of Top / Left / Bottom / Right radio buttons: CheckButtons skinned
    -- with Blizzard's radio texture (unchecked / checked / highlight laid out
    -- side by side). The caller keeps exactly one checked, from onSelect.
    local SIDES = { { "TOP", "Top" }, { "LEFT", "Left" }, { "BOTTOM", "Bottom" }, { "RIGHT", "Right" } }
    local function createSideRadios(namePrefix, x, y, onSelect)
        local buttons = {}
        for i, s in ipairs(SIDES) do
            local b = CreateFrame("CheckButton", "MhmmRoguePoisonReminder" .. namePrefix .. s[1], panel)
            b:SetSize(16, 16)
            place(b, x + (i - 1) * 80, y)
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
            b:SetScript("OnClick", function(self) onSelect(self.side) end)
            buttons[i] = b
        end
        return buttons
    end

    local function refreshLinkWidgets() end -- assigned below
    local sideButtons = createSideRadios("Side", 44, -258, function(side)
        db.linkSide = side
        layout()
        refreshLinkWidgets()
    end)

    -- Which way the poison pop-out opens from an icon.
    local flyLabel = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    place(flyLabel, 16, -372)
    flyLabel:SetText("Poison pop-out opens towards the:")
    local flyRadios = createSideRadios("Fly", 20, -396, function(side)
        db.flyoutSide = side
        optionsRefresh()
    end)

    local gap = CreateFrame("Slider", "MhmmRoguePoisonReminderGapSlider", panel, "OptionsSliderTemplate")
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

    local lock = CreateFrame("CheckButton", "MhmmRoguePoisonReminderLockCheck", panel, "UICheckButtonTemplate")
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

    local rarity = CreateFrame("CheckButton", "MhmmRoguePoisonReminderRarityCheck", panel, "UICheckButtonTemplate")
    place(rarity, 16, -432)
    _G[rarity:GetName() .. "Text"]:SetText("Show weapon rarity on the icon borders")
    rarity:SetScript("OnClick", function(self)
        db.showRarity = self:GetChecked() and true or false
        update()
    end)

    function optionsRefresh()
        refreshing = true
        slider:SetValue(db.scale)
        gap:SetValue(db.linkGap)
        refreshing = false
        refreshLinkWidgets()
        for _, b in ipairs(flyRadios) do b:SetChecked(db.flyoutSide == b.side) end
        rarity:SetChecked(db.showRarity)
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
local EVENTS = {
    "PLAYER_ENTERING_WORLD",
    "UNIT_INVENTORY_CHANGED",
    "PLAYER_EQUIPMENT_CHANGED",
    "SPELLS_CHANGED", -- learning Poisons
    "PLAYER_REGEN_ENABLED", -- leave combat: resync click buttons
    "CURRENT_SPELL_CAST_CHANGED", -- poison targeting starts/stops
    "PLAYER_REGEN_DISABLED", -- entering combat: close the poison pop-out
}
local ticker

-- Stay idle (no events, no timer) on classes the addon has nothing to show.
local function applyActive()
    local active = not db.onlyRogue or select(2, UnitClass("player")) == "ROGUE"
    if active and not ticker then
        for _, event in ipairs(EVENTS) do frame:RegisterEvent(event) end
        -- Enchant expiry fires no event, so poll.
        ticker = C_Timer.NewTicker(0.5, update)
    elseif not active and ticker then
        for _, event in ipairs(EVENTS) do frame:UnregisterEvent(event) end
        ticker:Cancel()
        ticker = nil
    end
    update()
end

frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON then return end
        MhmmRoguePoisonReminderDB = MhmmRoguePoisonReminderDB or {}
        db = MhmmRoguePoisonReminderDB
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
        self:RegisterEvent("PLAYER_LOGIN")
    elseif event == "PLAYER_LOGIN" then
        applyActive()
        return
    elseif event == "PLAYER_REGEN_DISABLED" then
        hideFlyout()
        return
    end
    update()
end)

SLASH_MHMMROGUEPOISONREMINDER1 = "/mhmmpoison"
SlashCmdList.MHMMROGUEPOISONREMINDER = function(msg)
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
            say("usage: /mhmmpoison scale 0-200 (100 = default)")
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
            say("usage: /mhmmpoison side top|left|bottom|right")
        end
    elseif cmd == "gap" then
        local n = tonumber(arg)
        if n and n >= 0 and n <= 10 then
            db.linkGap = math.floor(n + 0.5)
            layout() if optionsRefresh then optionsRefresh() end
            say("gap " .. db.linkGap)
        else
            say("usage: /mhmmpoison gap 0-10")
        end
    elseif cmd == "rarity" then
        local v = arg:lower()
        if v == "on" then db.showRarity = true
        elseif v == "off" then db.showRarity = false
        else db.showRarity = not db.showRarity end
        update() if optionsRefresh then optionsRefresh() end
        say(db.showRarity and "weapon borders show item rarity." or "weapon borders are plain.")
    elseif cmd == "popout" then
        local side = arg:upper()
        if FLY_DIR[side] then
            db.flyoutSide = side
            if optionsRefresh then optionsRefresh() end
            say("poison pop-out opens towards the " .. side:lower() .. ".")
        else
            say("usage: /mhmmpoison popout top|bottom|left|right")
        end
    elseif cmd == "options" or cmd == "config" then
        openOptions()
    elseif cmd == "reset" then
        db.points = CopyTable(DEFAULTS.points)
        layout() say("positions reset.")
    elseif cmd == "test" then
        testMode = not testMode update()
        say(testMode and "test mode ON - both icons forced visible (resets on reload)." or "test mode off.")
    elseif cmd == "status" then
        local mh, mhExp, _, _, oh, ohExp = GetWeaponEnchantInfo()
        say(("class=%s poisonsKnown=%s locked=%s MH tex=%s OH tex=%s"):format(select(2, UnitClass("player")),
            tostring(knowsPoisons()), tostring(db.locked),
            tostring(GetInventoryItemTexture("player", 16)), tostring(GetInventoryItemTexture("player", 17))))
        say(("enchant MH=%s(%s) OH=%s(%s)"):format(tostring(mh), tostring(mhExp), tostring(oh), tostring(ohExp)))
    elseif cmd == "all" then
        db.onlyRogue = not db.onlyRogue applyActive()
        say(db.onlyRogue and "only active on Rogues." or "active on all classes (for testing).")
    else
        say("/mhmmpoison options | unlock | lock | scale <0-200> | link | side <x> | gap <0-10> | popout <side> | rarity | reset | test | status | all")
    end
end
