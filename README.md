# Export to Photos — Lightroom Classic Plugin

Exports selected photos from Lightroom Classic as JPEGs and imports them into a named album in macOS Photos.app.

## Requirements

- macOS
- Xcode command-line tools (`xcode-select --install`)
- Lightroom Classic (SDK 10+)

## Setup

```sh
git clone <repo-url>
cd lrc-photos-export
make
```

This compiles the Swift helper into a `.app` bundle inside the plugin folder.

## Installing the plugin

1. Open Lightroom Classic
2. File > Plug-in Manager > Add
3. Select the `lrc-photos-export.lrdevplugin` folder
4. On first export, macOS will prompt you to grant "Lightroom Photos Export Helper" access to Photos — click Allow

## Usage

1. Select photos in Lightroom Classic
2. File > Export
3. Choose "Photos App" from the "Export To" dropdown
4. Pick an existing album from the dropdown or type a new name
5. Click Export

Photos are rendered as JPEG/sRGB to a temporary location, imported into Photos.app via PhotoKit, then the intermediates are deleted.

## Project structure

```
Makefile                              Build the helper .app
src/
  import_to_photos.swift              PhotoKit helper source
  Info.plist                          .app bundle manifest (TCC identity)
lrc-photos-export.lrdevplugin/
  Info.lua                            LR plugin manifest
  ExportServiceProvider.lua           Export dialog and callbacks
  Lightroom Photos Export Helper.app/ Built by `make` (git-ignored)
```

## Rebuilding

```sh
make clean
make
```

After rebuilding, you may need to reset the Photos permission and re-authorize:

```sh
tccutil reset Photos com.example.ImportToPhotos
```

Then reload the plugin in Lightroom and open the export dialog to re-trigger the prompt.

## How it works

The plugin renders photos to a temp directory and hands them to a compiled Swift helper that uses PhotoKit to import them into Photos.app. The helper is packaged as a `.app` bundle because:

- PhotoKit requires macOS TCC (Transparency, Consent, and Control) authorization
- Only `.app` bundles with an `Info.plist` can trigger TCC permission prompts
- The plugin launches the helper via `open -W` so it runs in its own TCC context, independent of Lightroom's process
