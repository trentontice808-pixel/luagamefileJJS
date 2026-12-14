-- Reanimation Studio V3
-- Local-only builder. No remotes, purchases, server-side move edits, or replication.

local SN = loadstring(game:HttpGet("https://scriptnow.net/ui/v1.luau"))()
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local moveset = tostring(player:GetAttribute("Moveset") or "Unknown")

for _, name in ipairs({"ReanimationStudioV3_Preview", "ReanimationStudioV3_LocalFX"}) do
    local old = playerGui:FindFirstChild(name) or workspace:FindFirstChild(name)
    if old then old:Destroy() end
end

local animationEntries, animationByLabel = {}, {}
local vfxEntries, vfxByLabel = {}, {}
local meshByLabel, meshOriginals = {}, {}
local selectedAnimationLabel, selectedVFXLabel
local selectedMeshPart
local animationDropdown, vfxDropdown, meshDropdown
local avatarPreview, activeTrack
local selectedCharacterSource
local onStudioClose
local previewCaption, viewport, worldModel, camera
local fxFolder, activeSound
local loopAnimation, animationSpeed = false, 1
local customAnimationId, customSoundId = "", ""
local customSoundVolume, customSoundLoop = 1, false
local fxColor = Color3.fromRGB(255, 145, 75)
local fxSizeScale, fxRateScale = 1, 1
local fxVelocity = Vector3.zero
local meshTint, meshTransparency, meshSizeScale = Color3.new(1, 1, 1), 0, 1
local hideAvatarPreview = false

local function caption(value)
    if previewCaption then previewCaption.Text = tostring(value) end
end

local function getAssetId(value)
    local digits = tostring(value or ""):match("%d+")
    return digits and ("rbxassetid://" .. digits) or nil
end

local function stopAnimation()
    if activeTrack then
        pcall(function() activeTrack:Stop(0.12) end)
        activeTrack = nil
    end
end

----------------------------------------------------------------
-- ViewportFrame is embedded directly in the Animation tab after its tab handle is created.

----------------------------------------------------------------
-- Character clone and camera
----------------------------------------------------------------
local function refreshCamera()
    if not avatarPreview or not avatarPreview.Parent or not camera then return end
    local ok, box, size = pcall(function() return avatarPreview:GetBoundingBox() end)
    if not ok then return end
    local center = box.Position + Vector3.new(0, size.Y * 0.04, 0)
    local distance = math.max(7, math.max(size.X, size.Y, size.Z) * 2.2)
    -- Identity orientation faces the rig toward -Z; the camera is placed on that front side.
    camera.CFrame = CFrame.lookAt(center + Vector3.new(0, size.Y * 0.08, -distance), center)
end

local function applyHidePreview()
    if not avatarPreview then return end
    for _, d in ipairs(avatarPreview:GetDescendants()) do
        if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
            local original = meshOriginals[d]
            d.Transparency = hideAvatarPreview and 1 or (original and original.Transparency or 0)
        end
    end
end

local function rebuildMeshOptions()
    meshByLabel = {}
    local options = {}
    if avatarPreview then
        for _, d in ipairs(avatarPreview:GetDescendants()) do
            if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
                local label = d.Name .. " [" .. (d.Parent and d.Parent.Name or "Character") .. "]"
                local base, i = label, 2
                while meshByLabel[label] do label = base .. " #" .. i; i += 1 end
                meshByLabel[label] = d
                table.insert(options, label)
                meshOriginals[d] = {Color = d.Color, Transparency = d.Transparency, Size = d.Size}
            end
        end
    end
    table.sort(options)
    if meshDropdown then
        if #options == 0 then options = {"No preview meshes"} end
        meshDropdown:Refresh(options, false)
    end
end

local function buildCharacterPreview()
    stopAnimation()
    if avatarPreview then avatarPreview:Destroy(); avatarPreview = nil end
    meshOriginals = {}

    local character = selectedCharacterSource or player.Character
    if not character then caption("Waiting for character..."); return false end
    local oldArchivable = character.Archivable
    character.Archivable = true
    local ok, clone = pcall(function() return character:Clone() end)
    character.Archivable = oldArchivable
    if not ok or not clone then caption("Character clone failed"); return false end

    for _, d in ipairs(clone:GetDescendants()) do
        if d:IsA("LuaSourceContainer") or d:IsA("Tool") then
            d:Destroy()
        elseif d:IsA("BasePart") then
            d.CanCollide, d.CanTouch, d.CanQuery = false, false, false
            d.Massless = true
            d.Anchored = d.Name == "HumanoidRootPart"
        end
    end
    local humanoid = clone:FindFirstChildOfClass("Humanoid")
    if humanoid then
        humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
        if not humanoid:FindFirstChildOfClass("Animator") then Instance.new("Animator", humanoid) end
    end
    clone:PivotTo(CFrame.new())
    clone.Parent = worldModel
    avatarPreview = clone
    rebuildMeshOptions()
    applyHidePreview()
    refreshCamera()
    caption("Local character preview: " .. moveset)
    return true
end

local function playAnimation(entry)
    if not entry or not entry.id then caption("Choose a valid animation first"); return end
    if not avatarPreview or not avatarPreview.Parent then
        if not buildCharacterPreview() then return end
    end
    local humanoid = avatarPreview:FindFirstChildOfClass("Humanoid")
    local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
    if not animator then caption("Preview rig has no Animator"); return end
    stopAnimation()
    local ok, track = pcall(function()
        local anim = Instance.new("Animation")
        anim.AnimationId = entry.id
        local loaded = animator:LoadAnimation(anim)
        loaded.Looped = loopAnimation
        loaded:Play(0.15)
        loaded:AdjustSpeed(animationSpeed)
        return loaded
    end)
    if ok and track then
        activeTrack = track
        caption("Playing preview: " .. tostring(entry.name or "Custom"))
    else
        caption("Animation failed; check ID or asset permission")
        warn("[Reanimation Studio V3] Animation preview failed:", track)
    end
end

