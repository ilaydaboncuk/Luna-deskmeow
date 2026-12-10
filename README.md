# Luna Deskmeow 🐱

**Luna** is a grey British Shorthair who lives on your desktop. She's a pixel-art cat drawn from photos of the real Luna: she wanders along the bottom of your screen, climbs onto your windows, sleeps belly-up, loafs, and comes over to ask for attention while you work. Runs on macOS and Windows.

> Inspired by and built on **[DeskLoaf](https://github.com/freakme83/deskloaf)** by [@freakme83](https://github.com/freakme83), a native macOS desktop pet and toolkit for making your own. Thank you for the idea and the foundation! 💛

![Luna walking](docs/luna-walk-preview.gif)

| Sleeping | Loafing |
|---|---|
| ![Sleeping](docs/luna-sleep-preview-v2.gif) | ![Loafing](docs/luna-loaf-preview.gif) |
| **Being petted** | **Jumping onto a window** |
| ![Petting](docs/luna-pet-preview.gif) | ![Jumping](docs/luna-jump-preview.gif) |

## What Luna does on her own

Luna spends her day like a real cat. Even if you never touch her, she:

- **Starts asleep.** When the app launches she's sleeping on her back with all four paws in the air, her belly gently rising and falling. When she wakes up she often has a good stretch.
- **Wanders around.** She strolls back and forth just above the Dock or taskbar, then sits down and blinks.
- **Loafs.** She tucks her paws under her body like a loaf of bread and dozes, eyes slowly half-closing.
- **Stretches and yawns.** Front paws forward, tail up, a long stretch; a big wide-open yawn followed by a little lick of the lips.
- **Takes care of herself.** Now and then she licks her paw and washes her face, or kneads ("makes biscuits") when she's happy.
- **Climbs onto windows.** She walks under the front window, crouches and jumps onto its top edge, then walks, sits or even sleeps up there. When she's bored she hops back down.
- **Rides along.** Move the window she's sitting on and she moves with it. Close it, or cover her spot with another window, and she comes down.

## Playing with her

| You... | Luna... |
|---|---|
| Click her | Wakes up if she's asleep; if she's sitting, she looks surprised, then pushes her head into your hand and squints happily |
| Drag her | Dangles with her legs and tail swinging, then lands on the window edge below where you let go, or on the floor |
| Stroke her with the pointer | Rubs her cheek against it (a cat kiss) |
| Stroke her several times in a row | Sometimes rolls over and shows her belly |
| Rest the pointer on her | Slow-blinks at you, which is cat for "I love you" |
| Leave the pointer near her on the ground | Crouches, wiggles her bottom and pounces on it |
| Type for a while | Just like the real Luna climbing onto an arm: she jumps onto the window you're working in, comes to your pointer and rubs her cheek for attention |

From the menu (the **DeskLoaf** item in the macOS menu bar, or the Luna icon in the Windows taskbar tray) you can change her size, pause or hide her, and trigger any of her moves from **Tricks**.

## Installation

### The easy way (no coding)

1. Go to [**Releases**](https://github.com/ilaydaboncuk/Luna-deskmeow/releases/latest) and download **Luna-desk-pet.zip**.
2. Open it and read `START HERE.txt`:
   - **Windows:** open the `Windows` folder and double-click `build.bat`.
   - **Mac:** open the `Mac` folder and double-click `Install on Mac.command`. If macOS blocks it, right-click it → **Open** → **Open**. The first time, macOS may ask to install its free developer tools; click Install and double-click the file again when it's done.

Luna appears at the bottom of your screen and starts automatically from then on.

### From the source code

#### macOS

Requires macOS 13 or later, Xcode Command Line Tools and Python 3. In Terminal:

```sh
git clone https://github.com/ilaydaboncuk/Luna-deskmeow.git
cd Luna-deskmeow
./build-luna.sh
open build/DeskLoaf-luna.app
```

To keep her, copy the app to Applications and add it to your login items so she starts with your Mac:

```sh
ditto build/DeskLoaf-luna.app /Applications/DeskLoaf-luna.app
osascript -e 'tell application "System Events" to make login item at end with properties {path:"/Applications/DeskLoaf-luna.app", hidden:false}'
```

The app is signed locally, not notarized. If macOS says it can't verify the developer, go to **System Settings → Privacy & Security → Open Anyway**.

#### Windows

Copy the `windows` folder to your PC and double-click **build.bat**. It uses the C# compiler that comes with Windows (.NET Framework 4), so there's nothing else to install. After a few seconds `Luna.exe` is created and Luna appears above the taskbar. Use **Start with Windows** in her tray menu to launch her automatically. More details: [windows/README.txt](windows/README.txt) (Turkish: [BENIOKU.txt](windows/BENIOKU.txt)).

> The Windows version is new. If something doesn't work, please open an issue.

## Make your own pet (no coding needed)

Turn your own **cat or dog** into a desk pet like Luna, just by chatting with an AI. You don't need to know anything about code. Have a cat *and* a dog? Make both; they'll share your desktop.

**You need:**
- 3–6 clear photos of your pet alone (whole body, face, from the side if you can),
- an AI chat that can **make pictures** and **run code**, for example **ChatGPT** (a plan with image generation). Claude can run the code but cannot draw pictures; you can draw in ChatGPT or Gemini and finish in Claude.
- about an hour or two, mostly looking at pictures and saying "yes, that's her" or "the ears are too big".

**Steps:**

1. **Download this project:** at the top of this page click the green **Code** button → **Download ZIP**. Don't unzip it.
2. **Open a new chat** with your AI and attach the ZIP and your pet's photos.
3. **Copy and paste this message** (change nothing, or add your pet's name):

   ```text
   I want to turn my pet into a desktop pet using the attached project (Luna Deskmeow, https://github.com/ilaydaboncuk/Luna-deskmeow). I don't know how to code, so please do every technical step yourself and talk to me in simple, friendly language, one step at a time. First read AGENTS.md and prompts/README.md in the ZIP and follow them exactly. My pet's photos are attached. Make the pictures yourself if you can, check each one carefully (number of legs, face, markings), and show me every result before moving on. At the end, run tools/make_pet.py and give me the finished zip to download, with simple instructions for installing it.
   ```

4. **Follow along.** The AI will describe your pet back to you, then show you each animation. Just answer in your own words: "looks like her", "she's fatter", "there are five legs". If it says it can't make pictures, it will give you prompts to paste into ChatGPT or Gemini; bring the pictures back into the chat.
5. **Install.** You'll get one zip. Open it and read `START HERE.txt`:
   - **Windows:** open the `Windows` folder and double-click `build.bat`.
   - **Mac:** open the `Mac` folder and double-click `Install on Mac.command`. If macOS blocks it, right-click it → **Open** → **Open**.

That's it. Your pet appears at the bottom of the screen and starts automatically next time.

**If something goes wrong**

| Problem | What to do |
|---|---|
| The pet doesn't look like yours | Tell the AI exactly what is different ("her face is rounder", "white chest, not beige"). One detail at a time works best. |
| Too many or too few legs | Very common with AI pictures. Say "she has five legs, remove the extra one" and ask it to redraw. |
| The AI says frames are touching / can't find frames | Ask it to redraw that picture with more white space between the frames. |
| Windows says "Windows protected your PC" | Click **More info** → **Run anyway**. |
| Mac says the file can't be opened | Right-click the file → **Open** → **Open**, or **System Settings → Privacy & Security → Open Anyway**. |
| Anything else | Take a screenshot and show it to the AI in the same chat. |

Prefer doing it by hand? Everything is in [`prompts/README.md`](prompts/README.md): the prompts for every animation and the `tools/make_pet.py` command.

## How Luna was made

- An identity brief was written from photos of the real Luna: silver-grey tabby with warm beige tones, full cheeks, yellow-green eyes, the "M" on her forehead, a ringed tail and her **primordial pouch**.
- A pixel-art character sheet was drawn from that brief, then every animation was generated and approved one by one.
- Frames were aligned, and for animations like blinking, petting and yawning the body comes from a single frame so the fur doesn't flicker.
- The photos themselves are **not** in this repository, only the artwork made from them.

## What's in here

| Folder | Contents |
|---|---|
| `characters/luna` | All of Luna's animations (`sheets/`), frame data (`runtime.json`) and behavior settings (`behavior.json`) |
| `app` | The macOS app (Swift) |
| `windows` | The Windows app (C#/WPF), its build script and a copy of Luna |
| `prompts` | Image prompts and a step-by-step guide for making your own pet |
| `tools` | `make_pet.py` (images → pet) and the runtime validator |
| `docs` | The previews in this README |

## Credits

- **Luna** is a real cat. This project was made for her by **İlayda Boncuk** ([@ilaydaboncuk](https://github.com/ilaydaboncuk)), who also directed every pose, checked every frame against the real Luna, and caught the details that make her *her* (like her primordial pouch).
- Developed together with **Claude** (Anthropic): the interaction code for macOS, the Windows port, the sprite processing in `tools/make_pet.py` and the prompt guide were written in that collaboration. Luna's artwork was generated with AI image tools from İlayda's photos and descriptions.
- **Inspired by and built on [DeskLoaf](https://github.com/freakme83/deskloaf)** by [@freakme83](https://github.com/freakme83) (MIT). DeskLoaf gave this project its idea, its macOS app, its sprite runtime and its character-making workflow. The macOS code here is a modified DeskLoaf with petting, carrying, window perching and extra cat behaviors. If you like Luna, please go and star the original project.
- The Windows version follows the approach of the community Windows adaptation described in DeskLoaf (by **Onur Öztürk** and his cat **Alex**): a WPF app built with the C# compiler that ships with Windows.
- DeskLoaf's demo cat Yoko isn't included here, because her artwork has its own license.
