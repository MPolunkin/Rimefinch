# Rimefinch

Rimefinch is a native macOS menu bar app that brings snowfall to your desktop. Snow settles on exposed window edges and falls off when you move, minimize, or close a window. The transparent snowfall overlay lets clicks, scrolling, and drags reach the apps underneath.

![Rimefinch’s winter illustration, featuring a finch perched above a snowy landscape](Rimefinch/Assets.xcassets/WinterPlate.imageset/WinterPlate.png)

## What you can do

- Choose **Light**, **Normal**, or **Blizzard** from the finch menu. Rimefinch remembers the intensity between launches.
- Let snow collect on windows, desktop folders and files, widgets, and the Dock. Choose where it settles in **Effects and surfaces**.
- Drag through a snowbank to push it around, or turn on icicles for exposed window edges.
- Click **Send plow** for a manual cleanup. Turn **Automatic snowplow** on or off in the main menu.
- Click **Build snowman**, then **Build second** to start a snowball fight. The two snowmen face each other and take turns throwing when **Thrown snowballs** is on. Snowmen only appear when you build them.
- Use snowfall across multiple displays, including displays with different scaling. Pause from the menu whenever you like. Animation also stops when the displays sleep.

## Build and run

You’ll need an **Apple Silicon Mac** running **macOS 26 or later**, and Xcode with the macOS 26 SDK or newer.

```sh
git clone https://github.com/MPolunkin/Rimefinch.git
cd Rimefinch
open Rimefinch.xcodeproj
```

Select the **Rimefinch** scheme and **My Mac** in Xcode, then press **⌘R**. Click the finch in your menu bar to open the controls.

### Desktop folders and the Dock

For snow on desktop folders and files, open **Effects and surfaces**, enable **Desktop icons**, and choose **Allow icon and Dock detection…**. Accessibility access lets Rimefinch read Finder’s icon positions and locate the Dock when its edge can’t be detected from window geometry. Basic snowfall and widget detection work without that permission.

Rimefinch uses Swift, an AppKit overlay, SwiftUI controls, and Core Animation for the snow and winter visitors.
