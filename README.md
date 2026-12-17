# Frame Stepper

View any video frame by frame on iPhone and iPad, zoom in on the details, and save the frame you want to Photos with one tap, always at the video's full original quality.

## What it does

- **Share menu:** In Photos or Files, tap Share on a video and choose **Frame Stepper**. The video opens straight in the viewer.
- **Frame by frame:** Use the ‹ › buttons, or the **← →** keys on the Magic Keyboard. Each press moves exactly one frame. Hold **Shift** to move 10 frames.
- **Zoom:** Pinch with your fingers or on the trackpad, and drag with one finger or two fingers on the trackpad. Double-tap to zoom in, and double-tap again to fit. You can zoom in until you see the real pixels of the original video.
- **One-tap save:** Tap **Save**, or press **Return** / **⌘S**, or squeeze the Apple Pencil Pro. Frames are always saved at the video's full original resolution as lossless PNG pictures.
- **Apple Pencil:** Double-tap the Pencil to go to the next frame. You can also use the Pencil to drag the timeline.
- **Settings (gear icon):**
  - **Keep metadata:** The picture gets the video's original date (and location, if the video has one), so it shows up next to the video in your gallery.
  - **Wipe metadata:** The picture gets no date or location from the video, so it shows up at the end of your gallery.
- Works on iPad in portrait or landscape, and on iPhone in portrait.

## How to build it (no Mac needed)

1. Make a new GitHub repository (it can be private) and upload everything in this folder, including the hidden `.github` folder.
2. GitHub builds the app on its own. Open the **Actions** tab and wait for the green tick (about 5–10 minutes).
3. Open the finished run and download **FrameStepper-ipa** at the bottom. Unzip it to get `FrameStepper.ipa`.
4. On your Windows PC, install it on your iPad or iPhone with **Sideloadly** using your Apple ID.
   - With a free Apple ID, the app works for 7 days and then needs to be installed again. With the paid Apple Developer membership, it works for a year.
   - The first time, turn on **Settings › Privacy & Security › Developer Mode** on the device, and trust your Apple ID under **Settings › General › VPN & Device Management**.

Note: Swift Playgrounds can't build this app, because Playgrounds can't make share menu add-ons.

## Keyboard shortcuts

| Keys | Action |
|---|---|
| ← / → | Previous / next frame |
| Shift + ← / → | Back / forward 10 frames |
| Space | Play / pause |
| Return or ⌘S | Save frame |
| ⌘+ / ⌘− / ⌘0 | Zoom in / zoom out / fit |
