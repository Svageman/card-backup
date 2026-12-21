# Card Backup

A Mac app that copies a memory card to your hard drive, numbers the files in the order they were shot, and checks every copy.

## Set it up

1. Open **Terminal** (press Command and Space, type Terminal, press Return).
2. Type `bash ` with a space after it, drag the file `build-app.sh` into the Terminal window, and press Return.
3. The first time, your Mac may ask to install Apple's free developer tools. Click **Install**, wait for it to finish, then do step 2 again.

Card Backup opens when it's ready. Drag it from the `build` folder into Applications to keep it.

## Use it

1. Open Card Backup, then insert your card. macOS may ask if the app can read it. Click **Allow**.
2. Choose your hard drive. The app remembers it for next time.
3. Name the project and click **Back Up Card**.
4. When it says **Every file matches**, click **Eject Card**.

## The top bar icon

Card Backup keeps a memory card icon in the top bar, near the battery. It shows the percentage while copying. Click it to open the window, eject the card or quit. Closing the window doesn't quit the app, so it still notices when you insert a card.

## Updating

Card Backup looks for a new version when it opens. When there is one, click **Update Now** in the window or the top bar menu. The app replaces itself and reopens. Your settings and backups stay as they are.

## How it behaves

- It never changes or deletes anything on the card, and never replaces a file on the drive.
- Files are named like `0001_DSC04512.jpg`. A RAW and JPEG of the same shot share a number.
- Order comes from the time stored in each photo or video. If there isn't one, it uses the file's date.
- Using the same project name again adds only new files, and numbering carries on. Files from a second card go after the first card's, even if they were shot earlier.
- If you delete a copy from the project and back up the same card again, that file comes back.
- Extra files that cameras create go in a folder called "Other card files".
- Each backup leaves a report in "Backup reports".

## For developers

The copying code is in `Sources/BackupCore`, the window is in `Sources/CardBackup`. Run the tests with `swift test` (on a Mac this needs the full Xcode).
