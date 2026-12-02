<p align="center">
  <img src="docs/logo.svg" width="112" alt="Desktop Icons app icon">
</p>

<h1 align="center">Desktop Icons</h1>

<p align="center"><b>Desktop icons for Macs that use another file browser in place of Finder.</b></p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-1557d6" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-native-F05138?logo=swift&logoColor=white" alt="Written in Swift">
  <img src="https://img.shields.io/badge/tested%20with-ForkLift%204-4aa3ff" alt="Tested with ForkLift 4">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-GPL--3.0-5b6470" alt="Licence GPL-3.0"></a>
</p>

<p align="center">
  <a href="https://stone30513.github.io/desktop-icons/"><b>Project page</b></a> ·
  <a href="#how-to-set-it-up">Set up</a> ·
  <a href="#download">Download</a> ·
  <a href="#build-and-install">Build</a> ·
  <a href="#settings">Settings</a> ·
  <a href="#uninstall">Uninstall</a> ·
  <a href="#support">Support</a>
</p>

<p align="center">
  <img src="docs/desktop.svg" width="860" alt="Drawing of a Mac Desktop with Desktop Icons running: files, folders, a disk and the Trash on the Desktop, and a folder opened in a two-pane file browser">
</p>

If you have made an app such as ForkLift your file browser and hidden Finder, your Desktop goes blank, because Finder is the program that draws Desktop icons. Turning Finder's Desktop back on brings the icons back, but folders you double-click there open in Finder again. Desktop Icons is a small separate app that draws the contents of your Desktop folder itself and opens folders in the file browser you chose.

