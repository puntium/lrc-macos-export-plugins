-- ExportServiceProvider.lua
--
-- Lightroom SDK constraints and workarounds discovered during development:
--
-- Lua sandbox restrictions:
--   - io.popen is not available in Lightroom's Lua environment. Calls fail
--     silently when wrapped in pcall. Use LrTasks.execute instead.
--   - os.tmpname and os.remove are also unavailable. Use LrPathUtils and
--     LrFileUtils equivalents instead.
--   - LrTasks.execute yields the coroutine, so it cannot be called from
--     synchronous callbacks like sectionsForTopOfDialog. Doing so raises
--     "Yielding is not allowed within a C or metamethod call". Album loading
--     must happen in startDialog via LrTasks.startAsyncTask, with results
--     pushed into a bound property that the combo_box observes.
--
-- macOS TCC (Transparency, Consent, and Control) for Photos access:
--   - The Swift helper uses PhotoKit (PHPhotoLibrary) which requires TCC
--     authorization. macOS grants TCC per-binary based on code identity.
--   - A #!/usr/bin/env swift script attributes TCC to /usr/bin/swift, which
--     macOS won't grant Photos access to. The script must be compiled.
--   - An ad-hoc (linker-signed) binary can't trigger a TCC prompt either —
--     macOS silently denies access without showing a dialog.
--   - Compiling into a .app bundle with an embedded Info.plist containing
--     NSPhotoLibraryUsageDescription gives the binary its own bundle identity,
--     allowing macOS to show a proper TCC permission prompt.
--   - Even with a .app bundle, calling the binary directly by path from
--     Lightroom (via LrTasks.execute) inherits Lightroom's TCC context, which
--     doesn't have Photos access. Using "open -W <app>" instead launches the
--     helper as its own process with its own TCC context, which is what
--     finally works.
--   - The --output flag on --list-albums writes to a file instead of stdout,
--     since "open -W" doesn't capture stdout. The Lua side reads from this
--     temp file.

local LrView          = import "LrView"
local LrDialogs       = import "LrDialogs"
local LrTasks         = import "LrTasks"
local LrFileUtils     = import "LrFileUtils"
local LrPathUtils     = import "LrPathUtils"
local LrPrefs         = import "LrPrefs"

local prefs = LrPrefs.prefsForPlugin()

local exportServiceProvider = {}

-- Lock format to JPEG / sRGB ------------------------------------------------

exportServiceProvider.hideSections         = { "exportLocation", "video" }
exportServiceProvider.canExportToTemporaryLocation = true
exportServiceProvider.allowFileFormats     = { "JPEG" }
exportServiceProvider.allowColorSpaces     = { "sRGB" }
exportServiceProvider.hidePrintResolution  = true

exportServiceProvider.exportPresetFields = {
    { key = "albumName", default = "Lightroom Export" },
}

-- Helper path utilities -------------------------------------------------------

local function getAppPath()
    return LrPathUtils.child(_PLUGIN.path, "Lightroom Photos Export Helper.app")
end

local function shellQuote(s)
    return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- Query Photos library for existing album names via Swift helper --------------
-- Uses "open -W" to launch the .app bundle so it runs in its own TCC context.
-- Results are written to a temp file (--output) since "open" doesn't capture stdout.
-- Runs in startDialog via LrTasks.startAsyncTask because LrTasks.execute yields
-- and cannot be called from synchronous callbacks like sectionsForTopOfDialog.

local function getAlbumNames()
    local albums = {}
    local tmpFile = LrPathUtils.child(LrPathUtils.getStandardFilePath("temp"), "lr_album_list.txt")
    local appPath = getAppPath()
    local cmd = "open -W " .. shellQuote(appPath) .. " --args --list-albums --output " .. shellQuote(tmpFile)
    LrTasks.execute(cmd)
    if LrFileUtils.exists(tmpFile) then
        local f = io.open(tmpFile, "r")
        if f then
            for line in f:lines() do
                if line ~= "" then
                    albums[#albums + 1] = line
                end
            end
            f:close()
        end
        LrFileUtils.delete(tmpFile)
    end
    return albums
end

-- Custom UI section ---------------------------------------------------------

function exportServiceProvider.startDialog(propertyTable)
    propertyTable.albumItems = {}
    LrTasks.startAsyncTask(function()
        propertyTable.albumItems = getAlbumNames()
    end)
end

function exportServiceProvider.sectionsForTopOfDialog(f, propertyTable)
    return {
        {
            title = "Photos App Album",
            f:row {
                f:static_text {
                    title = "Album name:",
                    alignment = "right",
                    width = LrView.share "label_width",
                },
                f:combo_box {
                    value = LrView.bind "albumName",
                    items = LrView.bind "albumItems",
                    width_in_chars = 30,
                    immediate = true,
                },
            },
        },
    }
end

-- Export callback ------------------------------------------------------------

function exportServiceProvider.processRenderedPhotos(functionContext, exportContext)
    local exportSession  = exportContext.exportSession
    local albumName      = exportContext.propertyTable.albumName
    local nPhotos        = exportSession:countRenditions()
    local progressScope  = exportContext:configureProgress { title = "Importing to Photos" }

    -- Collect rendered files --------------------------------------------------
    local paths = {}
    for i, rendition in exportContext:renditions() do
        local success, pathOrMessage = rendition:waitForRender()
        if success then
            paths[#paths + 1] = pathOrMessage
        else
            rendition:renditionIsDone(false, pathOrMessage)
        end
    end

    if #paths == 0 then
        return
    end

    -- Launch via "open -W" so the helper runs in its own TCC context ----------
    local appPath = getAppPath()
    local importArgs = { albumName }
    for _, p in ipairs(paths) do
        importArgs[#importArgs + 1] = p
    end

    local quoted = {}
    for _, a in ipairs(importArgs) do
        quoted[#quoted + 1] = shellQuote(a)
    end
    local cmd = "open -W " .. shellQuote(appPath) .. " --args " .. table.concat(quoted, " ")

    local exitCode = LrTasks.execute(cmd)

    if exitCode ~= 0 then
        LrDialogs.showError(
            "Import to Photos failed (exit code " .. tostring(exitCode) .. ").\n"
            .. "Make sure Photos is running and the plugin has been granted photo-library access."
        )
    end

    -- Clean up intermediate files ---------------------------------------------
    for _, p in ipairs(paths) do
        LrFileUtils.delete(p)
    end
end

return exportServiceProvider
