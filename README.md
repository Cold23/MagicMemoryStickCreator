# Magic Memory Stick Creator for macOS

A native macOS app that makes a Magic Memory Stick, which boots a PSP-1000, 2000 or 3000 in
service mode so you can unbrick it. It is a port of khubik2's
[JigKick Media Creator](https://github.com/khubik2/JigKick-Media-Creator) with DDCv10 added. It was
called JigKick Media Creator until DDCv10 became its default; on first launch it moves the old
downloads folder over.

To boot the stick, the PSP needs a service battery. **Baryon Sweeper**, the companion app in
`~/Documents/BaryonSweeper`, emulates one through a USB-TTL adapter.

It runs on macOS only, with no Windows, Wine, Rosetta or Python. The PRX re-encryption that the
Windows tool ran through `decrypt_sp.exe` is compiled into the app.

## What it installs

| Mode | Use it for |
|---|---|
| Despertar del Cementerio v10 (DDCv10), the default | Every PSP-1000, 2000 and 3000 |
| JigKick clone with your MSID (`msid.bin`) | Any Memory Stick whose 16-byte MSID you dumped |
| JigKick clone with a microSD adapter's preset MSID | Generic (Photofast), Smart Dual Reader Gold or Smart Dual Reader Black adapters |
| Despertar del Cementerio v9 (DDCv9) | PSP-3000 date codes 8C, 8D, 9A, 9B and some 9C, plus all PSP-1000/2000 |

Use DDCv10 unless you have a reason not to; the Baryon Sweeper authors recommend it. DDCv9 does not
boot PSP-3000 units with a later 9C, a 9D, or a date code starting with 0 or 1. The date code is on
the sticker under the battery. For a PSP-1000 or an early PSP-2000, turn on **legacy IPL** under
DDCv10.

## Download

Get the app from [Releases](https://github.com/Cold23/MagicMemoryStickCreator/releases/latest). It
runs on macOS 14 or later, on Apple Silicon and Intel. The app is not notarized, so the first time
you open it, macOS blocks it: open **System Settings → Privacy & Security** and click
**Open Anyway**. The release notes explain this step by step.

## Build

You need macOS 14 or later and the Xcode Command Line Tools.

```sh
scripts/build-app.sh
```

This creates `dist/Magic Memory Stick Creator.app` and the command-line tool `dist/mmsc`, both
ad-hoc signed for your own Mac. To install, copy the app to /Applications.

## Make a Magic Memory Stick

1. Put the Memory Stick in a card reader. A bricked PSP cannot expose its stick over USB.
2. Open the app and select the card reader under **Device**. Only removable external disks up to
   512 GB are listed. The app hides internal disks, disk images and disks with Mac volumes.
3. Choose what to install. DDCv10 downloads ARK-4 (40 MB, GitHub) and Sony's PSP 6.61 update
   (33 MB) when you start. DDCv9 downloads from [balika011/DC-M33](https://github.com/balika011/DC-M33).
   For JigKick modes, click **Download** or **Choose File…** to provide `jigkick620.zip`.
4. Click **Start Media Creation** and confirm the erase. macOS then asks twice:
   - a password dialog from **authopen**, Apple's tool for opening disks. Enter your Mac password.
   - "Magic Memory Stick Creator would like to access files on a removable volume". Click **Allow**.
5. When the log says **Done!**, click **Eject**.

If you clicked **Don't Allow** by mistake, open System Settings → Privacy & Security → Files &
Folders, turn on **Removable Volumes** for Magic Memory Stick Creator, and start again.

The app prepares all files before it touches the card. It then:

1. Unmounts the card and opens it through `/usr/libexec/authopen`. The app checks that the opened
   device is the disk you picked: same size, 512-byte sectors.
2. Writes the IPL raw at sector 16 (byte 0x2000).
3. Writes an empty FAT32 file system at sector 2000, laid out per Microsoft's FAT specification with
   Windows' default cluster sizes.
4. Writes the MBR last: one active FAT32 (0x0C) partition at sector 2000, which matches the Windows
   tool's `diskpart create partition primary offset 1000`.
5. Reads the MBR, the IPL and the boot sector back to verify them, then copies the files as you and
   checks every file's size on the card.

The app opens the card with `authopen` instead of an administrator shell. macOS denies
removable-volume access to a shell started with "do shell script … with administrator privileges",
even as root, because that shell runs under Apple's `authtrampoline`, which can never get the
Privacy permission.

### DDCv10

DDCv10 is ARK-4's DC-ARK. The app builds the same card as ARK-4's own DC-ARK Maker
(`PC/MagicMemoryCreator` in the [ARK-4 release](https://github.com/PSP-Archive/ARK-4/releases/tag/v42069r206)):

1. Downloads ARK-4 v42069r206, the final ARK-4 release, and Sony's 6.61 updater from Sony's update
   server. That server has no valid HTTPS certificate, so the app allows plain HTTP for that one
   host only and checks the file's MD5 against the one in Sony's URL. If the server is down, click **Use Local 6.61 EBOOT.PBP…**.
2. Extracts the updater's flash files without decrypting them, like `pspdecrypt -e`. The app runs
   pspdecrypt's extraction code natively, so it needs no Python, OpenSSL or download of pspdecrypt.
3. Puts the maker's `TM` folder on the card, with the 6.61 flash files merged into `TM/DCARK`.
4. Writes the maker's `msipl.bin` (or `tm_msipl_legacy.bin`) at sector 16.

The tests check that the card holds exactly the files that DC-ARK Maker produces.
DC-ARK Maker's PSPgo and 1.50 kernel add-on options are not included.

### Command line

```sh
dist/mmsc list
dist/mmsc create --disk disk4 --ddc10               # or --ddc9, --adapter gold, --msid ~/msid.bin
dist/mmsc create --disk disk4 --ddc10 --legacy-ipl --firmware ~/Downloads/EBOOT.PBP
dist/mmsc extract-firmware EBOOT.PBP out/                         # same as pspdecrypt -e
dist/mmsc encrypt --msid msid.bin --banner banner.bin dec/ enc/   # same as decrypt_sp -e
dist/mmsc decrypt --msid msid.bin enc/ dec/                       # same as decrypt_sp -d
```

`create` asks you to type the disk name before it erases anything. It opens the card through
`authopen`, so macOS asks for your password, and your terminal app may need Removable Volumes
access.

## Differences from the Windows tool

- The Pandora Service Pack mode is left out. Its code exists in the original, but its window
  cannot select it.
- There is no FAT32 large-capacity option. The app formats cards of any size.
- Formatting is always quick.
- The app does not auto-detect a PSP in USB mode as the only target. It preselects a disk whose
  name contains "PSP", and otherwise you choose the card reader.

## Development

```sh
scripts/test.sh                       # unit tests
JKMC_IMAGE_TESTS=1 scripts/test.sh    # also builds cards on raw disk images (no root needed)
                                      # and checks them with fsck_msdos
JKMC_JIGKICK_ZIP=~/jigkick620.zip scripts/test.sh   # round-trips the real JigKick PRX files
JKMC_ARK4_ZIP=~/ARK4.zip JKMC_661_PBP=~/661.PBP scripts/test.sh
                                      # DDCv10 with the real files: the extracted firmware must match
                                      # pspdecrypt, and the card must match DC-ARK Maker's output
```

The disk-image tests check the result byte by byte: MBR entry, active flag, partition offset, IPL
at sector 16, FAT32 boot sector and hidden-sector count, the copied tree, and PRX files that decrypt
with the chosen MSID.

Status: every media creator mode was built and verified on disk images with the real files
(JigKick 6.20, DDCv9 9.06, ARK-4 v42069r206 with 6.61), and a DDCv9 card was made on a real 4 GB
Memory Stick. A DDCv10 card made by the app booted a real PSP-3000 (date code 9B) in service mode,
and its **Install 6.61 ARK** option restored that PSP. The Baryon Sweeper README describes the
probe and power setup that worked.

## Credits and license

- Original Windows tool: khubik2.
- `decrypt_sp` (PRX re-encryption): mathieulh, SSL, zecoxao, Yoti
  ([source mirror](https://github.com/ErikPshat/decrypt_sp)). Ported in
  `Sources/CKirk/jigcrypt.c`.
- libkirk: Draan and contributors, GPLv3, taken from
  [PPSSPP](https://github.com/hrydgard/ppsspp/tree/master/ext/libkirk) (commit in
  `Sources/CKirk/libkirk/UPSTREAM`).
- Adapter pictures and media creator icon: from the original project.
- pspdecrypt (PSAR extraction): John Kelley (John-K), artart78, Proxima, and code from PPSSPP,
  GPLv3. Taken from [John-K/pspdecrypt](https://github.com/John-K/pspdecrypt) (commit in
  `Sources/CPSPDecrypt/UPSTREAM`), with OpenSSL replaced by CommonCrypto.
- DDCv10 (DC-ARK): MeetPatty, Acid_Snake and the ARK-4 contributors. DDCv9: balika011. JigKick and
  the 6.61 firmware: Sony. None of these is included here; the app downloads them.

Licensed under the GPLv3 (see [LICENSE](LICENSE)), because it links libkirk and pspdecrypt. The
adapter pictures come from the original Windows project, which has no license file.
