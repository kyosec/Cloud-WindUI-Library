--[[
    LoadingScreen.lua  |  WindUI Modded

    Fully customizable loading screen.
    Usage (after hooking it into Init.lua):

        local Loading = WindUI:Loading({ Title = "Cloud Service" })

    Returns a controller with:
        :SetProgress(value, time?)   value 0..1, optional tween time
        :SetStatus(text)
        :SetTitle(text)
        :SetSubtitle(text)
        :Close()
        :Wait()                      yields until the screen is fully closed
        .Closed                      true after it started closing

    ICON OPTIONS
        ShowIcon      true/false
        IconSource    "Custom" (uses Icon) or "Window" (uses WindowIcon / Window.Icon)
        Icon          icon used when IconSource = "Custom"
        WindowIcon    same value you pass to CreateWindow({ Icon = ... })
        Window        optional: a created window, its .Icon is read when WindowIcon is nil
        IconSize      number (square) or Vector2.new(width, height)
        IconPosition  "Left", "Right", "Center", "TopLeft", "TopRight"
        IconOffset    Vector2 for fine adjustment (pixels)
        IconGap       space between the icon and the texts
        TintIcon      true = paint the icon with Colors.Icon, false = keep original colors
]]

local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local LoadingScreen = {}

-- ===== DEFAULTS (every value can be overridden in the config) =====

local DefaultColors = {
    Overlay = Color3.fromHex("#000000"),     -- full screen dim
    Card = Color3.fromHex("#0c0c0f"),        -- card background
    Outline = Color3.fromHex("#2e2e38"),     -- card border
    Title = Color3.fromHex("#F5F5F7"),
    Subtitle = Color3.fromHex("#8a8a94"),
    Status = Color3.fromHex("#8a8a94"),
    Percent = Color3.fromHex("#F5F5F7"),
    Track = Color3.fromHex("#1c1c22"),       -- bar background
    BarStart = Color3.fromHex("#7a7a85"),    -- bar gradient start
    BarEnd = Color3.fromHex("#FFFFFF"),      -- bar gradient end
    Spinner = Color3.fromHex("#FFFFFF"),
    Icon = Color3.fromHex("#FFFFFF"),
}

local Defaults = {
    Name = "WindLoadingScreen",
    DisplayOrder = 999,

    -- Text
    Title = "Cloud Service",
    Subtitle = "Loading...",
    Status = "Starting...",
    TitleFont = "GothamBold",
    TextFont = "Gotham",
    PercentFont = "GothamMedium",
    TitleSize = 18,
    SubtitleSize = 13,
    StatusSize = 13,

    -- Icon
    ShowIcon = true,
    IconSource = "Custom",    -- "Custom" or "Window"
    Icon = nil,               -- used when IconSource = "Custom"
    WindowIcon = nil,         -- used when IconSource = "Window"
    Window = nil,             -- optional window object (reads .Icon)
    IconSize = 36,            -- number or Vector2
    IconPosition = "Left",    -- Left, Right, Center, TopLeft, TopRight
    IconOffset = Vector2.new(0, 0),
    IconGap = 14,
    IconCorner = 8,
    TintIcon = true,

    -- Spinner (ring around the icon, or alone when there is no icon)
    ShowSpinner = true,
    SpinnerThickness = 3,
    SpinnerSpeed = 360,       -- degrees per second

    -- Visibility toggles
    ShowStatus = true,
    ShowPercent = true,
    ShowProgressBar = true,

    -- Card
    Width = 340,
    Height = nil,             -- nil = automatic height, or a number
    Padding = 24,
    ContentGap = 20,          -- space between the header and the progress area
    CornerRadius = 16,
    OutlineThickness = 1,
    Position = UDim2.fromScale(0.5, 0.5),
    AnchorPoint = Vector2.new(0.5, 0.5),

    -- Progress bar
    BarHeight = 6,
    BarCorner = 999,

    -- Background
    OverlayTransparency = 0.35,
    Blur = 0,                 -- 0 = off, otherwise BlurEffect size (ex: 16)

    -- Animation
    FadeInTime = 0.35,
    FadeOutTime = 0.4,
    StartScale = 0.92,
    EasingStyle = "Quad",     -- any Enum.EasingStyle name
    BarEasingStyle = "Quad",
    FinishDelay = 0.25,

    -- Sounds (asset ids, nil = silent)
    OpenSound = nil,
    CloseSound = nil,
    SoundVolume = 0.5,

    -- Behavior
    UseWindTheme = false,     -- true = take colors from the current WindUI theme
    AutoClose = true,         -- closes by itself after the last step
    Async = false,            -- true = Show returns immediately while steps run
    Steps = {                 -- set to false for manual control (SetProgress/SetStatus)
        { Text = "Loading modules...", Target = 0.35, Time = 0.6 },
        { Text = "Building interface...", Target = 0.7, Time = 0.7 },
        { Text = "Applying theme...", Target = 0.9, Time = 0.5 },
        { Text = "Done!", Target = 1, Time = 0.3 },
    },

    -- Callbacks
    OnStep = nil,             -- function(step, index)
    OnComplete = nil,         -- function()
    OnClose = nil,            -- function()
}