> [!NOTE]
> It is a personal tool shared as it is. See [Support](#support) before relying on it.

## What it does

- Shows the files and folders in `~/Desktop`, and mounted disks, as icons behind all your windows, on every monitor.
- Opens folders and disks in your chosen file browser; opens files in their usual app.
- Selecting: click, Shift-click, Command-click, drag to select, arrow keys, type a name to jump to it.
- Return renames in place, with a warning before a file extension changes. Space shows Quick Look.
- Drag icons anywhere; positions are remembered. Snap to Grid, Sort By, Clean Up, icon size, text size and grid spacing.
- Drag files out to other apps and drop files in. Copy, paste, duplicate, make alias, compress, tags, eject, Move to Trash, New Folder, with undo.
- A Trash icon that opens the Trash in your file browser, shows full or empty, accepts drops and offers Empty Trash.
- Stacks: optional automatic piles by kind, date modified, date created or tags.
- Alias arrows, iCloud status marks, tag dots, image previews, a Get Info panel and the Services menu.
- A menu-bar icon holding the settings, Start at Login, About and Quit.

## Requirements

- macOS 14 or later. It has been run only on macOS 27 on an Apple silicon Mac.
- An Apple silicon Mac for the download. To build it yourself instead, the Swift compiler, from Xcode or the Xcode Command Line Tools (`xcode-select --install`).
- A file browser to open folders in. It was written for and tested with [ForkLift](https://binarynights.com) 4.

## How to set it up

Desktop Icons changes no system setting itself. The steps below are the whole setup, start to finish, using ForkLift as the example. For another file browser, put its bundle identifier in place of `com.binarynights.ForkLift`; this prints it:

```
osascript -e 'id of app "ForkLift"'
```

Run each command in Terminal, one at a time.

**1. Make your file browser the Mac's file viewer.** "Show in Finder" and "Reveal in Finder" in other apps then go to your file browser, and Desktop Icons opens folders in it.

```
defaults write -g NSFileViewer -string com.binarynights.ForkLift
```

ForkLift can also set this for you: Settings → General → default file viewer. Log out and back in for every app to pick it up.

**2. Let Finder be quit, and quit it.** This adds Quit to Finder's menu.

```
defaults write com.apple.finder QuitMenuItem -bool true && killall Finder
```

**3. Stop Finder drawing its own Desktop icons,** so you never get two sets if Finder starts again.

```
defaults write com.apple.finder CreateDesktop -bool false && killall Finder
```

**4. Download or build Desktop Icons and open it** (next section), allow the Desktop folder when macOS asks, and turn on Start at Login from the menu-bar icon.

### What macOS still keeps

- Open and Save dialogs inside apps are the system's own; no app replaces them.
- The Finder icon and the Trash stay in the Dock, and both open Finder.
- Some apps start Finder again in the background. After step 3 it stays out of sight; quit it from its menu if a window appears.

### Undo it

Bring Finder and its Desktop icons back (quit Desktop Icons first, or you will see two sets):

```
defaults delete com.apple.finder QuitMenuItem; defaults delete com.apple.finder CreateDesktop; killall Finder
```

Send "Show in Finder" back to Finder, then log out and back in:

```
defaults delete -g NSFileViewer
```

### Which file browser it uses

Desktop Icons works out the file browser by itself: it uses the app named by the `NSFileViewer` setting from step 1. If that is not set, ForkLift is used when installed; otherwise folders open in whatever macOS opens folders with, normally Finder. The menu-bar menu shows which one it found, as "Open Desktop in …".

Any file browser that opens a folder handed to it by macOS should work. Only ForkLift 4 has been tested.

To name a file browser for Desktop Icons only, without step 1:

```
defaults write io.github.stone30513.desktop-icons fileBrowser -string com.example.SomeBrowser
```

## Download

For Apple silicon Macs. [Download the latest release](https://github.com/stone30513/desktop-icons/releases/latest/download/Desktop-Icons.zip), unzip it, and move **Desktop Icons.app** into the Applications folder in your home folder (`~/Applications`; make it if it is not there). Start at Login works only from an Applications folder.

The app is not signed with an Apple developer certificate, so macOS blocks it the first time:

1. Open **Desktop Icons**. macOS says it cannot check the app; click **Done**.
2. Open System Settings → **Privacy & Security**, scroll down, and click **Open Anyway** beside Desktop Icons.
3. Click **Open** when macOS asks again. It remembers the choice for this copy.

Each new release is a new program to macOS: these steps, the Desktop folder question and Full Disk Access come back after an update.

## Build and install

To build it yourself instead of downloading:

```
git clone https://github.com/stone30513/desktop-icons.git
cd desktop-icons
./build.sh install
open "$HOME/Applications/Desktop Icons.app"
```

`./build.sh` alone builds into `build/`. `./build.sh install` also copies the app to `~/Applications`, which is the copy to run. The app is built for the kind of Mac it is built on; `ARCH=x86_64 ./build.sh` or `ARCH=arm64 ./build.sh` overrides that. The Intel build compiles but has never been run.

After a rebuild, quit the running copy from the menu-bar icon before opening the new one.

## Permissions

macOS asks for these; the app works without the second, with the limits noted.

- **Desktop folder:** asked on first launch. Without it there is nothing to show.
- **Full Disk Access** (System Settings → Privacy & Security → Full Disk Access): needed for Empty Trash, and for the Trash icon to update the moment the Trash changes. Without it the icon follows the Dock's record of full or empty and Empty Trash reports that it cannot read the Trash. Your file browser needs the same access to list the Trash.

> [!WARNING]
> **The app is not signed with an Apple developer certificate.** macOS treats every rebuild and every new release as a new program, so it asks for the Desktop folder again and may drop Full Disk Access after each `./build.sh install` or update.

## Settings

Everything is on the menu-bar icon (a small grid of four squares) and on the right-click menu of the empty Desktop. "All View Options…" opens a panel with the full set.

- **Show in Dock** gives the app a Dock icon and its own menus at the top left, as Finder has. Off by default: the app then runs in the background, and the top-left menus keep showing the app you last used.
- **Show on Every Desktop** shows the icons on every desktop (Space). Off by default, because macOS then draws them late after a swipe; the icons belong to the desktop the app started on.
- **Let Clicks Through Empty Desktop** passes clicks on the bare Desktop to whatever is underneath, such as widgets. You lose drag-to-select and the right-click menu on the bare Desktop while it is on.
- **Start at Login** starts the app at login and restarts it if it crashes. It works only from the installed copy in an Applications folder. It writes `~/Library/LaunchAgents/io.github.stone30513.desktop-icons.plist`.

Hidden files follow Finder's "show hidden files" setting.

## Uninstall

Turn off Start at Login and quit from the menu-bar icon, then:

```
rm -rf "$HOME/Applications/Desktop Icons.app"
rm -f "$HOME/Library/LaunchAgents/io.github.stone30513.desktop-icons.plist"
defaults delete io.github.stone30513.desktop-icons
```

Your files are never stored by the app; it only shows what is in `~/Desktop`.

## Known limits

- Past about 300 items the grid is full and icons start to overlap.
- With Stacks on, all icons sit on the main screen in automatic order and cannot be placed by hand.
- Sync badges and menu items that other apps add to Finder (Dropbox and similar) do not appear; they load only inside Finder.
- The Trash icon in the Dock belongs to Finder and still opens Finder. macOS has no setting for that.
- Open and Save dialogs are the system's own and are not affected.
- Not seen working by the author: iCloud status marks, and the Intel build.
- English only.

## Testing

<details>
<summary>Two checks run without showing anything on screen.</summary>

```
"build/Desktop Icons.app/Contents/MacOS/Desktop Icons" --selftest
```

lists what it finds on your Desktop and changes nothing.

```
mkdir -p /tmp/desk-stress/desk
cp "build/Desktop Icons.app/Contents/MacOS/Desktop Icons" /tmp/desk-stress/desk-stress
DESKTOP_ICONS_DIR=/tmp/desk-stress/desk /tmp/desk-stress/desk-stress --stress
```

creates, renames, copies and deletes thousands of files in the scratch folder named by `DESKTOP_ICONS_DIR`, with a scratch Trash beside it. It refuses to run without that variable or from inside the app, so it cannot touch your real Desktop or Trash. It ends with `done`.

</details>

## Support

This is a minimum-support project. It works on the author's Mac and is published in case it is useful to someone else. For contact, bug reports and questions, open an issue at <https://github.com/stone30513/desktop-icons/issues>. Reports are welcome and may not be answered. There is no warranty of any kind; see the licence.

Contributions: by opening a pull request you agree that your contribution is licensed under GPL-3.0 and that the copyright holder may also license it under other terms. Pull requests without that agreement cannot be merged.

`AppIcon.icns` is drawn by `tools/make-icon.sh`; run it to regenerate the icon.

## Licence

Copyright (C) 2026 stone30513

This program is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3, as published by the Free Software Foundation. It is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See [LICENSE](LICENSE) for the full text.

Desktop Icons is not affiliated with, endorsed by or supported by BinaryNights (the makers of ForkLift) or Apple. ForkLift, Finder and macOS are trademarks of their owners.
