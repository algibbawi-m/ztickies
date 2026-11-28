<p align="center">
  <img src="site/icon.png" width="96" height="96" alt="Ztickies app icon">
</p>

<h1 align="center">Ztickies</h1>

<p align="center">Catch the thought before it slips away.<br>Sticky notes for your Mac. Free, open source and offline.</p>

<p align="center">
  <a href="https://algibbawi-m.github.io/ztickies/"><img src=".github/readme-board.jpg" alt="The Ztickies board with five stickies, dropped down from the top of a Mac screen" width="820"></a>
</p>

<h3 align="center"><a href="https://github.com/algibbawi-m/ztickies/releases/latest/download/Ztickies.dmg">Download for Mac</a></h3>

<p align="center">
  macOS 26 or later · Apple silicon · <a href="https://github.com/algibbawi-m/ztickies/releases/latest">Latest release</a> · <a href="https://algibbawi-m.github.io/ztickies/">Watch the video</a>
</p>

<p align="center"><b>First launch:</b> your Mac asks you to confirm once. Open System Settings, then Privacy &amp; Security, and click <b>Open Anyway</b>. <a href="#install">All the steps</a>.</p>

Ztickies keeps your sticky notes at the top of your screen, out of the way until you need them. Rest the pointer at the top middle, or tap Control twice, and they come down. Write one, or just say it, then get back to work.

## What it does

- **New sticky.** Press Control-Option-N (⌃⌥N) and start typing. If the board is open, the sticky opens there. If the board is closed, the sticky opens at your pointer and the board stays closed. Press Esc to finish editing.
- **The board.** Stickies you put away wait on the board, hidden at the top of your screen. Rest the pointer at the top middle, or tap Control twice, to bring it down and add more.
- **Keep on screen.** Hover over a board sticky and click **Keep on screen** (the down arrow). It stays in that spot when you close the board. Click **Put away** to send it back.
- **Dictation.** In any app, tap Control, then hold it while you talk. Your words become a sticky under the pointer. Let go, and it's saved.
- **Dictation in any app.** Click where you want to write, in any app. Tap Option, then hold it while you talk, and your words are typed there. If Ztickies can't type there, it saves them as a sticky.
- **Boards and search.** Keep separate sets, like Work and Home. Search looks through every board and the Done pile.
- **Mark Done.** A done sticky goes to the Done pile, where you can Restore it or Delete it.
- **Remind Me.** Send a sticky to Apple Reminders with a time.

## Privacy

Ztickies works offline. Your notes and your voice stay on your Mac unless you share them.

## Install

Ztickies isn't from the App Store, so the first time you open it, your Mac asks you to confirm. You only do this once.

1. Download **Ztickies.dmg** from the [latest release](https://github.com/algibbawi-m/ztickies/releases/latest) and open it.
2. Drag **Ztickies** onto **Applications**.
3. Open **Ztickies** from Applications. Your Mac says it can't open it. Close that message with **Done**.
4. Open **System Settings**, then **Privacy & Security**. Scroll down to **Security** and click **Open Anyway**, then confirm. ([Apple's guide to this step](https://support.apple.com/en-us/102445))

Ztickies lives in the menu bar, not the Dock. Tap Control twice to open it. A short tour shows you the rest.

Your Mac asks for the microphone the first time you dictate. The first time you dictate with Option, Ztickies asks once for Accessibility access, so it can type into other apps.

The [Ztickies page](https://algibbawi-m.github.io/ztickies/) has a video of these steps.

## Feedback

- [Send feedback](https://github.com/algibbawi-m/ztickies/issues): something you love, something you miss, or something that broke.
- [Report a bug](https://github.com/algibbawi-m/ztickies/issues/new)

## Build it yourself

You need macOS 26 or later on Apple silicon, with full Xcode selected in Xcode Settings > Locations > Command Line Tools. From Terminal, in this folder:

```sh
scripts/fetch-model.sh   # once: fetches the built-in voice model into Models/
scripts/run.sh           # builds a Debug copy and opens it
scripts/test.sh          # runs the tests, then builds the app
scripts/release.sh       # builds the Release app into dist/
```

## Licence

Ztickies is released under the MIT licence. See [LICENSE](LICENSE).

## Acknowledgements

Ztickies includes [Parakeet TDT 0.6B V2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2), a speech model by NVIDIA, in FluidInference's Core ML conversion, unchanged, under the [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) licence. It runs with [FluidAudio](https://github.com/FluidInference/FluidAudio) by FluidInference (Apache License 2.0). Global shortcuts use [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) by Sindre Sorhus (MIT licence). The licence texts ship inside the app as `Acknowledgements.txt`.