----------------------------------------------------------------
-- Asset scans
----------------------------------------------------------------
local initialMoveset = moveset
local function refreshAnimations(targetMoveset)
    if targetMoveset then moveset = targetMoveset end
    animationEntries, animationByLabel = {}, {}
    local root = ReplicatedStorage:FindFirstChild("Animations")

    -- Dedicated local-preview collection for the two flying-related poses
    -- referenced by the user's Super Tze dump. This does not enable flight.
    if moveset == "Flying Animations" then
        local heian = root and root:FindFirstChild("Heian")
        local misc = root and root:FindFirstChild("Misc")
        local miscS = misc and misc:FindFirstChild("S")
        local flyingSources = {
            {object = heian and heian:FindFirstChild("Cleave", true), name = "Flying Forward (Heian Cleave)"},
            {object = miscS and miscS:FindFirstChild("Idle", true), name = "Flying Hover (Misc S Idle)"}
        }
        for _, source in ipairs(flyingSources) do
            local anim = source.object
            if anim and anim:IsA("Animation") and anim.AnimationId ~= "" then
                table.insert(animationEntries, {
                    name = source.name,
                    label = source.name,
                    id = anim.AnimationId
                })
            end
        end
    else
        local folder = root and root:FindFirstChild(moveset)
        if folder then
            for _, d in ipairs(folder:GetDescendants()) do
                if d:IsA("Animation") and d.AnimationId ~= "" then
                    table.insert(animationEntries, {
                        name = d.Name,
                        label = d.Name .. " [" .. d:GetFullName():gsub("^ReplicatedStorage", "") .. "]",
                        id = d.AnimationId
                    })
                end
            end
        end
    end

    -- The uploaded Super Tze dump contains one explicit previewable ID.
    -- This is intentionally shown as one discovered entry, not a full dump.
    if moveset == "Super Tze" then
        table.insert(animationEntries, {
            name = "EMERALDS (one discovered ID)",
            label = "EMERALDS (one discovered ID)",
            id = "rbxassetid://74315407390008"
        })
    end

    table.sort(animationEntries, function(a, b) return a.label:lower() < b.label:lower() end)
    for i, entry in ipairs(animationEntries) do
        local label = entry.label
        if animationByLabel[label] then label = label .. " #" .. i; entry.label = label end
        animationByLabel[label] = entry
    end
end

local function isEffect(obj)
    return obj:IsA("ParticleEmitter") or obj:IsA("Beam") or obj:IsA("Trail")
end

local function containsEffect(node)
    if isEffect(node) then return true end
    for _, d in ipairs(node:GetDescendants()) do if isEffect(d) then return true end end
    return false
end

local function refreshVFX()
    vfxEntries, vfxByLabel = {}, {}
    local root = ReplicatedStorage:FindFirstChild("Utils")
    if not root then return end
    local function scan(node, label, depth)
        if #vfxEntries >= 180 then return end
        local count = #node:GetDescendants()
        if count <= 280 then
            if containsEffect(node) then table.insert(vfxEntries, {object = node, label = label}) end
        elseif depth < 3 then
            for _, child in ipairs(node:GetChildren()) do
                scan(child, label .. " > " .. child.Name, depth + 1)
                if #vfxEntries >= 180 then break end
            end
        end
    end
    for _, category in ipairs(root:GetChildren()) do
        for _, asset in ipairs(category:GetChildren()) do
            scan(asset, category.Name .. " > " .. asset.Name, 1)
            if #vfxEntries >= 180 then break end
        end
        if #vfxEntries >= 180 then break end
    end
    table.sort(vfxEntries, function(a, b) return a.label:lower() < b.label:lower() end)
    for _, entry in ipairs(vfxEntries) do vfxByLabel[entry.label] = entry end
end

refreshAnimations()
refreshVFX()

----------------------------------------------------------------
-- VFX preview
----------------------------------------------------------------
local function clearVFX()
    if fxFolder then fxFolder:Destroy(); fxFolder = nil end
    local old = workspace:FindFirstChild("ReanimationStudioV3_LocalFX")
    if old then old:Destroy() end
end

local function scaleSequence(sequence, scale)
    local points = {}
    for _, point in ipairs(sequence.Keypoints) do
        table.insert(points, NumberSequenceKeypoint.new(point.Time, point.Value * scale, point.Envelope * scale))
    end
    return NumberSequence.new(points)
end

local function spawnVFX(entry)
    if not entry or not entry.object or not entry.object.Parent then caption("Select a VFX asset first"); return end
    clearVFX()
    fxFolder = Instance.new("Folder")
    fxFolder.Name = "ReanimationStudioV3_LocalFX"
    fxFolder.Parent = workspace

    local ok, clone = pcall(function() return entry.object:Clone() end)
    if not ok or not clone then caption("VFX clone failed"); return end
    local character = player.Character
    local rootPart = character and character:FindFirstChild("HumanoidRootPart")
    local origin = rootPart and (rootPart.CFrame * CFrame.new(0, 2, -8)) or CFrame.new(0, 5, 0)

    local holder = clone
    if not clone:IsA("Model") then
        holder = Instance.new("Model")
        clone.Parent = holder
    end
    holder.Parent = fxFolder

    local firstPart
    for _, d in ipairs(holder:GetDescendants()) do
        if d:IsA("BasePart") then firstPart = d; break end
    end
    if not firstPart then
        holder:Destroy()
        clearVFX()
        caption("This VFX group has no 3D parts to preview")
        return
    end

    local offset = origin * firstPart.CFrame:Inverse()
    local velocity = rootPart and rootPart.CFrame:VectorToWorldSpace(fxVelocity) or fxVelocity
    for _, d in ipairs(holder:GetDescendants()) do
        if d:IsA("BasePart") then
            d.CFrame = offset * d.CFrame
            d.CanCollide, d.CanTouch, d.CanQuery = false, false, false
            d.Massless = true
            if velocity.Magnitude > 0 then
                d.Anchored = false
                d.AssemblyLinearVelocity = velocity
            else
                d.Anchored = true
            end
        elseif d:IsA("ParticleEmitter") then
            d.Enabled = true
            d.Rate = math.clamp(d.Rate * fxRateScale, 0, 500)
            d.Speed = NumberRange.new(d.Speed.Min * fxSizeScale, d.Speed.Max * fxSizeScale)
            d.Size = scaleSequence(d.Size, fxSizeScale)
            d.Color = ColorSequence.new(fxColor)
            pcall(function() d:Emit(24) end)
        elseif d:IsA("Beam") or d:IsA("Trail") then
            d.Enabled = true
            d.Color = ColorSequence.new(fxColor)
            if d:IsA("Beam") then
                d.Width0 = d.Width0 * fxSizeScale
                d.Width1 = d.Width1 * fxSizeScale
            else
                d.WidthScale = scaleSequence(d.WidthScale, fxSizeScale)
            end
        end
    end
    caption("Local VFX preview: " .. entry.label)
end

----------------------------------------------------------------
-- Mesh preview only
----------------------------------------------------------------
local function applyMeshEdit()
    if not selectedMeshPart or not selectedMeshPart.Parent then caption("Choose a preview mesh first"); return end
    local original = meshOriginals[selectedMeshPart]
    if not original then return end
    selectedMeshPart.Color = meshTint
    selectedMeshPart.Transparency = meshTransparency
    selectedMeshPart.Size = original.Size * meshSizeScale
    caption("Preview mesh updated: " .. selectedMeshPart.Name)
end