-- ===== HELPERS =====

local function getGuiParent()
    if gethui then
        local ok, ui = pcall(gethui)
        if ok and ui then return ui end
    end
    return Players.LocalPlayer:WaitForChild("PlayerGui")
end

local function getEnum(enumType, name, fallback)
    local ok, item = pcall(function()
        return enumType[name]
    end)
    if ok and item then return item end
    return fallback
end

-- Reads colors from the current WindUI theme (ignores anything that is not a Color3)
local function getThemeColors(windui)
    local out = {}
    local ok, theme = pcall(function()
        return windui:GetThemes()[windui:GetCurrentTheme()]
    end)
    if not ok or type(theme) ~= "table" then return out end

    local map = {
        Overlay = theme.Background,
        Card = theme.Accent,
        Outline = theme.Outline,
        Title = theme.Text,
        Percent = theme.Text,
        Subtitle = theme.Placeholder,
        Status = theme.Placeholder,
        Track = theme.Button,
        Spinner = theme.Icon,
        Icon = theme.Icon,
        BarEnd = theme.Icon,
    }
    for key, value in pairs(map) do
        if typeof(value) == "Color3" then
            out[key] = value
        end
    end
    return out
end

-- Turns an icon value into { Image, RectSize, RectPosition }
-- Accepts: number id, "rbxassetid://...", "rbxthumb://...", http links, or an icon name
-- (icon names are resolved with the WindUI icon system, best effort)
local function resolveIcon(value, windui)
    if value == nil or value == "" then return nil end

    if type(value) == "number" then
        return { Image = "rbxassetid://" .. value }
    end

    value = tostring(value)

    if value:match("^%d+$") then
        return { Image = "rbxassetid://" .. value }
    end
    if value:match("^rbx") or value:match("^https?://") then
        return { Image = value }
    end

    if windui then
        local ok, result = pcall(function()
            return windui.Creator.Icon(value)
        end)
        if ok then
            if type(result) == "string" then
                return { Image = result }
            elseif type(result) == "table" then
                local image = result.Image or result[1]
                local rect = type(result[2]) == "table" and result[2] or result
                if type(image) == "string" then
                    return {
                        Image = image,
                        RectSize = rect.ImageRectSize,
                        RectPosition = rect.ImageRectPosition,
                    }
                end
            end
        end
    end

    return nil
end

local function playSound(id, volume)
    if not id then return end
    local sound = Instance.new("Sound")
    sound.SoundId = type(id) == "number" and ("rbxassetid://" .. id) or tostring(id)
    sound.Volume = volume
    sound.Parent = SoundService
    sound:Play()
    Debris:AddItem(sound, 5)
end

-- ===== MAIN =====

