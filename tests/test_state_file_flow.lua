local controller_world = require("tests.controller_world")
local deep_copy = require("desktop_manager.core.deep_copy")
local expect = require("tests.expect")

return {
    an_unreadable_state_file_that_cannot_be_moved_is_reported_as_not_moved = function()
        local world, controller = controller_world.start_world(nil, { format_version = 99 })
        local warning = expect.present(world.notifications[1], "the warning of the state file")
        local moved_to, rename_error = warning:match(
            "^the saved state has format version 99, and this version reads %d+ to %d+,"
                .. " and the move to (/fake/state%.json%.unreadable%-%d+%-%d+) failed with"
                .. ' "(.*)", so a new state started and the next save replaces the file$'
        )
        expect.present(moved_to, "the path of the move in " .. warning)
        expect.equal(rename_error, "No such file or directory")
        expect.equal(world.log_lines[#world.log_lines], warning)
        expect.equal(controller.state.active_profile_number, nil)
    end,

    a_state_file_with_an_entry_that_is_not_a_table_starts_with_the_rest = function()
        local recorded = controller_world.start_world()
        recorded.hotkeys["1"]()
        recorded.advance(controller_world.SETTLE_SECONDS)
        recorded.advance(controller_world.AFTER_THE_MINUTE_UPDATE_SECONDS)
        local saved = deep_copy.copy(recorded.saved_json)
        local arrangement =
            saved.profiles["1"].arrangements[controller_world.MONITOR_CONFIGURATION_KEY]
        table.insert(arrangement.windows, 1, 5)
        table.insert(arrangement.monitors, 1, 3)
        local world, controller = controller_world.start_world(nil, saved)
        expect.equal(world.notifications, {})
        expect.equal(controller.state.active_profile_number, 1)
        expect.present(controller_world.find_record(controller, 1, 42), "the record of window 42")
    end,
}