local function resetMeshEdits()
    for part, original in pairs(meshOriginals) do
        if part and part.Parent then
            part.Color = original.Color
            part.Transparency = original.Transparency
            part.Size = original.Size
        end
    end
    meshTint, meshTransparency, meshSizeScale = Color3.new(1, 1, 1), 0, 1
    hideAvatarPreview = false
    applyHidePreview()
    caption("Preview mesh edits reset")
end

----------------------------------------------------------------
-- Local sound preview only
----------------------------------------------------------------
local function stopSound()
    if activeSound then
        pcall(function() activeSound:Stop() end)
        activeSound:Destroy()
        activeSound = nil
    end
end

local function playSound()
    local id = getAssetId(customSoundId)
    if not id then caption("Enter a numeric audio asset ID"); return end
    stopSound()
    local sound = Instance.new("Sound")
    sound.Name = "ReanimationStudioV3_AudioPreview"
    sound.SoundId = id
    sound.Volume = math.clamp(customSoundVolume, 0, 1)
    sound.Looped = customSoundLoop
    sound.Parent = SoundService
    activeSound = sound
    sound:Play()
    caption("Playing local sound preview; not connected to a move")
end

----------------------------------------------------------------
-- UI controls
----------------------------------------------------------------
local Window = SN:CreateWindow({
    Title = "Reanimation Studio V3",
    Subtitle = "Local Skill Builder  •  " .. moveset,
    ToggleKey = Enum.KeyCode.RightShift,
    Size = UDim2.fromOffset(500, 590),
    Theme = "Midnight",
    ConfigFolder = "ReanimationStudioV3",
    AutoSave = true,
    OnClose = function()
        stopAnimation()
        clearVFX()
        stopSound()
        if onStudioClose then onStudioClose() end
    end
})

local HomeTab = Window:CreateTab({Name = "Home", Icon = "home"})
local AnimTab = Window:CreateTab({Name = "Animations", Icon = "activity"})
local VFXTab = Window:CreateTab({Name = "VFX Lab", Icon = "flame"})
local CharacterTab = Window:CreateTab({Name = "Characters", Icon = "users"})
local MeshTab = Window:CreateTab({Name = "Meshes", Icon = "layers"})
local AudioTab = Window:CreateTab({Name = "Audio", Icon = "music"})
local MoveTab = Window:CreateTab({Name = "Movement", Icon = "move"})

local homeStatus = HomeTab:CreateLabel("Status: starting")
HomeTab:CreateParagraph({
    Title = "Studio V3",
    Content = "Animation, character, VFX, mesh and audio prototyping. Added VFX and sounds are local. Animation replacements use the character Animator; server hitboxes, cooldowns and move logic are not changed."
})
HomeTab:CreateButton({Name = "Rebuild Character Preview", Callback = function()
    buildCharacterPreview()
    homeStatus:SetText("Character preview refreshed")
end})
HomeTab:CreateButton({Name = "Open Animation Preview", Callback = function()
    Window:SelectTab(AnimTab)
end})
HomeTab:CreateButton({Name = "Refresh Asset Lists", Callback = function()
    refreshAnimations()
    refreshVFX()
    if animationDropdown then
        local options = {}
        for _, entry in ipairs(animationEntries) do table.insert(options, entry.label) end
        if #options == 0 then options = {"No animations found"} end
        animationDropdown:Refresh(options, false)
        selectedAnimationLabel = options[1]
    end
    if vfxDropdown then
        local options = {}
        for _, entry in ipairs(vfxEntries) do table.insert(options, entry.label) end
        if #options == 0 then options = {"No VFX found"} end
        vfxDropdown:Refresh(options, false)
        selectedVFXLabel = options[1]
    end
    homeStatus:SetText(#animationEntries .. " animations, " .. #vfxEntries .. " VFX groups found")
end})
HomeTab:CreateLabel("Moveset: " .. moveset)
HomeTab:CreateLabel("RightShift toggles the control window")

----------------------------------------------------------------
-- Animation tab
----------------------------------------------------------------
-- Embedded dummy viewport: this is a child of the Animation tab content page.
local animationPage = AnimTab._page
if typeof(animationPage) == "Instance" then
    viewport = Instance.new("ViewportFrame")
    viewport.Name = "SkillBuilderDummyViewport"
    viewport.Size = UDim2.new(1, -18, 0, 220)
    viewport.BackgroundColor3 = Color3.fromRGB(8, 11, 19)
    viewport.Ambient = Color3.fromRGB(155, 155, 170)
    viewport.LightColor = Color3.fromRGB(255, 255, 255)
    viewport.LightDirection = Vector3.new(-0.35, -0.65, -0.7)
    viewport.LayoutOrder = -100
    viewport.Parent = animationPage
    local vc = Instance.new("UICorner")
    vc.CornerRadius = UDim.new(0, 10)
    vc.Parent = viewport
    local vs = Instance.new("UIStroke")
    vs.Color = Color3.fromRGB(75, 87, 122)
    vs.Transparency = 0.25
    vs.Parent = viewport
    worldModel = Instance.new("WorldModel")
    worldModel.Parent = viewport
    camera = Instance.new("Camera")
    camera.FieldOfView = 38
    camera.Parent = viewport
    viewport.CurrentCamera = camera

    previewCaption = Instance.new("TextLabel")
    previewCaption.Name = "DummyPreviewStatus"
    previewCaption.BackgroundTransparency = 1
    previewCaption.Size = UDim2.new(1, -18, 0, 18)
    previewCaption.Font = Enum.Font.Gotham
    previewCaption.Text = "Loading front-facing character preview..."
    previewCaption.TextColor3 = Color3.fromRGB(160, 175, 210)
    previewCaption.TextSize = 10
    previewCaption.TextXAlignment = Enum.TextXAlignment.Left
    previewCaption.LayoutOrder = -99
    previewCaption.Parent = animationPage
else
    warn("[Reanimation Studio V3] Animation tab content page unavailable; viewport was not created.")
end

local animOptions = {}
for _, entry in ipairs(animationEntries) do table.insert(animOptions, entry.label) end
if #animOptions == 0 then animOptions = {"No animations found"} end
selectedAnimationLabel = animOptions[1]

-- Touch- and mouse-wheel-friendly animation browser, embedded in the Animation tab.
local browserFrame = Instance.new("Frame")
browserFrame.Name = "CharacterAnimationBrowser"
browserFrame.Size = UDim2.new(1, -18, 0, 210)
browserFrame.BackgroundColor3 = Color3.fromRGB(12, 16, 27)
browserFrame.BorderSizePixel = 0
browserFrame.LayoutOrder = -98
browserFrame.Parent = animationPage
local browserCorner = Instance.new("UICorner")
browserCorner.CornerRadius = UDim.new(0, 9)
browserCorner.Parent = browserFrame
local browserStroke = Instance.new("UIStroke")
browserStroke.Color = Color3.fromRGB(65, 78, 112)
browserStroke.Transparency = 0.25
browserStroke.Parent = browserFrame

local browserScroll = Instance.new("ScrollingFrame")
browserScroll.Name = "AnimationBrowserScroll"
browserScroll.BackgroundTransparency = 1
browserScroll.BorderSizePixel = 0
browserScroll.Position = UDim2.fromOffset(6, 6)
browserScroll.Size = UDim2.new(1, -12, 1, -12)
browserScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
browserScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
browserScroll.ScrollingDirection = Enum.ScrollingDirection.Y
browserScroll.ScrollBarThickness = 6
browserScroll.Active = true
browserScroll.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
browserScroll.Parent = browserFrame

local browserLayout = Instance.new("UIListLayout")
browserLayout.Padding = UDim.new(0, 5)
browserLayout.SortOrder = Enum.SortOrder.LayoutOrder
browserLayout.Parent = browserScroll

local function browserLabel(textValue, order)
    local label = Instance.new("TextLabel")
    label.BackgroundTransparency = 1
    label.Size = UDim2.new(1, -4, 0, 22)
    label.Font = Enum.Font.GothamBold
    label.Text = textValue
    label.TextColor3 = Color3.fromRGB(190, 205, 235)
    label.TextSize = 12
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.LayoutOrder = order
    label.Parent = browserScroll
    return label
end

local function browserButton(textValue, order, callback, selected)
    local button = Instance.new("TextButton")
    button.AutoButtonColor = true
    button.Size = UDim2.new(1, -4, 0, 30)
    button.BackgroundColor3 = selected and Color3.fromRGB(45, 75, 125) or Color3.fromRGB(25, 33, 50)
    button.BorderSizePixel = 0
    button.Font = Enum.Font.Gotham
    button.Text = textValue
    button.TextColor3 = Color3.fromRGB(235, 240, 250)
    button.TextSize = 11
    button.TextXAlignment = Enum.TextXAlignment.Left
    button.TextTruncate = Enum.TextTruncate.AtEnd
    button.LayoutOrder = order
    button.Parent = browserScroll
    local pad = Instance.new("UIPadding")
    pad.PaddingLeft = UDim.new(0, 9)
    pad.PaddingRight = UDim.new(0, 6)
    pad.Parent = button
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 6)
    corner.Parent = button
    button.Activated:Connect(callback)
    return button