function LoadingScreen.Show(config, windui)
    config = config or {}

    -- Merge config over defaults
    local cfg = {}
    for key, value in pairs(Defaults) do cfg[key] = value end
    for key, value in pairs(config) do cfg[key] = value end

    -- Merge colors: defaults < WindUI theme < config.Colors
    local colors = {}
    for key, value in pairs(DefaultColors) do colors[key] = value end
    if cfg.UseWindTheme and windui then
        for key, value in pairs(getThemeColors(windui)) do colors[key] = value end
    end
    if type(config.Colors) == "table" then
        for key, value in pairs(config.Colors) do colors[key] = value end
    end

    local easing = getEnum(Enum.EasingStyle, cfg.EasingStyle, Enum.EasingStyle.Quad)
    local barEasing = getEnum(Enum.EasingStyle, cfg.BarEasingStyle, Enum.EasingStyle.Quad)
    local titleFont = getEnum(Enum.Font, cfg.TitleFont, Enum.Font.GothamBold)
    local textFont = getEnum(Enum.Font, cfg.TextFont, Enum.Font.Gotham)
    local percentFont = getEnum(Enum.Font, cfg.PercentFont, Enum.Font.GothamMedium)

    local pad = cfg.Padding

    -- ===== ICON SETUP =====

    local iconValue
    if cfg.ShowIcon then
        if string.lower(tostring(cfg.IconSource)) == "window" then
            iconValue = cfg.WindowIcon
            if iconValue == nil and cfg.Window then
                local ok, windowIcon = pcall(function()
                    return cfg.Window.Icon
                end)
                if ok then iconValue = windowIcon end
            end
            if iconValue == nil then iconValue = cfg.Icon end -- fallback
        else
            iconValue = cfg.Icon
        end
    end

    local icon = resolveIcon(iconValue, windui)

    local leadW, leadH
    if typeof(cfg.IconSize) == "Vector2" then
        leadW, leadH = cfg.IconSize.X, cfg.IconSize.Y
    else
        leadW, leadH = cfg.IconSize, cfg.IconSize
    end

    local hasLead = cfg.ShowSpinner or icon ~= nil

    -- Layout from IconPosition
    local posName = string.lower(tostring(cfg.IconPosition))
    local stacked = false     -- icon above the texts
    local side = "left"       -- horizontal side of the icon: left, center or right

    if posName == "right" then
        side = "right"
    elseif posName == "center" or posName == "middle" or posName == "top" then
        stacked, side = true, "center"
    elseif posName == "topleft" then
        stacked, side = true, "left"
    elseif posName == "topright" then
        stacked, side = true, "right"
    end

    -- ===== CARD SIZE =====

    local titleH = cfg.TitleSize + 4
    local subtitleH = cfg.SubtitleSize + 4
    local blockH = titleH + subtitleH

    local headerH
    if not hasLead then
        headerH = blockH
    elseif stacked then
        headerH = leadH + 10 + blockH
    else
        headerH = math.max(leadH, blockH)
    end

    local bottomRowH = (cfg.ShowStatus or cfg.ShowPercent) and (cfg.StatusSize + 4) or 0
    local barBlockH = cfg.ShowProgressBar and (cfg.BarHeight + 10) or 0
    local cardHeight = cfg.Height or (pad + headerH + cfg.ContentGap + bottomRowH + barBlockH + pad)

    -- Root GUI
    local gui = Instance.new("ScreenGui")
    gui.Name = cfg.Name
    gui.IgnoreGuiInset = true
    gui.ResetOnSpawn = false
    gui.DisplayOrder = cfg.DisplayOrder
    gui.Parent = getGuiParent()

    local overlay = Instance.new("Frame")
    overlay.Size = UDim2.fromScale(1, 1)
    overlay.BackgroundColor3 = colors.Overlay
    overlay.BackgroundTransparency = 1
    overlay.BorderSizePixel = 0
    overlay.Parent = gui

    local blur
    if cfg.Blur > 0 then
        blur = Instance.new("BlurEffect")
        blur.Name = cfg.Name .. "Blur"
        blur.Size = 0
        blur.Parent = Lighting
    end

    -- Card
    local card = Instance.new("CanvasGroup")
    card.AnchorPoint = cfg.AnchorPoint
    card.Position = cfg.Position
    card.Size = UDim2.fromOffset(cfg.Width, cardHeight)
    card.BackgroundColor3 = colors.Card
    card.GroupTransparency = 1
    card.Parent = overlay

    Instance.new("UICorner", card).CornerRadius = UDim.new(0, cfg.CornerRadius)

    if cfg.OutlineThickness > 0 then
        local stroke = Instance.new("UIStroke")
        stroke.Color = colors.Outline
        stroke.Thickness = cfg.OutlineThickness
        stroke.Parent = card
    end

    local scale = Instance.new("UIScale")
    scale.Scale = cfg.StartScale
    scale.Parent = card

    -- ===== LEAD ELEMENT (spinner ring and/or icon) =====

    local spinConnection
    local offset = typeof(cfg.IconOffset) == "Vector2" and cfg.IconOffset or Vector2.new(0, 0)

    local textLeft, textRight = pad, pad
    local textAlign = Enum.TextXAlignment.Left

    if hasLead then
        local leadY
        if stacked then
            leadY = pad
        else
            leadY = pad + (headerH - leadH) / 2
        end

        local lead = Instance.new("Frame")
        lead.Size = UDim2.fromOffset(leadW, leadH)
        lead.BackgroundTransparency = 1
        lead.Parent = card

        if side == "left" then
            lead.AnchorPoint = Vector2.new(0, 0)
            lead.Position = UDim2.new(0, pad + offset.X, 0, leadY + offset.Y)
        elseif side == "right" then
            lead.AnchorPoint = Vector2.new(1, 0)
            lead.Position = UDim2.new(1, -pad + offset.X, 0, leadY + offset.Y)
        else
            lead.AnchorPoint = Vector2.new(0.5, 0)
            lead.Position = UDim2.new(0.5, offset.X, 0, leadY + offset.Y)
        end

        -- Text placement depends on the layout
        if stacked then
            if side == "center" then
                textAlign = Enum.TextXAlignment.Center
            elseif side == "right" then
                textAlign = Enum.TextXAlignment.Right
            end
        else
            if side == "left" then
                textLeft = pad + leadW + cfg.IconGap
            else
                textRight = pad + leadW + cfg.IconGap
            end
        end

        if cfg.ShowSpinner then
            Instance.new("UICorner", lead).CornerRadius = UDim.new(1, 0)

            local ring = Instance.new("UIStroke")
            ring.Color = colors.Spinner
            ring.Thickness = cfg.SpinnerThickness
            ring.Parent = lead

            local gradient = Instance.new("UIGradient")
            gradient.Transparency = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 0),
                NumberSequenceKeypoint.new(0.6, 1),
                NumberSequenceKeypoint.new(1, 1),
            })
            gradient.Parent = ring

            spinConnection = RunService.Heartbeat:Connect(function(dt)
                gradient.Rotation = (gradient.Rotation + dt * cfg.SpinnerSpeed) % 360
            end)
        end

        if icon then
            local inset = cfg.ShowSpinner and (cfg.SpinnerThickness + 5) or 0
            local image = Instance.new("ImageLabel")
            image.AnchorPoint = Vector2.new(0.5, 0.5)
            image.Position = UDim2.fromScale(0.5, 0.5)
            image.Size = UDim2.new(1, -inset * 2, 1, -inset * 2)
            image.BackgroundTransparency = 1
            image.Image = icon.Image
            image.ImageColor3 = cfg.TintIcon and colors.Icon or Color3.new(1, 1, 1)
            image.ScaleType = Enum.ScaleType.Fit
            if typeof(icon.RectSize) == "Vector2" then
                image.ImageRectSize = icon.RectSize
            end
            if typeof(icon.RectPosition) == "Vector2" then
                image.ImageRectOffset = icon.RectPosition
            end
            image.Parent = lead

            if not cfg.ShowSpinner and cfg.IconCorner > 0 then
                Instance.new("UICorner", image).CornerRadius = UDim.new(0, cfg.IconCorner)
            end
        end
    end

    -- ===== TITLE AND SUBTITLE =====

    local blockY
    if stacked and hasLead then
        blockY = pad + leadH + 10
    else
        blockY = pad + (headerH - blockH) / 2
    end

    local titleLabel = Instance.new("TextLabel")
    titleLabel.Position = UDim2.fromOffset(textLeft, blockY)
    titleLabel.Size = UDim2.new(1, -(textLeft + textRight), 0, titleH)
    titleLabel.BackgroundTransparency = 1
    titleLabel.Font = titleFont
    titleLabel.Text = cfg.Title
    titleLabel.TextColor3 = colors.Title
    titleLabel.TextSize = cfg.TitleSize
    titleLabel.TextXAlignment = textAlign
    titleLabel.Parent = card

    local subtitleLabel = Instance.new("TextLabel")
    subtitleLabel.Position = UDim2.fromOffset(textLeft, blockY + titleH)
    subtitleLabel.Size = UDim2.new(1, -(textLeft + textRight), 0, subtitleH)
    subtitleLabel.BackgroundTransparency = 1
    subtitleLabel.Font = textFont
    subtitleLabel.Text = cfg.Subtitle
    subtitleLabel.TextColor3 = colors.Subtitle
    subtitleLabel.TextSize = cfg.SubtitleSize
    subtitleLabel.TextXAlignment = textAlign
    subtitleLabel.Parent = card

    -- ===== BOTTOM AREA (anchored to the bottom so it follows any card height) =====

    local rowY = -(pad + barBlockH)

    local statusLabel
    if cfg.ShowStatus then
        statusLabel = Instance.new("TextLabel")
        statusLabel.AnchorPoint = Vector2.new(0, 1)
        statusLabel.Position = UDim2.new(0, pad, 1, rowY)
        statusLabel.Size = UDim2.new(1, -(pad * 2 + 56), 0, cfg.StatusSize + 4)
        statusLabel.BackgroundTransparency = 1
        statusLabel.Font = textFont
        statusLabel.Text = cfg.Status
        statusLabel.TextColor3 = colors.Status
        statusLabel.TextSize = cfg.StatusSize
        statusLabel.TextXAlignment = Enum.TextXAlignment.Left
        statusLabel.Parent = card
    end

    local percentLabel
    if cfg.ShowPercent then
        percentLabel = Instance.new("TextLabel")
        percentLabel.AnchorPoint = Vector2.new(1, 1)
        percentLabel.Position = UDim2.new(1, -pad, 1, rowY)
        percentLabel.Size = UDim2.fromOffset(52, cfg.StatusSize + 4)
        percentLabel.BackgroundTransparency = 1
        percentLabel.Font = percentFont
        percentLabel.Text = "0%"
        percentLabel.TextColor3 = colors.Percent
        percentLabel.TextSize = cfg.StatusSize
        percentLabel.TextXAlignment = Enum.TextXAlignment.Right
        percentLabel.Parent = card
    end

    local fill
    if cfg.ShowProgressBar then
        local track = Instance.new("Frame")
        track.AnchorPoint = Vector2.new(0, 1)
        track.Position = UDim2.new(0, pad, 1, -pad)
        track.Size = UDim2.new(1, -(pad * 2), 0, cfg.BarHeight)
        track.BackgroundColor3 = colors.Track
        track.BorderSizePixel = 0
        track.Parent = card
        Instance.new("UICorner", track).CornerRadius = UDim.new(0, cfg.BarCorner)

        fill = Instance.new("Frame")
        fill.Size = UDim2.fromScale(0, 1)
        fill.BackgroundColor3 = Color3.new(1, 1, 1)
        fill.BorderSizePixel = 0
        fill.Parent = track
        Instance.new("UICorner", fill).CornerRadius = UDim.new(0, cfg.BarCorner)

        local fillGradient = Instance.new("UIGradient")
        fillGradient.Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, colors.BarStart),
            ColorSequenceKeypoint.new(1, colors.BarEnd),
        })
        fillGradient.Parent = fill
    end

    -- Progress value drives the bar and the percentage text
    local progress = Instance.new("NumberValue")
    progress.Changed:Connect(function(value)
        if fill then fill.Size = UDim2.fromScale(value, 1) end
        if percentLabel then percentLabel.Text = math.floor(value * 100 + 0.5) .. "%" end
    end)

    -- ===== CONTROLLER =====

    local controller = { Closed = false }
    local finished = false
    local finishedEvent = Instance.new("BindableEvent")
    local currentTween

    function controller:SetProgress(value, time)
        value = math.clamp(value, 0, 1)
        if currentTween then currentTween:Cancel() end
        if not time or time <= 0 then
            progress.Value = value
            return nil
        end
        currentTween = TweenService:Create(
            progress,
            TweenInfo.new(time, barEasing, Enum.EasingDirection.Out),
            { Value = value }
        )
        currentTween:Play()
        return currentTween
    end

    function controller:SetStatus(text)
        if statusLabel then statusLabel.Text = tostring(text) end
    end

    function controller:SetTitle(text)
        titleLabel.Text = tostring(text)
    end

    function controller:SetSubtitle(text)
        subtitleLabel.Text = tostring(text)
    end

    function controller:Wait()
        if not finished then
            finishedEvent.Event:Wait()
        end
    end

    function controller:Close()
        if controller.Closed then return end
        controller.Closed = true

        task.spawn(function()
            playSound(cfg.CloseSound, cfg.SoundVolume)

            local outInfo = TweenInfo.new(cfg.FadeOutTime, easing, Enum.EasingDirection.In)
            TweenService:Create(overlay, outInfo, { BackgroundTransparency = 1 }):Play()
            TweenService:Create(card, outInfo, { GroupTransparency = 1 }):Play()
            TweenService:Create(scale, outInfo, { Scale = cfg.StartScale }):Play()
            if blur then
                TweenService:Create(blur, outInfo, { Size = 0 }):Play()
            end

            task.wait(cfg.FadeOutTime + 0.05)

            if spinConnection then spinConnection:Disconnect() end
            if currentTween then currentTween:Cancel() end
            progress:Destroy()
            if blur then blur:Destroy() end
            gui:Destroy()

            finished = true
            finishedEvent:Fire()
            finishedEvent:Destroy()

            if cfg.OnClose then task.spawn(cfg.OnClose) end
        end)
    end

    -- ===== OPEN ANIMATION =====

    local inInfo = TweenInfo.new(cfg.FadeInTime, easing, Enum.EasingDirection.Out)
    TweenService:Create(overlay, inInfo, { BackgroundTransparency = cfg.OverlayTransparency }):Play()
    TweenService:Create(card, inInfo, { GroupTransparency = 0 }):Play()
    TweenService:Create(scale, inInfo, { Scale = 1 }):Play()
    if blur then
        TweenService:Create(blur, inInfo, { Size = cfg.Blur }):Play()
    end
    playSound(cfg.OpenSound, cfg.SoundVolume)

    -- ===== STEPS (automatic mode) =====

    if cfg.Steps then
        local function run()
            task.wait(cfg.FadeInTime + 0.05)

            for index, step in ipairs(cfg.Steps) do
                if controller.Closed then return end

                controller:SetStatus(step.Text or "")
                if step.Subtitle then controller:SetSubtitle(step.Subtitle) end

                local tween = controller:SetProgress(step.Target or 1, step.Time or 0.5)

                -- A step can run real work while the bar animates
                if step.Callback then
                    pcall(step.Callback, controller)
                end

                if tween and tween.PlaybackState == Enum.PlaybackState.Playing then
                    tween.Completed:Wait()
                end

                if cfg.OnStep then task.spawn(cfg.OnStep, step, index) end
            end

            task.wait(cfg.FinishDelay)
            if cfg.OnComplete then task.spawn(cfg.OnComplete) end
            if cfg.AutoClose then controller:Close() end
        end

        if cfg.Async then
            task.spawn(run)
        else
            run()
            if cfg.AutoClose then controller:Wait() end
        end
    end

    return controller
end

return LoadingScreen
