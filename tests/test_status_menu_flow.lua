local controller_world = require("tests.controller_world")
local expect = require("tests.expect")
local profile_state = require("desktop_manager.core.profile_state")

---@param world table
---@return string[] the titles of the menu bar item after the profiles, with "-" for a separator
local function read_titles_after_profiles(world)
    local titles = {}
    for _, item in ipairs(world.menu_builder()) do
        if not item.title:match("^%d  ") then
            table.insert(titles, item.title)
        end
    end
    return titles
end

return {
    the_menu_groups_its_items_and_names_the_active_profile_in_its_actions = function()
        local world = controller_world.start_world()
        expect.equal(read_titles_after_profiles(world), {
            "-",
            "Deactivate profile",
            "Rename profile…",
            "Save layout now",
            "Clear a profile",
            "-",
            "Application numbers",
            "-",
            "Sleep when the lid closes with an external monitor",
            "-",
            "Settings…",
            "Managed applications…",
            "Keyboard shortcuts…",
            "Print diagnostics to the console",
        })
        expect.equal(controller_world.find_menu_item(world, "Deactivate profile").disabled, true)
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        local titles = read_titles_after_profiles(world)
        expect.equal({ titles[2], titles[3], titles[4] }, {
            "Deactivate “Profile 1”",
            "Rename “Profile 1”…",
            "Save layout of “Profile 1” now",
        })
        expect.equal(
            controller_world.find_menu_item(world, "Deactivate “Profile 1”").disabled,
            false
        )
    end,

    the_menu_offers_the_focus_trace_only_with_its_setting = function()
        local world = controller_world.start_world({ show_focus_trace_item = true })
        local titles = read_titles_after_profiles(world)
        expect.equal(titles[#titles], "Trace focus and desktops to a log")
        expect.equal(
            controller_world.find_menu_item(world, "Trace focus and desktops to a log").state,
            "off"
        )
    end,

    a_held_record_marks_the_title_and_the_save_item = function()
        local world, controller = controller_world.start_world()
        world.hotkeys["1"]()
        world.advance(controller_world.SETTLE_SECONDS)
        controller.state = profile_state.with_configuration_unrestored(
            controller.state,
            controller_world.MONITOR_CONFIGURATION_KEY
        )
        controller:refresh_menu()
        expect.equal(world.menubar_title, "◧ 1 held")
        expect.equal(
            read_titles_after_profiles(world)[4],
            "Save layout of “Profile 1” now and end the hold"
        )
        controller.state = profile_state.with_active_profile_paused(controller.state)
        controller:refresh_menu()
        expect.equal(world.menubar_title, "◧ 1 paused")
        expect.equal(
            read_titles_after_profiles(world)[4],
            "Save layout of “Profile 1” and end the pause"
        )
    end,
}
