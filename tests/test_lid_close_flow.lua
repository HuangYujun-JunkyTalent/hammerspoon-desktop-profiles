local controller_world = require("tests.controller_world")
local expect = require("tests.expect")
local lid_close_action = require("desktop_manager.core.lid_close_action")

---@param world table
---@param is_lid_closed boolean
local function set_lid(world, is_lid_closed)
    world.is_lid_closed = is_lid_closed
    world.screen_watchers[1]()
    world.advance(controller_world.SETTLE_SECONDS)
end

local LID_SLEEP_TITLE = "Sleep when the lid closes with an external monitor"

---@param world table
---@return string "on" while the menu item marks the sleep, and "off" otherwise
local function read_menu_state(world)
    return controller_world.find_menu_item(world, LID_SLEEP_TITLE).state
end

return {
    the_menu_item_switches_the_sleep_and_saves_it_with_the_profiles = function()
        local world = controller_world.start_world()
        expect.equal(read_menu_state(world), "off")
        controller_world.find_menu_item(world, LID_SLEEP_TITLE).fn()
        expect.equal(read_menu_state(world), "on")
        expect.equal(
            world.alerts[#world.alerts],
            "Closing the lid with an external monitor puts the Mac to sleep"
        )
        expect.equal(world.saved_json.setting_overrides.lid_close_action, lid_close_action.SLEEP)
        set_lid(world, true)
        expect.equal(world.sleep_count, 1)
        local restarted, restarted_controller = controller_world.start_world(nil, world.saved_json)
        expect.equal(read_menu_state(restarted), "on")
        expect.equal(restarted_controller.settings.lid_close_action, lid_close_action.SLEEP)
    end,

    the_shortcut_switches_the_sleep_back_to_the_value_of_the_file = function()
        local world, controller = controller_world.start_world()
        world.hotkey_by_shortcut["ctrl+alt+cmd l"]()
        expect.equal(controller.settings.lid_close_action, lid_close_action.SLEEP)
        world.hotkey_by_shortcut["ctrl+alt+cmd l"]()
        expect.equal(controller.settings.lid_close_action, lid_close_action.KEEP_RUNNING)
        expect.equal(read_menu_state(world), "off")
        expect.equal(world.saved_json.setting_overrides.lid_close_action, nil)
        expect.equal(
            world.alerts[#world.alerts],
            "Closing the lid with an external monitor keeps the Mac running"
        )
    end,

    closing_the_lid_under_the_setting_sleep_puts_the_mac_to_sleep_once = function()
        local world = controller_world.start_world({ lid_close_action = lid_close_action.SLEEP })
        set_lid(world, true)
        expect.equal(world.sleep_count, 1)
        -- A wake from an external keyboard with the lid closed keeps the Mac running.
        set_lid(world, true)
        expect.equal(world.sleep_count, 1)
        set_lid(world, false)
        set_lid(world, true)
        expect.equal(world.sleep_count, 2)
    end,

    closing_the_lid_by_default_keeps_the_mac_running = function()
        local world = controller_world.start_world()
        set_lid(world, true)
        expect.equal(world.sleep_count, 0)
    end,

    a_mac_without_a_lid_never_sleeps_at_a_change_of_monitors = function()
        local world = controller_world.start_world({ lid_close_action = lid_close_action.SLEEP })
        world.is_lid_closed = nil
        world.screen_watchers[1]()
        expect.equal(world.sleep_count, 0)
    end,
}
