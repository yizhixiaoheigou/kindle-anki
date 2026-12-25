-- KOReader's file picker, where a tap on a file chooses it as well. KOReader
-- itself waits for a long press, and a tap does nothing at all.
-- Returns false where this KOReader has none.
local UIManager = require("ui/uimanager")

return function(title, file_filter, on_choose)
    local ok, PathChooser = pcall(require, "ui/widget/pathchooser")
    if not ok then return false end
    local chooser = PathChooser:new{
        title = title,
        path = "/mnt/us",
        select_file = true,
        select_directory = false,
        file_filter = file_filter,
        onConfirm = on_choose,
    }
    local open = chooser.onMenuSelect
    chooser.onMenuSelect = function(this, item)
        if item.is_file then return this:onMenuHold(item) end
        return open(this, item)
    end
    UIManager:show(chooser)
    return true
end