end

local function rebuildAnimationBrowser()
    for _, child in ipairs(browserScroll:GetChildren()) do
        if child:IsA("GuiObject") and child ~= browserLayout then child:Destroy() end
    end

    browserLabel("CHARACTER ANIMATION SET", 1)
    local characterChoices = {
        {label = "Current Moveset (" .. tostring(initialMoveset) .. ")", value = initialMoveset},
        {label = "Goku", value = "Goku"},
        {label = "Heian Sukuna", value = "Heian"},
        {label = "Super Tze (1 discovered ID)", value = "Super Tze"},
        {label = "Flying Animations (2 preview poses)", value = "Flying Animations"}
    }
    for index, choice in ipairs(characterChoices) do
        browserButton(choice.label, 10 + index, function()
            refreshAnimations(choice.value)
            selectedAnimationLabel = animationEntries[1] and animationEntries[1].label or nil
            if animationDropdown then
                local options = {}
                for _, entry in ipairs(animationEntries) do table.insert(options, entry.label) end
                if #options == 0 then options = {"No animations found"} end
                pcall(function() animationDropdown:Refresh(options, false) end)
            end
            rebuildAnimationBrowser()
            caption("Animation set: " .. choice.label .. " — local viewport preview only")
        end, moveset == choice.value)
    end

    browserLabel("SCROLL TO SELECT AN ANIMATION", 20)
    if #animationEntries == 0 then
        browserLabel("No animations found in this set.", 21)
    else
        for index, entry in ipairs(animationEntries) do
            browserButton(entry.name, 21 + index, function()
                selectedAnimationLabel = entry.label
                caption("Selected: " .. entry.name .. " — press Play Selected Animation")
                rebuildAnimationBrowser()
            end, selectedAnimationLabel == entry.label)
        end
    end
end

rebuildAnimationBrowser()

animationDropdown = AnimTab:CreateDropdown({
    Name = "Moveset Animation", Options = animOptions, Default = animOptions[1],
    Multi = false, Flag = "RSV3_Animation",
    Callback = function(value)
        selectedAnimationLabel = value
        if browserScroll then rebuildAnimationBrowser() end
    end
})
AnimTab:CreateToggle({Name = "Loop Preview", Default = false, Flag = "RSV3_Loop", Callback = function(on)
    loopAnimation = on
    if activeTrack then activeTrack.Looped = on end
end})
AnimTab:CreateSlider({Name = "Animation Speed", Min = 0.1, Max = 3, Default = 1, Step = 0.1, Suffix = "x",
    Flag = "RSV3_AnimSpeed", Callback = function(value)
        animationSpeed = value
        if activeTrack then activeTrack:AdjustSpeed(value) end
    end
})
AnimTab:CreateButton({Name = "Play Selected Animation", Callback = function()
    playAnimation(animationByLabel[selectedAnimationLabel])
end})
AnimTab:CreateButton({Name = "Copy Selected Animation ID", Callback = function()
    local entry = animationByLabel[selectedAnimationLabel]
    if not entry or not entry.id then
        caption("Choose a valid animation first")
        return
    end

    local digits = tostring(entry.id):match("%d+")
    if not digits then
        caption("Selected animation has no valid asset ID")
        return
    end

    local copied = false
    if typeof(setclipboard) == "function" then
        copied = pcall(setclipboard, digits)
    elseif typeof(toclipboard) == "function" then
        copied = pcall(toclipboard, digits)
    end

    if copied then
        caption("Copied animation ID: " .. digits)
    else
        caption("Clipboard unavailable — animation ID: " .. digits)
        print("[Reanimation Studio V3] Animation ID: " .. digits)
    end
end})
AnimTab:CreateInput({Name = "Custom Animation ID", Placeholder = "Numeric Roblox animation ID",
    Default = "", Numeric = false, OnEnterOnly = false, ClearOnSubmit = false,
    Flag = "RSV3_CustomAnimation", Callback = function(value) customAnimationId = value end
})
AnimTab:CreateButton({Name = "Preview Custom Animation", Callback = function()
    local id = getAssetId(customAnimationId)
    if not id then caption("Enter a valid animation ID first"); return end
    playAnimation({id = id, name = "Custom Animation"})
end})
AnimTab:CreateButton({Name = "Stop Animation", Callback = function()
    stopAnimation()
    caption("Animation stopped")
end})
AnimTab:CreateLabel("Animations run on the 3D preview clone only.")

