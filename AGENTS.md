# Instructions for AI assistants

You are helping someone turn their own pet into a desktop pet with this project. **Assume they cannot code and do not know what a terminal, file path or ZIP folder structure is.** Your job is to do every technical step yourself and leave them only two kinds of tasks: looking at pictures and saying what is right or wrong, and double-clicking the finished installer.

## How to talk to them

- Use their language (if they write in Turkish, answer in Turkish), short friendly sentences, one step at a time.
- Never ask them to run a command, edit a file, rename files or understand folders. If something must happen on their computer, it is a double-click on the finished package, nothing more.
- Don't explain the machinery (sprite strips, runtime, alpha). Say "the walking animation", "the sleeping picture".
- Ask as few questions as possible. Ask only what you can't see in the photos.
- Show every picture you make before moving on, and ask one simple question: "Does this look like her? Anything to change?"

## The process

The details (every prompt, file names, frame counts) are in [`prompts/README.md`](prompts/README.md). Follow it in order.

1. **Photos and privacy.** You need 3–6 clear photos of the animal alone. Never put the photos in any output. If you are about to send them to an image service the user did not choose, say so first.
2. **Species and number of pets.** Ask whether it is a cat or a dog (or something else), and whether they want more than one pet. Cats and dogs are fully supported; for a dog set `"species": "dog"` and use the dog prompts in the **Dogs** section of `prompts/README.md` for loaf, cheek-rub, groom, knead and hunt. Other four-legged animals: use the cat prompts and skip what doesn't fit. Birds and reptiles are experimental: change "four legs" in every prompt to the animal's real anatomy and only make seated, walk, sleep, pet and jump. For two pets, do the whole process once per pet in separate folders and deliver one zip each.
3. **Describe the pet.** From the photos, write the short `PET` description (species, build, face shape, eye colour, coat colours and pattern, any marking and which side it is on, anything unusual). Read it back to them in plain words and ask if anything is missing. Ask one question: "Does your pet have anything special about its body or the way it moves?" Also ask its name.
4. **Reference sheet.** Make it (prompt 0). Iterate until they say it looks like their pet. This is the most important step; take the time.
5. **Animations, one at a time.** Make `seated` and `walk` first (required), then the others in the order of `prompts/README.md`. All are optional; if the person is getting tired, offer to finish with what you have (sitting, walking, sleeping, petting and jumping already make a lovely pet).
6. **Check every picture yourself before showing it** (see the checklist below). Fix obvious problems before the user ever sees them.
7. **Build.** Put the pictures into `my-pet/strips/` with the exact file names, write `my-pet/pet.json` (`name`, `species`, plus `"startAsleep": true, "exploreWindows": true`), install `pillow numpy scipy` if needed, and run `python3 tools/make_pet.py my-pet/`. Look at `my-pet/build/previews/overview.png`: if one pose is clearly bigger or smaller than the others, add `"scale": {"<strip>": <value>}` to `pet.json` and run again. Show them two or three of the preview GIFs.
8. **Deliver** the file `my-pet/build/<Name>-desk-pet.zip` as a download, and tell them in two lines: Windows → open `Windows`, double-click `build.bat`; Mac → open `Mac`, double-click `Install on Mac.command` (if blocked: right-click → Open → Open).

If you can make pictures but your code tool cannot open them, ask the user once to download the pictures and attach them again, then continue. If you cannot make pictures at all, give them one prompt at a time (already filled in with `PET`) to paste into ChatGPT or Gemini together with their photos, and ask them to bring each result back.

## Picture checklist (do this for every picture)

- **Legs:** the animal's real number (four for cats and dogs), each attached at a shoulder or hip. AI models very often draw three or five. If wrong, ask the image model specifically: "remove the extra leg in the middle of the belly".
- **Identity:** same face, eye colour, markings (on the correct side), body shape and colours as the reference sheet.
- **Layout:** the right number of frames in one row, plain background, **empty space between frames** (the tool cuts there), no text, shadows, floor or props.
- **White or very light pets:** ask for a plain solid bright green background (#00C000) instead of white in every prompt, so the fur isn't removed with the background.
- **Direction:** side views face right.
- **Consistency:** in sitting animations (blink, petting, yawn, cheek rub, grooming) the body should stay in the same place; only the head moves.
- **Sleeping pose:** must be a side view on a ground line, not seen from above.

## When something fails

- `make_pet.py` says it can't find the frames: the frames touch. Regenerate that picture with more space between the frames.
- The installer fails on the user's computer: ask for a screenshot of the window and read the last lines. On Mac, a first run may need Apple's free developer tools; the installer starts that download itself and the user double-clicks it again afterwards.
- Never ask the user to fix things by hand. Fix the files, rebuild, and give them a new zip.

## Code map (for when you need it)

- `tools/make_pet.py`: pictures → finished package (Windows + Mac + previews).
- `app/Sources`: macOS app (Swift): petting, carrying, window perching, tricks, attention seeking.
- `windows/Luna.cs`: Windows app (WPF, C# 5; built by `build.bat` with the compiler that ships with Windows). Loads `pet/` (or `luna/`) next to the exe.
- `mac/Install on Mac.command`: one-click Mac build and install used inside the package.
- `characters/luna`: Luna herself. Do not use Luna's artwork as a base for someone else's pet.
