local expect = require("tests.expect")
local lid_close_action = require("desktop_manager.core.lid_close_action")

local CLOSED_OUTPUT = "+-o AppleARMPE  <class AppleARMPE>\n    {\n"
    .. '      "AppleClamshellCausesSleep" = No\n      "AppleClamshellState" = Yes\n    }\n'

return {
    the_lid_reads_closed_open_or_absent = function()
        expect.equal(lid_close_action.parse_lid_closed(CLOSED_OUTPUT), true)
        expect.equal(lid_close_action.parse_lid_closed('      "AppleClamshellState" = No\n'), false)
        expect.equal(lid_close_action.parse_lid_closed(""), nil)
        expect.equal(lid_close_action.parse_lid_closed(nil), nil)
    end,

    only_a_closing_of_the_lid_under_the_setting_sleep_puts_the_mac_to_sleep = function()
        local sleep, keep = lid_close_action.SLEEP, lid_close_action.KEEP_RUNNING
        expect.equal(lid_close_action.is_sleep_due(false, true, sleep), true)
        expect.equal(lid_close_action.is_sleep_due(false, true, keep), false)
        expect.equal(lid_close_action.is_sleep_due(true, true, sleep), false)
        expect.equal(lid_close_action.is_sleep_due(nil, true, sleep), false)
        expect.equal(lid_close_action.is_sleep_due(true, false, sleep), false)
        expect.equal(lid_close_action.is_sleep_due(false, nil, sleep), false)
    end,
}