----------------------------------------------------------------
-- VFX tab
----------------------------------------------------------------
local vfxOptions = {}
for _, entry in ipairs(vfxEntries) do table.insert(vfxOptions, entry.label) end
if #vfxOptions == 0 then vfxOptions = {"No VFX found"} end
selectedVFXLabel = vfxOptions[1]

vfxDropdown = VFXTab:CreateDropdown({
    Name = "VFX Asset", Options = vfxOptions, Default = vfxOptions[1],
    Multi = false, Flag = "RSV3_VFX",
    Callback = function(value) selectedVFXLabel = value end
})
VFXTab:CreateColorPicker({Name = "VFX Preview Color", Default = fxColor, Flag = "RSV3_VFXColor",
    Callback = function(color) fxColor = color end
})
VFXTab:CreateSlider({Name = "Effect Size Scale", Min = 0.25, Max = 3, Default = 1, Step = 0.25, Suffix = "x",
    Flag = "RSV3_VFXSize", Callback = function(value) fxSizeScale = value end
})
VFXTab:CreateSlider({Name = "Particle Rate Scale", Min = 0.25, Max = 3, Default = 1, Step = 0.25, Suffix = "x",
    Flag = "RSV3_VFXRate", Callback = function(value) fxRateScale = value end
})
VFXTab:CreateButton({Name = "Spawn Selected VFX Preview", Callback = function()
    spawnVFX(vfxByLabel[selectedVFXLabel])
end})
VFXTab:CreateButton({Name = "Clear VFX Preview", Callback = function()
    clearVFX()
    caption("VFX preview cleared")
end})
VFXTab:CreateLabel("These settings affect the spawned local preview, not live move effects.")

----------------------------------------------------------------
-- Mesh tab
----------------------------------------------------------------
meshDropdown = MeshTab:CreateDropdown({Name = "Preview Mesh / Body Part",
    Options = {"No preview meshes"}, Default = "No preview meshes", Multi = false,
    Flag = "RSV3_Mesh", Callback = function(value)
        selectedMeshPart = meshByLabel[value]
        if selectedMeshPart then caption("Selected preview mesh: " .. selectedMeshPart.Name) end
    end
})
MeshTab:CreateColorPicker({Name = "Mesh Tint", Default = meshTint, Flag = "RSV3_MeshTint",
    Callback = function(color) meshTint = color; applyMeshEdit() end
})
MeshTab:CreateSlider({Name = "Mesh Transparency", Min = 0, Max = 1, Default = 0, Step = 0.05,
    Flag = "RSV3_MeshTransparency", Callback = function(value) meshTransparency = value; applyMeshEdit() end
})
MeshTab:CreateSlider({Name = "Mesh Size Scale", Min = 0.25, Max = 2, Default = 1, Step = 0.05, Suffix = "x",
    Flag = "RSV3_MeshScale", Callback = function(value) meshSizeScale = value; applyMeshEdit() end
})
MeshTab:CreateToggle({Name = "Hide Avatar Body in Preview", Default = false, Flag = "RSV3_HideBody",
    Callback = function(on) hideAvatarPreview = on; applyHidePreview() end
})
MeshTab:CreateButton({Name = "Refresh Mesh List", Callback = function()
    rebuildMeshOptions()
    caption("Preview mesh list refreshed")
end})
MeshTab:CreateButton({Name = "Reset Mesh Edits", Callback = resetMeshEdits})
MeshTab:CreateLabel("Mesh changes apply to the 3D preview clone only.")

----------------------------------------------------------------
-- Audio tab
----------------------------------------------------------------
AudioTab:CreateInput({Name = "Custom Sound ID", Placeholder = "Numeric Roblox audio ID",
    Default = "", Numeric = false, OnEnterOnly = false, ClearOnSubmit = false,
    Flag = "RSV3_SoundId", Callback = function(value) customSoundId = value end
})
AudioTab:CreateSlider({Name = "Preview Volume", Min = 0, Max = 1, Default = 1, Step = 0.05,
    Flag = "RSV3_SoundVolume", Callback = function(value)
        customSoundVolume = value
        if activeSound then activeSound.Volume = value end
    end
})
AudioTab:CreateToggle({Name = "Loop Sound Preview", Default = false, Flag = "RSV3_SoundLoop",
    Callback = function(on)
        customSoundLoop = on
        if activeSound then activeSound.Looped = on end
    end
})
AudioTab:CreateButton({Name = "Play Sound Preview", Callback = playSound})
AudioTab:CreateButton({Name = "Stop Sound", Callback = function()
    stopSound()
    caption("Sound stopped")
end})
AudioTab:CreateLabel("Sound IDs are previewed locally, not attached to move activations.")

----------------------------------------------------------------
-- Movement tab: VFX velocity only
----------------------------------------------------------------
MoveTab:CreateSlider({Name = "Velocity X", Min = -100, Max = 100, Default = 0, Step = 5, Suffix = " studs/s",
    Flag = "RSV3_VelocityX", Callback = function(value)
        fxVelocity = Vector3.new(value, fxVelocity.Y, fxVelocity.Z)
    end
})
MoveTab:CreateSlider({Name = "Velocity Y", Min = -100, Max = 100, Default = 0, Step = 5, Suffix = " studs/s",
    Flag = "RSV3_VelocityY", Callback = function(value)
        fxVelocity = Vector3.new(fxVelocity.X, value, fxVelocity.Z)
    end
})
MoveTab:CreateSlider({Name = "Velocity Z", Min = -100, Max = 100, Default = 0, Step = 5, Suffix = " studs/s",
    Flag = "RSV3_VelocityZ", Callback = function(value)
        fxVelocity = Vector3.new(fxVelocity.X, fxVelocity.Y, value)
    end
})
MoveTab:CreateButton({Name = "Reset VFX Velocity", Callback = function()
    fxVelocity = Vector3.zero
    caption("VFX velocity reset")
end})
MoveTab:CreateLabel("Velocity is relative to character facing. Negative Z moves forward. This moves preview VFX only.")

