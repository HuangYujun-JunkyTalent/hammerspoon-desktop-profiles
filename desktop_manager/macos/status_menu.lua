local app_numbers = require("desktop_manager.core.app_numbers")
local lid_close_action = require("desktop_manager.core.lid_close_action")
local profile_state = require("desktop_manager.core.profile_state")

local status_menu = {}

local MENU_BAR_SYMBOL = "◧"
local LID_SLEEP_TITLE = "Sleep when the lid closes with an external monitor"

---@class StatusMenuActions
---@field toggle_profile fun(number: integer)
---@field deactivate_profile fun()
---@field rename_active_profile fun()
---@field save_arrangement fun()
---@field print_diagnostics fun()
---@field toggle_focus_trace fun()
---@field is_focus_traced fun(): boolean
---@field choose_app_number fun(app_number: integer, bundle_id: string, app_name: string)
---@field release_app_number fun(app_number: integer)
---@field clear_profile fun(number: integer)
---@field open_app_pool_window fun()
---@field open_shortcut_window fun()
---@field open_settings_window fun()
---@field toggle_lid_sleep fun()
---@field read_held_configuration_key fun(): string|nil the monitor configuration now while its
---records are held after a switch or a restore that did not end cleanly

---The numbers of the active profile, or of profile 0 while no profile is active, each with a
---submenu that gives it to the application that was in front when the menu opened, or returns it to
---the default.
---@param profile Profile
---@param app_number_count integer
---@param actions StatusMenuActions
---@return table[] the items of an hs.menubar submenu
local function build_app_number_items(profile, app_number_count, actions)
    local front = hs.application.frontmostApplication()
    local front_bundle_id = front and front:bundleID()
    local front_name = front and front:name()
    local items = {}
    for app_number = 1, app_number_count do
        local entry = app_numbers.find_by_number(profile.app_numbers, app_number)
        local holder = entry and entry.app_name or "no application"
        local chosen = entry and entry.is_chosen_by_user and ", chosen" or ""
        table.insert(items, {
            title = string.format("%d  %s%s", app_number, holder, chosen),
            menu = {
                {
                    title = string.format("Give %d to %s", app_number, front_name or "—"),
                    disabled = front_bundle_id == nil,
                    fn = function()
                        -- The item is disabled while no application is in front.
                        actions.choose_app_number(
                            app_number,
                            front_bundle_id --[[@as string]],
                            front_name --[[@as string]]
                        )
                    end,
                },
                {
                    title = string.format("Return %d to the default", app_number),
                    disabled = entry == nil or not entry.is_chosen_by_user,
                    fn = function()
                        actions.release_app_number(app_number)
                    end,
                },
            },
        })
    end
    return items
end

---One item per profile that clears its saved layouts, after a confirmation.
---@param state State
---@param settings Settings
---@param actions StatusMenuActions
---@return table[] the items of an hs.menubar submenu
local function build_clear_items(state, settings, actions)
    local items = {}
    for number = 1, settings.profile_count do
        local profile = profile_state.profile_or_default(state, number)
        table.insert(items, {
            title = string.format("%d  %s…", number, profile.name),
            disabled = not profile_state.has_arrangements(state, number),
            fn = function()
                actions.clear_profile(number)
            end,
        })
    end
    return items
end

---One item per profile that activates it, or deactivates it while it is active, with a check
---mark on the active profile, or a dash while it is paused.
---@param state State
---@param settings Settings
---@param actions StatusMenuActions
---@return table[] the items of an hs.menubar menu
local function build_profile_items(state, settings, actions)
    local items = {}
    for number = 1, settings.profile_count do
        local profile = profile_state.profile_or_default(state, number)
        local is_active = state.active_profile_number == number
        table.insert(items, {
            title = string.format("%d  %s", number, profile.name),
            state = not is_active and "off" or state.is_active_profile_paused and "mixed" or "on",
            fn = function()
                actions.toggle_profile(number)
            end,
        })
    end
    return items
end

local SEPARATOR = { title = "-" }

---The title of the item that saves the layout of the active profile now, which also ends its pause,
---or else the hold of the records of the monitor configuration now.
---@param state State
---@param held_configuration_key string|nil the monitor configuration now while its records are held
---@return string
function status_menu.describe_save_title(state, held_configuration_key)
    local number = state.active_profile_number
    local name = number and profile_state.profile_or_default(state, number).name
    if not name then
        return held_configuration_key and "Save layout now and end the hold" or "Save layout now"
    elseif state.is_active_profile_paused then
        return string.format("Save layout of “%s” and end the pause", name)
    elseif held_configuration_key then
        return string.format("Save layout of “%s” now and end the hold", name)
    end
    return string.format("Save layout of “%s” now", name)
end

