-- Personal Hyprland overrides for Tsugumori (preserved across upgrades).

-- SDDM handles login, so skip lock screen immediately on login
tsugumori.lock_at_login = false

-- ---- Hardware Monitors + Off-Screen AI-SANDBOX ----
hl.monitor({ output = "eDP-1",  mode = "1920x1080@180", position = "0x0",        scale = 1 })
hl.monitor({ output = "LVDS-1", mode = "1366x768@60",   position = "0x0",        scale = 1 })
hl.monitor({ output = "desc:Toshiba America Info Systems Inc TOSHIBA-TV 0x01010101", mode = "preferred", position = "auto", scale = 1 })
hl.monitor({ output = "DP-1",   mode = "1920x1080@60",  position = "auto",       scale = 1, mirror = "LVDS-1" })
hl.monitor({ output = "DP-2",   mode = "1920x1080@60",  position = "auto",       scale = 1, mirror = "LVDS-1" })
hl.monitor({ output = "AI-SANDBOX", mode = "1920x1080@60", position = "10000x10000", scale = 1 })
hl.workspace_rule({ workspace = "99", monitor = "AI-SANDBOX", default = true })

-- ---- Input, CachyOS & Gaming Frame-Pacing Overrides ----
hl.config({
    input = {
        kb_layout    = "us",
        kb_options   = "",
        repeat_rate  = 50,
        repeat_delay = 250,
        touchpad     = {
            natural_scroll = true,
        },
    },
    misc = {
        vrr                       = 2,
        render_unfocused_fps      = 60,
        on_focus_under_fullscreen = 2,
        anr_missed_pings          = 20,
    },
    render = {
        direct_scanout = 2,
    },
})

hl.device({
    name           = "elan0524:00-04f3:3215-touchpad",
    natural_scroll = true,
})

-- ---- Keep Alt+1..0 Free for Browser Tabs; Use Super+1..0 for Workspaces ----
for workspace = 1, 10 do
    local key = tostring(workspace % 10)
    hl.unbind("ALT + " .. key)
    hl.bind("SUPER + " .. key, hl.dsp.focus({ workspace = workspace }))
end

-- ---- Discord / ZapZap Special Workspace on Super+D ----
hl.unbind("SUPER + D")
hl.bind("SUPER + D", hl.dsp.workspace.toggle_special("communication"))
hl.bind("SUPER + SHIFT + D", hl.dsp.window.move({ workspace = "special:communication" }))

-- ---- Tsugumori Markets HUD (Super+G) & Workspace Overview (Alt+Space) ----
hl.bind("SUPER + G", hl.dsp.exec_cmd("qs ipc call tsugumoriShell toggleStocks"))
hl.bind("ALT + Space", hl.dsp.exec_cmd("qs ipc call tsugumoriShell toggleOverview"))

hl.window_rule({
    name      = "comm-special-workspace",
    match     = { class = "(?i)^(discord|vesktop|zapzap|com\\.rtosta\\.zapzap)$" },
    workspace = "special:communication",
})

-- ---- 2% Volume Step, Laptop Brightness, Media, OCR & Autoclicker ----
hl.unbind("XF86AudioRaiseVolume")
hl.unbind("XF86AudioLowerVolume")
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 2%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 2%-"), { locked = true, repeating = true })

hl.bind("XF86Calculator", hl.dsp.exec_cmd("brightnessctl set 5%+"), { locked = true, repeating = true })
hl.bind("XF86Explorer",   hl.dsp.exec_cmd("brightnessctl set 5%-"), { locked = true, repeating = true })
hl.bind("XF86MyComputer", hl.dsp.exec_cmd("brightnessctl set 5%-"), { locked = true, repeating = true })

hl.bind("SUPER + SHIFT + Space", hl.dsp.exec_cmd("playerctl --player=spotify,%any,mpv play-pause"), { locked = true })
hl.bind("SUPER + SHIFT + B",     hl.dsp.exec_cmd("playerctl --player=spotify,%any,mpv previous"),   { locked = true })
hl.bind("SUPER + SHIFT + N",     hl.dsp.exec_cmd("playerctl --player=spotify,%any,mpv next"),       { locked = true })

hl.bind("SUPER + SHIFT + T", hl.dsp.exec_cmd("/home/ryperil/.local/bin/ocr-shot"))
hl.bind("SUPER + ALT + T",   hl.dsp.exec_cmd("/home/ryperil/.local/bin/ocr-shot --cjk"))
hl.bind("Page_Up",           hl.dsp.exec_cmd("/home/ryperil/.local/bin/autoclicker"))

-- ---- Gaming Window Rules ----
hl.window_rule({
    name             = "games-keep-rendering-unfocused",
    match            = { class = "(?i)^(steam_app_.*|steam_proton|.*\\.exe.*|sober|org\\.vinegarhq\\.Sober|gamescope|lutris|heroic|wine|Wine|net\\.lutris\\..*|com\\.heroicgameslauncher\\..*|nadare|io\\.github\\.frostlinuxdev\\.Nadare)$" },
    render_unfocused = true,
    idle_inhibit     = "always",
})

hl.window_rule({
    name   = "game-webviews-float",
    match  = { title = "(?i).*(ZFGameBrowser|KRSDK|GRYPHLINK|WebView|HoYo|Account.*Login|Event.*Web).*" },
    float  = true,
    center = true,
})

hl.window_rule({
    name     = "fischflow-overlay-float",
    match    = { class = "^(python3|main\\.py)$", title = "^main\\.py$" },
    float    = true,
    pin      = true,
    no_focus = true,
})

hl.window_rule({
    name  = "fischflow-gui-float",
    match = { title = "^FischFlow.*" },
    float = true,
})