----------------------------------------------------------------
-- Move Editor, character browser, saved profiles, and Ultimate audio.
do
    local HttpService = game:GetService("HttpService")
    local CharacterTab = Window:CreateTab({Name = "Characters", Icon = "users"})
    local MoveEditorTab = Window:CreateTab({Name = "Move Editor", Icon = "wrench"})
    local UltimateTab = Window:CreateTab({Name = "Ultimate Audio", Icon = "music"})

    local configs, animationToMove = {}, {}
    local moveRecords, labelToName = {}, {}
    local selectedMoveName
    local moveDropdown, replacementInput, effectDropdown, soundInput, enabledToggle, moveStatus, moveDataInput
    local animatorConnection, ultimateConnection, characterConnection
    local activeCharacter
    local replacementTracks = {}
    local captureName, captureUntil, captureToken
    local ultimateMusicId, ultimatePopId = "", ""
    local ultimateMusic, ultimateVolume, moveSoundVolume = nil, 0.7, 0.8
    local saveQueued = false
    local characterCandidates = {}
    local characterDropdown, characterStatus

    local function idKey(value)
        return tostring(value or ""):match("%d+") or tostring(value or "")
    end
    local function cleanName(value)
        return tostring(value or ""):lower():gsub("[^%w]", "")
    end
    local function moveConfig(name)
        if not configs[name] then
            configs[name] = {ids = {}, replacement = "", vfx = "None", sound = "", enabled = true}
        end
        return configs[name]
    end
    local function setMoveStatus(value)
        if moveStatus then moveStatus:SetText(tostring(value)) end
    end

    local function restoreData(raw)
        if type(raw) ~= "string" or raw == "" then return end
        local ok, decoded = pcall(function() return HttpService:JSONDecode(raw) end)
        if not ok or type(decoded) ~= "table" then
            setMoveStatus("Saved move data could not be read.")
            return
        end
        configs = decoded
        animationToMove = {}
        for moveName, cfg in pairs(configs) do
            if type(cfg) == "table" and type(cfg.ids) == "table" then
                for id, enabled in pairs(cfg.ids) do
                    if enabled then animationToMove[tostring(id)] = tostring(moveName) end
                end
            end
        end
        if selectedMoveName then
            local cfg = moveConfig(selectedMoveName)
            if replacementInput then replacementInput:Set(cfg.replacement or "", true) end
            if effectDropdown then effectDropdown:Set(cfg.vfx or "None", true) end
            if soundInput then soundInput:Set(cfg.sound or "", true) end
            if enabledToggle then enabledToggle:Set(cfg.enabled ~= false, true) end
        end
        setMoveStatus("Saved move settings loaded.")
    end

    local function saveMoveData()
        if not moveDataInput then return end
        local ok, encoded = pcall(function() return HttpService:JSONEncode(configs) end)
        if ok then
            moveDataInput:Set(encoded, true)
            local saved, err = Window:SaveConfig()
            if not saved then setMoveStatus("Save failed: " .. tostring(err)) end
        end
    end
    local function queueSave()
        if saveQueued then return end
        saveQueued = true
        task.delay(0.4, function()
            saveQueued = false
            saveMoveData()
        end)
    end

    local function stopUltimateMusic()
        if ultimateMusic then
            local old = ultimateMusic
            ultimateMusic = nil
            pcall(function() old:Stop(); old:Destroy() end)
        end
    end
    local function playOneShot(value, name, volume, parent)
        local id = getAssetId(value)
        if not id then return end
        local sound = Instance.new("Sound")
        sound.Name, sound.SoundId = name, id
        sound.Volume = math.clamp(volume or 1, 0, 1)
        sound.Parent = parent or SoundService
        sound.Ended:Connect(function() if sound.Parent then sound:Destroy() end end)
        sound:Play()
        task.delay(30, function() if sound.Parent then sound:Destroy() end end)
    end
    local function startUltimateMusic()
        local id = getAssetId(ultimateMusicId)
        if not id then caption("Enter a Roblox audio asset ID for Ultimate music."); return end
        if ultimateMusic and ultimateMusic.Parent and ultimateMusic.SoundId == id then
            ultimateMusic.Volume = ultimateVolume
            return
        end
        stopUltimateMusic()
        local sound = Instance.new("Sound")
        sound.Name, sound.SoundId = "RSV3_UltimateMusic", id
        sound.Looped, sound.Volume = true, math.clamp(ultimateVolume, 0, 1)
        sound.Parent = SoundService
        ultimateMusic = sound
        sound:Play()
    end
    local function updateUltimate(character, playPop)
        if not character or not character.Parent then stopUltimateMusic(); return end
        if character:GetAttribute("InUlt") == true then
            if playPop then playOneShot(ultimatePopId, "RSV3_UltimatePop", ultimateVolume) end
            startUltimateMusic()
        else
            stopUltimateMusic()
        end
    end

    local function refreshMoves()
        moveRecords, labelToName = {}, {}
        local folder = player.Character and player.Character:FindFirstChild("Moveset")
        local function scan(container, prefix)
            if not container then return end
            for _, item in ipairs(container:GetChildren()) do
                local full = prefix ~= "" and (prefix .. " / " .. item.Name) or item.Name
                if item:IsA("Folder") then
                    scan(item, full)
                elseif item:GetAttribute("Key") ~= nil or item:GetAttribute("Service") ~= nil or item:IsA("ValueBase") then
                    table.insert(moveRecords, {
                        name = item.Name,
                        full = full,
                        key = tonumber(item:GetAttribute("Key")) or 99
                    })
                end
            end
        end
        scan(folder, "")
        table.sort(moveRecords, function(a,b)
            if a.key ~= b.key then return a.key < b.key end
            return a.full < b.full
        end)
        local options = {}
        for _, move in ipairs(moveRecords) do
            local label = (move.key < 99 and ("Key " .. move.key .. " • ") or "") .. move.full
            labelToName[label] = move.full
            table.insert(options, label)
            moveConfig(move.full)
        end
        if #options == 0 then options = {"No moves found"} end
        if moveDropdown then moveDropdown:Refresh(options, false) end
        local found = false
        for _, move in ipairs(moveRecords) do if move.full == selectedMoveName then found = true end end
        if not found then selectedMoveName = moveRecords[1] and moveRecords[1].full or nil end
    end

    local function showSelectedMove()
        if not selectedMoveName then setMoveStatus("No moves found."); return end
        local cfg = moveConfig(selectedMoveName)
        if replacementInput then replacementInput:Set(cfg.replacement or "", true) end
        if effectDropdown then effectDropdown:Set(cfg.vfx or "None", true) end
        if soundInput then soundInput:Set(cfg.sound or "", true) end
        if enabledToggle then enabledToggle:Set(cfg.enabled ~= false, true) end
        local n = 0
        for _ in pairs(cfg.ids) do n += 1 end
        setMoveStatus(selectedMoveName .. " • " .. n .. " animation link(s)")
    end

    local function autoLinkNames()
        for _, move in ipairs(moveRecords) do
            local simple = move.name
            for _, anim in ipairs(animationEntries) do
                if cleanName(anim.name) == cleanName(simple) then
                    local id = idKey(anim.id)
                    moveConfig(move.full).ids[id] = true
                    animationToMove[id] = move.full
                end
            end
        end
    end

    local function armCapture()
        if not selectedMoveName then setMoveStatus("Select a move first."); return end
        captureName = selectedMoveName
        captureUntil = os.clock() + 10
        captureToken = (captureToken or 0) + 1
        local token = captureToken
        setMoveStatus("CAPTURE ARMED: use " .. captureName .. " within 10 seconds.")
        task.delay(10, function()
            if captureToken == token and captureName then
                captureName, captureUntil = nil, nil
                setMoveStatus("Capture window ended; captured IDs were kept.")
            end
        end)
    end

    local effectToken = 0
    local function playMoveEffects(moveName, cfg, character)
        if cfg.vfx and cfg.vfx ~= "None" then
            local vfx = vfxByLabel[cfg.vfx]
            if vfx then
                local ok, err = pcall(function() spawnVFX(vfx) end)
                if ok then
                    effectToken += 1
                    local token = effectToken
                    task.delay(3, function() if token == effectToken then clearVFX() end end)
                else
                    warn("[Reanimation Studio V3] VFX error: " .. tostring(err))
                end
            end
        end
        if cfg.sound and cfg.sound ~= "" then
            local root = character and character:FindFirstChild("HumanoidRootPart")
            playOneShot(cfg.sound, "RSV3_MoveSound", moveSoundVolume, root)
        end
    end

    local function applyReplacement(animator, original, moveName, replacementId)
        local id = getAssetId(replacementId)
        if not id or not animator or not original then return end
        if idKey(id) == idKey(original.Animation and original.Animation.AnimationId) then return end
        local animation = Instance.new("Animation")
        animation.AnimationId = id
        local ok, track = pcall(function() return animator:LoadAnimation(animation) end)
        if not ok or not track then
            animation:Destroy()
            caption("Replacement animation failed to load: " .. moveName)
            return
        end
        pcall(function() track.Priority = original.Priority end)
        pcall(function() track.Looped = original.Looped end)
        replacementTracks[track] = true
        track.Stopped:Connect(function()
            replacementTracks[track] = nil
            animation:Destroy()
        end)
        local speed = 1
        pcall(function() speed = original.Speed end)
        track:Play(0.08)
        track:AdjustSpeed(speed)
        original:Stop(0.08)
    end

    local function onAnimation(character, animator, track)
        if replacementTracks[track] then return end
        local animation = track and track.Animation
        if not animation or animation.AnimationId == "" then return end
        local id = idKey(animation.AnimationId)
        if captureName and captureUntil and os.clock() <= captureUntil then
            local cfg = moveConfig(captureName)
            cfg.ids[id] = true
            animationToMove[id] = captureName
            setMoveStatus("Captured " .. animation.AnimationId .. " for " .. captureName)
            queueSave()
        end
        local moveName = animationToMove[id]
        local cfg = moveName and configs[moveName]
        if not cfg or cfg.enabled == false then return end
        playMoveEffects(moveName, cfg, character)
        -- Live move-animation replacement is intentionally disabled in this local preview build.
        -- Animation IDs can be selected and played only on the isolated viewport dummy.
    end

    local function hookCharacter(character)
        if animatorConnection then animatorConnection:Disconnect(); animatorConnection = nil end
        if ultimateConnection then ultimateConnection:Disconnect(); ultimateConnection = nil end
        activeCharacter = character
        refreshMoves()
        autoLinkNames()
        if moveDropdown then
            for label, name in pairs(labelToName) do
                if name == selectedMoveName then moveDropdown:Set(label, true); break end
            end
            showSelectedMove()
        end
        if character then
            ultimateConnection = character:GetAttributeChangedSignal("InUlt"):Connect(function()
                updateUltimate(character, true)
            end)
            updateUltimate(character, false)
            task.spawn(function()
                local humanoid = character:WaitForChild("Humanoid", 10)
                local animator = humanoid and humanoid:WaitForChild("Animator", 10)
                if animator and character == player.Character then
                    animatorConnection = animator.AnimationPlayed:Connect(function(track)
                        onAnimation(character, animator, track)
                    end)
                end
            end)
        end
    end

    local function isRig(model)
        return model:IsA("Model")
            and model:FindFirstChildOfClass("Humanoid") ~= nil
            and model:FindFirstChild("HumanoidRootPart") ~= nil
    end
    local function refreshCharacterLibrary()
        characterCandidates = {}
        local options = {"My Character"}
        local roots = {workspace:FindFirstChild("Characters"), ReplicatedStorage:FindFirstChild("Utils")}
        for _, root in ipairs(roots) do
            if root then
                for _, item in ipairs(root:GetDescendants()) do
                    if isRig(item) and item ~= player.Character then
                        local label = item.Name .. " [" .. (item.Parent and item.Parent.Name or "Rig") .. "]"
                        local base, i = label, 2
                        while characterCandidates[label] do label = base .. " #" .. i; i += 1 end
                        characterCandidates[label] = item
                        table.insert(options, label)
                    end
                end
            end
        end
        table.sort(options, function(a,b)
            if a == "My Character" then return true end
            if b == "My Character" then return false end
            return a:lower() < b:lower()
        end)
        if characterDropdown then characterDropdown:Refresh(options, false) end
        if characterStatus then characterStatus:SetText((#options - 1) .. " extra character rig(s) found") end
        return options
    end

    -- Move editor
    MoveEditorTab:CreateParagraph({
        Title = "Move Editor",
        Content = "Local preview and cosmetic settings only. Animation selection and playback stay on the isolated viewport dummy; live move-animation replacement is disabled."
    })
    refreshMoves()
    local moveOptions = {}
    for label in pairs(labelToName) do table.insert(moveOptions, label) end
    table.sort(moveOptions)
    if #moveOptions == 0 then moveOptions = {"No moves found"} end
    moveDropdown = MoveEditorTab:CreateDropdown({
        Name = "Moves in This Moveset", Options = moveOptions, Default = moveOptions[1],
        Multi = false, Flag = "RSV3_Move",
        Callback = function(value) selectedMoveName = labelToName[value]; showSelectedMove() end
    })
    replacementInput = MoveEditorTab:CreateInput({
        Name = "Replacement Animation ID", Placeholder = "Roblox animation asset ID",
        Default = "", Numeric = false, OnEnterOnly = false, ClearOnSubmit = false,
        Flag = "RSV3_Replacement",
        Callback = function(value)
            if selectedMoveName then moveConfig(selectedMoveName).replacement = value; queueSave() end
        end
    })
    local effectOptions = {"None"}
    for _, entry in ipairs(vfxEntries) do table.insert(effectOptions, entry.label) end
    effectDropdown = MoveEditorTab:CreateDropdown({
        Name = "VFX to Play on Move", Options = effectOptions, Default = "None",
        Multi = false, Flag = "RSV3_MoveVFX",
        Callback = function(value)
            if selectedMoveName then moveConfig(selectedMoveName).vfx = value; queueSave() end
        end
    })
    soundInput = MoveEditorTab:CreateInput({
        Name = "Sound ID for This Move", Placeholder = "Roblox audio asset ID",
        Default = "", Numeric = false, OnEnterOnly = false, ClearOnSubmit = false,
        Flag = "RSV3_MoveSound",
        Callback = function(value)
            if selectedMoveName then moveConfig(selectedMoveName).sound = value; queueSave() end
        end
    })
    enabledToggle = MoveEditorTab:CreateToggle({
        Name = "Enable Custom Effects for This Move", Default = true, Flag = "RSV3_MoveEnabled",
        Callback = function(on)
            if selectedMoveName then moveConfig(selectedMoveName).enabled = on; queueSave() end
        end
    })
    moveStatus = MoveEditorTab:CreateLabel("Select a move to configure.")
    MoveEditorTab:CreateButton({Name = "Capture Animation from Next Use", Callback = armCapture})
    MoveEditorTab:CreateButton({
        Name = "Clear Captured Animation Links",
        Callback = function()
            if selectedMoveName then
                for id in pairs(moveConfig(selectedMoveName).ids) do animationToMove[id] = nil end
                moveConfig(selectedMoveName).ids = {}
                queueSave()
                setMoveStatus("Cleared animation links for " .. selectedMoveName)
            end
        end
    })
    MoveEditorTab:CreateSlider({
        Name = "Move Sound Volume", Min = 0, Max = 1, Default = moveSoundVolume, Step = 0.05,
        Flag = "RSV3_MoveSoundVolume", Callback = function(value) moveSoundVolume = value end
    })
    MoveEditorTab:CreateLabel("If a move isn't linked automatically: select it, press Capture, then use it once.")
    moveDataInput = MoveEditorTab:CreateInput({
        Name = "Saved Move Data", Placeholder = "Managed automatically", Default = "{}",
        Numeric = false, OnEnterOnly = false, ClearOnSubmit = false,
        Flag = "RSV3_MoveData", Callback = restoreData
    })
    moveDataInput:SetVisible(false)

    -- Character preview selector
    CharacterTab:CreateParagraph({
        Title = "Character / Dummy Preview",
        Content = "Choose your character or an available humanoid rig. The selected rig appears in the embedded viewport on the Animation tab; it does not replace your live character."
    })
    local characterOptions = refreshCharacterLibrary()
    characterDropdown = CharacterTab:CreateDropdown({
        Name = "Preview Character", Options = characterOptions, Default = "My Character",
        Multi = false, Flag = "RSV3_Character",
        Callback = function(value)
            selectedCharacterSource = characterCandidates[value]
            buildCharacterPreview()
            Window:SelectTab(AnimTab)
        end
    })
    characterStatus = CharacterTab:CreateLabel("Character library loaded")
    CharacterTab:CreateButton({
        Name = "Refresh Character Library",
        Callback = function()
            refreshCharacterLibrary()
            characterStatus:SetText("Character library refreshed")
        end
    })
    CharacterTab:CreateButton({
        Name = "Rebuild Preview",
        Callback = function()
            buildCharacterPreview()
            Window:SelectTab(AnimTab)
        end
    })

    -- Ultimate audio
    UltimateTab:CreateParagraph({
        Title = "Ultimate Music",
        Content = "The character's InUlt attribute triggers looping music and an optional pop sound. Use Roblox audio asset IDs; a GitHub MP3 URL cannot be used directly as SoundId."
    })
    UltimateTab:CreateInput({
        Name = "Ultimate Music — Roblox Audio ID", Placeholder = "Numeric ID or rbxassetid://...",
        Default = "", Numeric = false, OnEnterOnly = false, ClearOnSubmit = false,
        Flag = "RSV3_UltMusic",
        Callback = function(value)
            ultimateMusicId = value
            if activeCharacter and activeCharacter:GetAttribute("InUlt") == true then startUltimateMusic() end
        end
    })
    UltimateTab:CreateInput({
        Name = "Ultimate Pop Sound — Roblox Audio ID", Placeholder = "Optional one-shot ID",
        Default = "", Numeric = false, OnEnterOnly = false, ClearOnSubmit = false,
        Flag = "RSV3_UltPop", Callback = function(value) ultimatePopId = value end
    })
    UltimateTab:CreateSlider({
        Name = "Ultimate Audio Volume", Min = 0, Max = 1, Default = ultimateVolume, Step = 0.05,
        Flag = "RSV3_UltVolume",
        Callback = function(value) ultimateVolume = value; if ultimateMusic then ultimateMusic.Volume = value end end
    })
    UltimateTab:CreateButton({Name = "Test Ultimate Music", Callback = startUltimateMusic})
    UltimateTab:CreateButton({Name = "Stop Ultimate Music", Callback = stopUltimateMusic})
    UltimateTab:CreateLabel("Upload MP3 to Roblox audio first, then use the Roblox asset ID.")

    -- Built-in profiles + explicit save button.
    HomeTab:CreateConfigSection("Skill Builder Profiles")
    HomeTab:CreateButton({
        Name = "Save Everything Now",
        Callback = function()
            saveMoveData()
            local ok, err = Window:SaveConfig()
            homeStatus:SetText(ok and "All settings saved to this profile." or ("Save failed: " .. tostring(err)))
        end
    })
    HomeTab:CreateButton({
        Name = "Load Saved Settings",
        Callback = function()
            local ok, err = Window:LoadConfig()
            homeStatus:SetText(ok and "Saved settings loaded." or ("Load failed: " .. tostring(err)))
        end
    })

    hookCharacter(player.Character)
    characterConnection = player.CharacterAdded:Connect(function(character)
        task.wait(0.5)
        hookCharacter(character)
    end)

    onStudioClose = function()
        if animatorConnection then animatorConnection:Disconnect(); animatorConnection = nil end
        if ultimateConnection then ultimateConnection:Disconnect(); ultimateConnection = nil end
        if characterConnection then characterConnection:Disconnect(); characterConnection = nil end
        captureName = nil
        stopUltimateMusic()
        for track in pairs(replacementTracks) do pcall(function() track:Stop(0.05) end) end
        table.clear(replacementTracks)
    end
end
----------------------------------------------------------------
-- Start
----------------------------------------------------------------
buildCharacterPreview()
homeStatus:SetText(#animationEntries .. " animations, " .. #vfxEntries .. " VFX groups found")

player.CharacterAdded:Connect(function()
    task.wait(1)
    if viewport and viewport.Parent then buildCharacterPreview() end
end)

Window:LoadConfig()

-- powered by scriptnow.net