---The items that act on the active profile, each naming it, such as "Deactivate “Writing”", and
---dimmed while no profile is active, apart from the save, which also updates profile 0.
---@param state State
---@param settings Settings
---@param actions StatusMenuActions
---@return table[] the items of an hs.menubar menu
local function build_active_profile_items(state, settings, actions)
    local number = state.active_profile_number
    local name = number and profile_state.profile_or_default(state, number).name
    local save_title = status_menu.describe_save_title(state, actions.read_held_configuration_key())
    return {
        {
            title = name and string.format("Deactivate “%s”", name) or "Deactivate profile",
            disabled = number == nil,
            fn = actions.deactivate_profile,
        },
        {
            title = name and string.format("Rename “%s”…", name) or "Rename profile…",
            disabled = number == nil,
            fn = actions.rename_active_profile,
        },
        { title = save_title, fn = actions.save_arrangement },
        { title = "Clear a profile", menu = build_clear_items(state, settings, actions) },
    }
end

---The menu in five groups: the profiles, the actions on the active profile, the application
---numbers, the sleep at the closing of the lid, and the windows of the desktop manager with the
---diagnostics, and the trace of the focus while the setting show_focus_trace_item is on.
---@param state State
---@param settings Settings
---@param actions StatusMenuActions
---@return table[] the items of an hs.menubar menu
local function build_items(state, settings, actions)
    local numbering_profile =
        profile_state.profile_or_default(state, profile_state.find_numbering_profile_number(state))
    local items = build_profile_items(state, settings, actions)
    table.insert(items, SEPARATOR)
    for _, item in ipairs(build_active_profile_items(state, settings, actions)) do
        table.insert(items, item)
    end
    table.insert(items, SEPARATOR)
    table.insert(items, {
        title = "Application numbers",
        menu = build_app_number_items(numbering_profile, settings.app_number_count, actions),
    })
    table.insert(items, SEPARATOR)
    table.insert(items, {
        title = LID_SLEEP_TITLE,
        state = settings.lid_close_action == lid_close_action.SLEEP and "on" or "off",
        fn = actions.toggle_lid_sleep,
    })
    table.insert(items, SEPARATOR)
    table.insert(items, { title = "Settings…", fn = actions.open_settings_window })
    table.insert(items, { title = "Managed applications…", fn = actions.open_app_pool_window })
    table.insert(items, { title = "Keyboard shortcuts…", fn = actions.open_shortcut_window })
    table.insert(
        items,
        { title = "Print diagnostics to the console", fn = actions.print_diagnostics }
    )
    if settings.show_focus_trace_item then
        table.insert(items, {
            title = "Trace focus and desktops to a log",
            state = actions.is_focus_traced() and "on" or "off",
            fn = actions.toggle_focus_trace,
        })
    end
    return items
end

---The title shows the number of the active profile, followed by "paused" while it is paused, or
---else by "held" while the records of the monitor configuration now are held, which it also shows
---while no profile is active.
---@param menubar table an hs.menubar
---@param read_state fun(): State the state when the menu opens
---@param settings Settings
---@param actions StatusMenuActions
function status_menu.show(menubar, read_state, settings, actions)
    local state = read_state()
    local number = state.active_profile_number
    local name = number and profile_state.profile_or_default(state, number).name
    local held_configuration_key = actions.read_held_configuration_key()
    if number and state.is_active_profile_paused then
        menubar:setTitle(string.format("%s %d paused", MENU_BAR_SYMBOL, number))
        menubar:setTooltip(
            string.format("%s is paused, and activating it restores its layout", name)
        )
    elseif number and held_configuration_key then
        menubar:setTitle(string.format("%s %d held", MENU_BAR_SYMBOL, number))
        menubar:setTooltip(
            string.format(
                "%s keeps the record of %s as it was, because an arrangement did not finish,"
                    .. " and “%s” records the windows as they are",
                name,
                held_configuration_key,
                status_menu.describe_save_title(state, held_configuration_key)
            )
        )
    elseif number then
        menubar:setTitle(string.format("%s %d", MENU_BAR_SYMBOL, number))
        menubar:setTooltip(name)
    elseif held_configuration_key then
        menubar:setTitle(MENU_BAR_SYMBOL .. " held")
        menubar:setTooltip(
            string.format(
                "No desktop profile is active, and the record of %s stays as it was, because an"
                    .. " arrangement did not finish, and “%s” records the windows as they are",
                held_configuration_key,
                status_menu.describe_save_title(state, held_configuration_key)
            )
        )
    else
        menubar:setTitle(MENU_BAR_SYMBOL)
        menubar:setTooltip("No desktop profile is active")
    end
    menubar:setMenu(function()
        return build_items(read_state(), settings, actions)
    end)
end

return status_menu
