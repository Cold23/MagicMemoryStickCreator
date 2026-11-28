A native macOS app that makes a Magic Memory Stick. A PSP-1000, 2000 or 3000 boots the stick in
service mode, so you can unbrick it. To make the PSP boot it you also need
[Baryon Sweeper](https://github.com/Cold23/BaryonSweeper/releases/latest) and a simple USB-to-serial
probe.

## Download

- **Magic-Memory-Stick-Creator-@VERSION@.zip**: the app. macOS 14 or later, Apple Silicon and Intel.
- **mmsc-@VERSION@.zip**: optional command-line tool with the same features.

## Install

1. Unzip the download and drag the app to your Applications folder.
2. Open it. macOS says it cannot verify the app, because the app is not notarized by Apple. Click
   **Done**.
3. Open **System Settings → Privacy & Security**, scroll down to **Security**, and click
   **Open Anyway** next to the app. Confirm with your password. You only do this once.

Or run this in Terminal instead of steps 2 and 3:

```sh
xattr -dr com.apple.quarantine "/Applications/Magic Memory Stick Creator.app"
```

## Use

Put the Memory Stick in a card reader, choose it in the app, keep **DDCv10** selected, and click
**Start Media Creation**. The first time, the app downloads ARK-4 (40 MB) and Sony's PSP 6.61 update
(33 MB). macOS asks for your password and for access to removable volumes. See the
[README](https://github.com/Cold23/MagicMemoryStickCreator#readme) for the other modes and details.

Tested: a DDCv10 stick made with this app restored a PSP-3000 (date code 9B) with **Install 6.61 ARK**.

Licensed under GPLv3. The source is in this repository.
